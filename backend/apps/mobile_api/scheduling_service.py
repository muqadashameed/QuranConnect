"""Mobile scheduling. Job and participant locks serialize booking decisions.

Only confirmed intervals reserve a time. No scheduling operation moves money.
"""

from datetime import timedelta, timezone as utc_timezone

from django.contrib.auth import get_user_model
from django.db import transaction
from django.db.models import F, Q
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework.exceptions import APIException, PermissionDenied

from apps.bookings.models import Job, Proposal
from apps.notifications.models import Notification
from apps.payments.models import EscrowRecord
from apps.users.models import TutorProfile

from .authentication import can_use_mobile
from .models import MobileLessonSchedule, MobileScholarAvailability

Schedule = MobileLessonSchedule
Availability = MobileScholarAvailability
User = get_user_model()


class ScheduleConflict(APIException):
    status_code = 409

    def __init__(self, detail, code="schedule_conflict"):
        super().__init__({"detail": detail, "code": code})


def _job_scope(user):
    if user.role == "student":
        return Job.objects.filter(student=user)
    if user.role == "tutor":
        return Job.objects.filter(awarded_teacher=user)
    raise PermissionDenied("Lesson scheduling is unavailable for this account.")


def _valid_schedule_rows():
    # The stored parties must still agree with the authoritative award; a
    # former participant must not read another student's or scholar's calendar.
    return Schedule.objects.filter(
        job__student_id=F("student_id"),
        job__awarded_teacher_id=F("scholar_id"),
        job__status__in=["Awarded", "Closed"],
    )


def _verified(scholar):
    return can_use_mobile(scholar) and scholar.role == "tutor" and TutorProfile.objects.filter(
        user=scholar, is_verified=True, verification_status="approved",
    ).exists()


def _active_award(job):
    if job.status != "Awarded" or not job.student_id or not job.awarded_teacher_id:
        raise ScheduleConflict("Only an awarded learning request can be scheduled.", "not_awarded")
    if job.student_id == job.awarded_teacher_id:
        raise ScheduleConflict("The award needs review.", "award_inconsistent")
    rows = list(EscrowRecord.objects.select_for_update().filter(job=job)[:2])
    if len(rows) != 1 or rows[0].student_id != job.student_id or rows[0].tutor_id != job.awarded_teacher_id:
        raise ScheduleConflict("The escrow needs review.", "escrow_inconsistent")
    if rows[0].current_state != "held":
        raise ScheduleConflict("Only an active, held award can be scheduled.", "escrow_unavailable")
    if list(Proposal.objects.filter(job=job, status="Awarded").values_list("teacher_id", flat=True)[:2]) != [job.awarded_teacher_id]:
        raise ScheduleConflict("The award needs review.", "award_inconsistent")


def _lock_context(user, job_id, *, require_active=True):
    # Match the existing job -> escrow -> user lock order. Lock both parties
    # by primary key for cross-job student/scholar collision checks.
    job = get_object_or_404(_job_scope(user).select_for_update(), pk=job_id)
    if require_active:
        _active_award(job)
    elif job.status != "Awarded" or not job.student_id or not job.awarded_teacher_id:
        raise ScheduleConflict("This request cannot be changed.", "not_awarded")

    parties = {
        row.pk: row for row in User.objects.select_for_update().filter(
            pk__in=[job.student_id, job.awarded_teacher_id],
        ).order_by("pk")
    }
    student, scholar = parties.get(job.student_id), parties.get(job.awarded_teacher_id)
    if student is None or scholar is None or student.role != "student" or scholar.role != "tutor":
        raise ScheduleConflict("The award needs account review.")
    if not can_use_mobile(parties[user.pk]):
        raise PermissionDenied("This account cannot schedule lessons.")
    schedule = Schedule.objects.select_for_update().filter(job=job).first()
    if schedule and (schedule.student_id != student.pk or schedule.scholar_id != scholar.pk):
        raise ScheduleConflict("The existing schedule needs review.")
    return job, student, scholar, schedule


def _allowed_parties(student, scholar):
    if not can_use_mobile(student) or not _verified(scholar):
        raise ScheduleConflict("The student or scholar is no longer available.", "scholar_unavailable")


def _range_is_future(starts_at, ends_at, max_duration):
    now = timezone.now()
    if (starts_at <= now or ends_at > now + timedelta(days=90)
            or not timedelta(minutes=15) <= ends_at - starts_at <= max_duration):
        raise ScheduleConflict("Choose a valid future time.", "invalid_time")


def _ensure_slot(student, scholar, start, end, job):
    _range_is_future(start, end, timedelta(hours=2))
    if not Availability.objects.filter(
        scholar=scholar, starts_at__lte=start, ends_at__gte=end,
    ).exists():
        raise ScheduleConflict("Choose a time within the scholar's availability.", "outside_availability")
    if _valid_schedule_rows().filter(
        Q(student_id=student.pk) | Q(scholar_id=scholar.pk),
        job__status="Awarded", status=Schedule.Status.SCHEDULED,
        starts_at__lt=end, ends_at__gt=start,
    ).exclude(job=job).exists():
        raise ScheduleConflict("The student or scholar already has a lesson at this time.", "time_conflict")


def _check_revision(schedule, revision):
    if (schedule.revision if schedule else 0) != revision:
        raise ScheduleConflict("The schedule changed. Refresh it before trying again.", "stale_schedule")


def _pending(schedule):
    if not schedule or schedule.proposed_by_id is None:
        return None
    return (
        schedule.proposed_starts_at or schedule.starts_at,
        schedule.proposed_ends_at or schedule.ends_at,
    )


def _clear_proposal(schedule):
    schedule.proposed_by = None
    schedule.proposed_starts_at = None
    schedule.proposed_ends_at = None


def _display_time(start, end):
    start = start.astimezone(utc_timezone.utc)
    end = end.astimezone(utc_timezone.utc)
    return f"{start:%d %b %Y %H:%M}–{end:%d %b %Y %H:%M} UTC"


def _alert(recipient, title, job, text):
    Notification.objects.create(
        user=recipient, type="schedule", title=title,
        body=f'"{job.title}": {text}',
    )


def _counterparty(user, student, scholar):
    return scholar if user.pk == student.pk else student


def schedule_data(schedule, user):
    proposal = _pending(schedule)
    now = timezone.now()
    active = schedule.status == Schedule.Status.SCHEDULED
    phase = schedule.status
    if active:
        phase = ("upcoming" if now < schedule.starts_at else
                 "in_progress" if now < schedule.ends_at else "past_due")
    return {
        "id": schedule.pk,
        "request_id": schedule.job_id,
        "status": schedule.status,
        "phase": phase,
        "starts_at": schedule.starts_at,
        "ends_at": schedule.ends_at,
        "duration_minutes": int((schedule.ends_at - schedule.starts_at).total_seconds() / 60),
        "revision": schedule.revision,
        "pending_proposal": {
            "starts_at": proposal[0], "ends_at": proposal[1],
            "proposed_by_role": "student" if schedule.proposed_by_id == schedule.student_id else "tutor",
            "is_reschedule": active,
            "expired": proposal[0] <= now,
            "can_accept": schedule.proposed_by_id != user.pk and proposal[0] > now
                and schedule.job.status == "Awarded",
            "can_reject": schedule.proposed_by_id != user.pk and schedule.job.status == "Awarded",
            "can_withdraw": schedule.proposed_by_id == user.pk and schedule.job.status == "Awarded",
        } if proposal else None,
        "updated_at": schedule.updated_at,
    }


def request_data(job, user, schedule=None):
    if schedule is None:
        schedule = getattr(job, "mobile_schedule", None)
    if schedule and (schedule.student_id != job.student_id or schedule.scholar_id != job.awarded_teacher_id):
        raise ScheduleConflict("The existing schedule needs review.")
    receipt = getattr(job, "mobile_completion", None)
    return {
        "request_id": job.pk, "request_title": job.title, "request_status": job.status,
        "student_name": job.student.get_full_name() or job.student.username,
        "scholar_name": job.awarded_teacher.get_full_name() or job.awarded_teacher.username,
        "completed_at": receipt.completed_at if receipt else None,
        "schedule": schedule_data(schedule, user) if schedule else None,
    }


def visible_requests(user):
    return _job_scope(user).filter(
        status__in=["Awarded", "Closed"], student__isnull=False, awarded_teacher__isnull=False,
    ).select_related("student", "awarded_teacher", "mobile_schedule", "mobile_completion").order_by("-created_at", "-pk")


def get_request(user, job_id):
    return get_object_or_404(visible_requests(user), pk=job_id)


def calendar_rows(user, *, starts_at=None, ends_at=None, status=None):
    if user.role == "student":
        queryset = _valid_schedule_rows().filter(student=user)
    elif user.role == "tutor":
        queryset = _valid_schedule_rows().filter(scholar=user)
    else:
        raise PermissionDenied("Lesson scheduling is unavailable for this account.")
    if status:
        queryset = queryset.filter(status=status)
    if starts_at is not None:
        queryset = queryset.filter(
            Q(starts_at__lt=ends_at, ends_at__gt=starts_at)
            | Q(proposed_starts_at__lt=ends_at, proposed_ends_at__gt=starts_at)
        )
    return queryset.select_related(
        "job__student", "job__awarded_teacher", "job__mobile_completion",
    ).order_by("starts_at", "pk")


@transaction.atomic
def propose_time(user, job_id, *, starts_at, ends_at, revision):
    job, student, scholar, schedule = _lock_context(user, job_id)
    _allowed_parties(student, scholar)
    _check_revision(schedule, revision)
    _ensure_slot(student, scholar, starts_at, ends_at, job)
    if schedule is None:
        schedule = Schedule.objects.create(
            job=job, student=student, scholar=scholar, starts_at=starts_at, ends_at=ends_at,
            proposed_by=user,
        )
    else:
        pending = _pending(schedule)
        if schedule.status == Schedule.Status.COMPLETED:
            raise ScheduleConflict("This lesson is completed.")
        if pending and pending[0] > timezone.now():
            raise ScheduleConflict("Respond to or cancel the pending proposal first.", "proposal_pending")
        if schedule.status == Schedule.Status.SCHEDULED:
            if schedule.starts_at <= timezone.now() < schedule.ends_at:
                raise ScheduleConflict("A lesson in progress cannot be rescheduled.")
            if (schedule.starts_at, schedule.ends_at) == (starts_at, ends_at):
                raise ScheduleConflict("Choose a different time for rescheduling.")
            schedule.proposed_starts_at = starts_at
            schedule.proposed_ends_at = ends_at
        else:
            schedule.status = Schedule.Status.PENDING
            schedule.starts_at, schedule.ends_at = starts_at, ends_at
            schedule.proposed_starts_at = schedule.proposed_ends_at = None
            schedule.reminder_sent_at = None
        schedule.proposed_by = user
        schedule.revision += 1
        schedule.save()
    _alert(_counterparty(user, student, scholar),
           "Lesson time proposed" if schedule.status == Schedule.Status.PENDING else "Lesson reschedule requested",
           job, f"Please review {_display_time(starts_at, ends_at)}.")
    return request_data(job, user, schedule)


@transaction.atomic
def respond_to_time(user, job_id, *, decision, revision):
    # Rejection is permitted even if the other account is no longer verified,
    # but acceptance requires an active award and both accounts available.
    job, student, scholar, schedule = _lock_context(user, job_id, require_active=decision == "accept")
    _check_revision(schedule, revision)
    proposal = _pending(schedule)
    if not proposal:
        raise ScheduleConflict("There is no time proposal awaiting confirmation.")
    if decision == "withdraw":
        if schedule.proposed_by_id != user.pk:
            raise PermissionDenied("Only the proposer can withdraw this proposal.")
    elif schedule.proposed_by_id == user.pk:
        raise PermissionDenied("Only the other participant can accept or reject this proposal.")
    initial = schedule.status == Schedule.Status.PENDING
    if decision == "accept":
        _allowed_parties(student, scholar)
        if not initial and schedule.starts_at <= timezone.now() < schedule.ends_at:
            raise ScheduleConflict("A lesson in progress cannot be rescheduled.")
        _ensure_slot(student, scholar, *proposal, job)
        schedule.status = Schedule.Status.SCHEDULED
        schedule.starts_at, schedule.ends_at = proposal
        schedule.reminder_sent_at = None
        title = "Lesson scheduled" if initial else "Lesson rescheduled"
        message = f"Confirmed for {_display_time(*proposal)}."
    else:
        if initial:
            schedule.status = Schedule.Status.CANCELLED
        action = "withdrawn" if decision == "withdraw" else "declined"
        title = f"Lesson time {action}" if initial else f"Lesson reschedule {action}"
        message = f"A proposed lesson time was {action}." if initial else "The original lesson time remains unchanged."
    _clear_proposal(schedule)
    schedule.revision += 1
    schedule.save()
    _alert(_counterparty(user, student, scholar), title, job, message)
    return request_data(job, user, schedule)


@transaction.atomic
def cancel_time(user, job_id, *, revision):
    # A cancellation removes the reservation, not the award or its escrow.
    job, student, scholar, schedule = _lock_context(user, job_id, require_active=False)
    _check_revision(schedule, revision)
    if not schedule or schedule.status not in (Schedule.Status.PENDING, Schedule.Status.SCHEDULED):
        raise ScheduleConflict("This lesson has no active time to cancel.")
    if schedule.status == Schedule.Status.SCHEDULED and schedule.starts_at <= timezone.now():
        raise ScheduleConflict("A lesson that has already started cannot be cancelled.")
    schedule.status = Schedule.Status.CANCELLED
    _clear_proposal(schedule)
    schedule.revision += 1
    schedule.save()
    _alert(_counterparty(user, student, scholar), "Lesson time cancelled", job,
           "The reserved time was cancelled. The award and escrow are unchanged.")
    return request_data(job, user, schedule)


def _scholar_account(user):
    if user.role != "tutor":
        raise PermissionDenied("Only scholars can manage their availability.")
    scholar = User.objects.select_for_update().get(pk=user.pk)
    if not _verified(scholar):
        raise PermissionDenied("Scholar verification is required to manage availability.")
    return scholar


def availability_data(slot):
    return {"id": slot.pk, "starts_at": slot.starts_at, "ends_at": slot.ends_at}


def availability_rows(scholar_id):
    return Availability.objects.filter(scholar_id=scholar_id, ends_at__gt=timezone.now()).order_by("starts_at", "pk")


@transaction.atomic
def add_availability(user, *, starts_at, ends_at):
    scholar = _scholar_account(user)
    _range_is_future(starts_at, ends_at, timedelta(hours=8))
    windows = availability_rows(scholar.pk)
    existing = windows.filter(starts_at=starts_at, ends_at=ends_at).first()
    if existing:
        return existing, False
    if windows.count() >= 100:
        raise ScheduleConflict("You can have up to 100 upcoming availability windows.")
    if windows.filter(starts_at__lt=ends_at, ends_at__gt=starts_at).exists():
        raise ScheduleConflict("Availability windows cannot overlap.", "availability_overlap")
    return Availability.objects.create(
        scholar=scholar, starts_at=starts_at, ends_at=ends_at,
    ), True


@transaction.atomic
def remove_availability(user, slot_id):
    scholar = _scholar_account(user)
    slot = get_object_or_404(Availability.objects.filter(scholar=scholar), pk=slot_id)
    if _valid_schedule_rows().filter(
        scholar=scholar, job__status="Awarded", status=Schedule.Status.SCHEDULED,
        starts_at__lt=slot.ends_at, ends_at__gt=max(slot.starts_at, timezone.now()),
    ).exists():
        raise ScheduleConflict("Cancel or reschedule the confirmed lesson before removing this window.")
    slot.delete()


def complete_scheduled_time(job):
    """Called inside the existing completion transaction after payment receipt."""
    schedule = Schedule.objects.select_for_update().filter(
        job=job, student_id=job.student_id, scholar_id=job.awarded_teacher_id,
    ).first()
    if schedule is None or schedule.status in (Schedule.Status.COMPLETED, Schedule.Status.CANCELLED):
        return
    schedule.status = (Schedule.Status.COMPLETED if schedule.status == Schedule.Status.SCHEDULED
                       else Schedule.Status.CANCELLED)
    _clear_proposal(schedule)
    schedule.revision += 1
    schedule.save()


@transaction.atomic
def _send_reminder(job_id, now):
    job = Job.objects.select_for_update().filter(pk=job_id, status="Awarded").first()
    if job is None:
        return False
    schedule = _valid_schedule_rows().filter(
        job=job, status=Schedule.Status.SCHEDULED, starts_at__gt=now,
        starts_at__lte=now + timedelta(minutes=30), reminder_sent_at__isnull=True,
    ).first()
    if schedule is None or not can_use_mobile(schedule.student) or not _verified(schedule.scholar):
        return False
    try:
        _active_award(job)
    except ScheduleConflict:
        return False
    for recipient in (schedule.student, schedule.scholar):
        _alert(recipient, "Upcoming lesson reminder", job,
               f"Your lesson starts at {_display_time(schedule.starts_at, schedule.ends_at)}.")
    schedule.reminder_sent_at = now
    schedule.save(update_fields=["reminder_sent_at", "updated_at"])
    return True


def send_due_reminders(*, now=None, limit=200):
    """Create in-app reminders once per confirmed interval, never push notifications."""
    now = now or timezone.now()
    due_jobs = list(_valid_schedule_rows().filter(
        job__status="Awarded", status=Schedule.Status.SCHEDULED, starts_at__gt=now,
        starts_at__lte=now + timedelta(minutes=30), reminder_sent_at__isnull=True,
    ).order_by("starts_at").values_list("job_id", flat=True)[:limit])
    return sum(_send_reminder(job_id, now) for job_id in due_jobs)
