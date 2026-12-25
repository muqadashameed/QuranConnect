"""Private, time-bounded, one-to-one WebRTC signaling for mobile lessons.

The server coordinates offer/answer and observed presence; it never receives
audio/video. All mutations serialize on the existing job/escrow/party locks.
No live action completes an award or releases funds.
"""

from datetime import timedelta

from django.db import transaction
from django.db.models import Exists, F, OuterRef, Q
from django.utils import timezone
from rest_framework.exceptions import PermissionDenied

from .models import MobileLessonSchedule, MobileLiveLesson, MobileLiveParticipant
from .scheduling_service import (
    ScheduleConflict, _allowed_parties, _lock_context, get_request,
)


LEASE = timedelta(seconds=20)
POLL_SECONDS = 3
ROLES = ("student", "tutor")


def _interval(schedule):
    return {"schedule": schedule, "starts_at": schedule.starts_at, "ends_at": schedule.ends_at}


def _active(participant, now):
    return bool(
        participant and participant.client_id and participant.last_seen_at
        and now - participant.last_seen_at < LEASE
    )


def _phase(job, schedule, now):
    if schedule is None:
        return "not_scheduled"
    if schedule.status == MobileLessonSchedule.Status.COMPLETED or job.status == "Closed":
        return "ended"
    if schedule.status != MobileLessonSchedule.Status.SCHEDULED:
        return "not_scheduled"
    if now >= schedule.ends_at:
        return "ended"
    if now < schedule.starts_at:
        return "upcoming"
    return "open"


def _presence(rows, now, *, open_window):
    return {
        role: {
            "present": open_window and _active(rows.get(role), now),
            "first_joined_at": rows[role].first_joined_at if role in rows else None,
            "last_seen_at": rows[role].last_seen_at if role in rows else None,
            "presence_seconds": rows[role].presence_ms // 1000 if role in rows else 0,
        }
        for role in ROLES
    }


def _status(job, schedule, rows, now):
    phase = _phase(job, schedule, now)
    return {
        "request_id": job.pk,
        "phase": phase,
        "starts_at": schedule.starts_at if schedule else None,
        "ends_at": schedule.ends_at if schedule else None,
        "server_time": now,
        "poll_interval_seconds": POLL_SECONDS,
        "presence_lease_seconds": int(LEASE.total_seconds()),
        "participants": _presence(rows, now, open_window=phase == "open"),
    }


@transaction.atomic
def room_status(user, job_id):
    # Participant-only read; never return SDP or device identifiers on GET.
    job = get_request(user, job_id)
    schedule = getattr(job, "mobile_schedule", None)
    if schedule and (schedule.student_id != job.student_id or schedule.scholar_id != job.awarded_teacher_id):
        raise ScheduleConflict("The existing schedule needs review.")
    room = MobileLiveLesson.objects.filter(**_interval(schedule)).first() if schedule else None
    rows = {row.role: row for row in room.participants.all()} if room else {}
    result = _status(job, schedule, rows, timezone.now())
    if result["phase"] == "open":
        try:
            _, student, scholar, _ = _lock_context(user, job_id)
            _allowed_parties(student, scholar)
        except (ScheduleConflict, PermissionDenied):
            result["phase"] = "unavailable"
            for participant in result["participants"].values():
                participant["present"] = False
    return result


def _context(user, job_id):
    job, student, scholar, schedule = _lock_context(user, job_id)
    _allowed_parties(student, scholar)
    now = timezone.now()
    phase = _phase(job, schedule, now)
    if phase != "open":
        raise ScheduleConflict(
            "You can join only during the confirmed lesson time.", "live_" + phase,
        )
    return job, schedule, now


def _room(schedule, room_id=None, *, create=False):
    query = MobileLiveLesson.objects.select_for_update()
    if create:
        room, created = query.get_or_create(**_interval(schedule))
        if created:
            MobileLiveParticipant.objects.bulk_create([
                MobileLiveParticipant(room=room, role=role) for role in ROLES
            ])
    else:
        room = query.filter(id=room_id, **_interval(schedule)).first()
        if room is None:
            raise ScheduleConflict("This live room is no longer current. Join again.", "stale_live_room")
    rows = {row.role: row for row in room.participants.select_for_update().order_by("role")}
    return room, rows


def _reset(room):
    room.generation += 1
    room.offer = room.answer = ""
    room.save(update_fields=["generation", "offer", "answer"])


def _expire(room, rows, now):
    changed = False
    for row in rows.values():
        if row.client_id and not _active(row, now):
            row.client_id = None
            row.save(update_fields=["client_id"])
            changed = True
    if changed:
        _reset(room)


def _touch(row, now):
    # Credit only intervals bounded by actual recent server requests. No
    # client-supplied clock or time after the last observed request is counted.
    if _active(row, now):
        row.presence_ms += max(0, int((now - row.last_seen_at).total_seconds() * 1000))
    row.last_seen_at = now
    row.save(update_fields=["last_seen_at", "presence_ms"])


def _response(job, schedule, room, rows, now, role, *, include_signal=True):
    result = _status(job, schedule, rows, now)
    peer = "tutor" if role == "student" else "student"
    result.update({
        "room_id": room.pk,
        "generation": room.generation,
        "role": role,
        "offerer": role == "tutor",
        "peer_present": _active(rows[peer], now),
        "remote_signal": None,
    })
    if include_signal and _active(rows[peer], now):
        sdp = room.offer if role == "student" else room.answer
        if sdp:
            result["remote_signal"] = {
                "type": "offer" if role == "student" else "answer",
                "sdp": sdp,
            }
    return result


@transaction.atomic
def join_room(user, job_id, *, client_id):
    job, schedule, now = _context(user, job_id)
    room, rows = _room(schedule, create=True)
    _expire(room, rows, now)
    row = rows[user.role]
    if row.client_id and row.client_id != client_id:
        raise ScheduleConflict("This account is already joined on another device.", "live_already_joined")
    if row.client_id is None:
        _reset(room)
        row.client_id = client_id
        row.first_joined_at = row.first_joined_at or now
        row.last_seen_at = now
        row.save(update_fields=["client_id", "first_joined_at", "last_seen_at"])
    else:
        _touch(row, now)
    return _response(job, schedule, room, rows, now, user.role)


@transaction.atomic
def room_action(user, job_id, *, room_id, client_id, action, generation=None, sdp=None, signal_type=None):
    job, schedule, now = _context(user, job_id)
    room, rows = _room(schedule, room_id)
    _expire(room, rows, now)
    row = rows[user.role]
    if row.client_id != client_id or not _active(row, now):
        raise ScheduleConflict("Your live session expired. Join again.", "live_session_expired")
    if action == "leave":
        _touch(row, now)
        row.client_id = None
        row.save(update_fields=["client_id"])
        _reset(room)
        return _response(job, schedule, room, rows, now, user.role, include_signal=False)
    if action in ("signal", "reset"):
        if generation != room.generation:
            raise ScheduleConflict("The connection changed. Refresh and try again.", "stale_live_generation")
        if action == "reset":
            _reset(room)
        else:
            peer = rows["tutor" if user.role == "student" else "student"]
            if not _active(peer, now):
                raise ScheduleConflict("Wait for the other participant to join.", "live_peer_absent")
            expected_type = "offer" if user.role == "tutor" else "answer"
            if signal_type != expected_type:
                raise PermissionDenied("This participant cannot send that signal type.")
            if signal_type == "answer" and not room.offer:
                raise ScheduleConflict("Wait for the scholar's offer.", "live_offer_missing")
            current = getattr(room, signal_type)
            if current and current != sdp:
                raise ScheduleConflict("Reset the connection before replacing a signal.", "live_signal_exists")
            if not current:
                setattr(room, signal_type, sdp)
                room.save(update_fields=[signal_type])
    _touch(row, now)
    return _response(job, schedule, room, rows, now, user.role)


def clear_schedule_signals(schedule):
    """Called within completion's job transaction. Keep only presence metadata."""
    MobileLiveLesson.objects.filter(schedule=schedule).update(
        offer="", answer="", generation=F("generation") + 1,
    )
    MobileLiveParticipant.objects.filter(room__schedule=schedule).update(client_id=None)


@transaction.atomic
def _purge_room(room_id, now):
    room = MobileLiveLesson.objects.select_for_update().filter(pk=room_id, ends_at__lte=now).first()
    if room is None:
        return False
    leases = room.participants.filter(client_id__isnull=False)
    if not room.offer and not room.answer and not leases.exists():
        return False
    _reset(room)
    leases.update(client_id=None)
    return True


def purge_expired_signals(*, now=None, limit=200):
    """Periodic privacy cleanup; remove SDP/device leases from ended intervals."""
    now = now or timezone.now()
    leased = MobileLiveParticipant.objects.filter(room_id=OuterRef("pk"), client_id__isnull=False)
    room_ids = list(MobileLiveLesson.objects.filter(ends_at__lte=now)
                    .filter(~Q(offer="") | ~Q(answer="") | Exists(leased))
                    .order_by("ends_at", "pk").values_list("pk", flat=True)[:limit])
    # One room per transaction, matching the room -> participant lock order.
    return sum(_purge_room(room_id, now) for room_id in room_ids)
