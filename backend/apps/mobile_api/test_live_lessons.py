from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta
from threading import Barrier
from uuid import uuid4

from django.db import close_old_connections
from django.test import skipUnlessDBFeature
from django.utils import timezone
from rest_framework.test import APIClient, APITestCase, APITransactionTestCase

from apps.payments.models import EscrowRecord
from apps.users.models import TutorProfile

from .live_lesson_service import LEASE, purge_expired_signals
from .models import MobileLessonSchedule, MobileLiveLesson, MobileLiveParticipant
from .test_scheduling import LEARNING, SchedulingFixture


BASE = "/api/v1/live-lessons/requests/"
OFFER = "v=0\r\ns=offer\r\n"
ANSWER = "v=0\r\ns=answer\r\n"


class LiveLessonTests(SchedulingFixture, APITestCase):
    def setUp(self):
        super().setUp()
        self.client_ids = {self.student.pk: str(uuid4()), self.scholar.pk: str(uuid4())}

    def live_url(self, action=""):
        return f"{BASE}{self.job.pk}/" + (f"{action}/" if action else "")

    def open_interval(self):
        self.schedule_lesson()
        now = timezone.now()
        MobileLessonSchedule.objects.filter(job=self.job).update(
            starts_at=now - timedelta(minutes=1), ends_at=now + timedelta(minutes=29),
        )

    def status(self, user):
        self.authorize(user)
        return self.client.get(self.live_url())

    def join(self, user, client_id=None):
        self.authorize(user)
        return self.client.post(self.live_url("join"), {
            "client_id": client_id or self.client_ids.get(user.pk, str(uuid4())),
        }, format="json")

    def action(self, user, room, action="heartbeat", client_id=None, **extra):
        self.authorize(user)
        return self.client.post(self.live_url("action"), {
            "room_id": str(room["room_id"]),
            "client_id": client_id or self.client_ids.get(user.pk, str(uuid4())),
            "action": action, **extra,
        }, format="json")

    def pair(self):
        self.open_interval()
        first = self.join(self.scholar)
        self.assertEqual(first.status_code, 200, first.data)
        self.assertFalse(first.data["peer_present"])
        second = self.join(self.student)
        self.assertEqual(second.status_code, 200, second.data)
        self.assertTrue(second.data["peer_present"])
        self.assertEqual(first.data["room_id"], second.data["room_id"])
        return second.data

    def offer(self, room, sdp=OFFER):
        return self.action(self.scholar, room, "signal", generation=room["generation"],
                           signal_type="offer", sdp=sdp)

    def test_private_authenticated_routes(self):
        self.open_interval()
        self.client.credentials()
        self.assertEqual(self.client.get(self.live_url()).status_code, 401)
        for user in (self.other_student, self.other_scholar, self.unverified):
            self.assertEqual(self.status(user).status_code, 404)
            self.assertEqual(self.join(user).status_code, 404)
        self.assertFalse(MobileLiveLesson.objects.exists())

    def test_join_requires_confirmed_current_interval(self):
        self.assertEqual(self.status(self.student).data["phase"], "not_scheduled")
        self.assertEqual(self.join(self.student).status_code, 409)
        self.add_slot()
        self.assertEqual(self.propose().status_code, 200)
        self.assertEqual(self.join(self.student).status_code, 409)
        self.assertEqual(self.respond().status_code, 200)
        self.assertEqual(self.status(self.student).data["phase"], "upcoming")
        self.assertEqual(self.join(self.student).data["code"], "live_upcoming")
        self.assertFalse(MobileLiveLesson.objects.exists())

    def test_join_idempotent_and_two_device_conflict(self):
        room = self.pair()
        again = self.join(self.student)
        self.assertEqual(again.status_code, 200)
        self.assertEqual(again.data["generation"], room["generation"])
        self.assertEqual(self.join(self.student, str(uuid4())).data["code"], "live_already_joined")
        self.assertEqual(MobileLiveLesson.objects.count(), 1)
        self.assertEqual(MobileLiveParticipant.objects.count(), 2)
        self.assert_escrow_unchanged()

    def test_offer_answer_only_reaches_other_party(self):
        room = self.pair()
        sent = self.offer(room)
        self.assertEqual(sent.status_code, 200, sent.data)
        self.assertIsNone(sent.data["remote_signal"])
        received = self.action(self.student, room)
        self.assertEqual(received.data["remote_signal"], {"type": "offer", "sdp": OFFER})
        sent_answer = self.action(self.student, room, "signal", generation=room["generation"],
                                  signal_type="answer", sdp=ANSWER)
        self.assertEqual(sent_answer.status_code, 200, sent_answer.data)
        received_answer = self.action(self.scholar, room)
        self.assertEqual(received_answer.data["remote_signal"], {"type": "answer", "sdp": ANSWER})
        self.assertEqual(received_answer["Cache-Control"], "no-store")
        self.assertNotIn("remote_signal", self.status(self.student).data)
        self.assertEqual(self.offer(room).status_code, 200)
        self.assertEqual(self.offer(room, "v=0\r\ns=different\r\n").status_code, 409)
        self.assert_escrow_unchanged()

    def test_signaling_rejects_wrong_role_generation_or_missing_offer(self):
        room = self.pair()
        self.assertEqual(self.action(self.student, room, "signal", generation=room["generation"],
                                    signal_type="offer", sdp=OFFER).status_code, 403)
        missing = self.action(self.student, room, "signal", generation=room["generation"],
                              signal_type="answer", sdp=ANSWER)
        self.assertEqual(missing.data["code"], "live_offer_missing")
        stale = self.action(self.scholar, room, "signal", generation=1, signal_type="offer", sdp=OFFER)
        self.assertEqual(stale.data["code"], "stale_live_generation")
        self.assertEqual(self.offer(room, "not an SDP").status_code, 400)
        self.assertEqual(self.offer(room, "v=0" + "a" * 65536).status_code, 400)
        self.assertEqual(self.action(self.other_student, room).status_code, 404)

    def test_stale_device_room_and_rejoin(self):
        room = self.pair()
        self.assertEqual(self.offer(room).status_code, 200)
        self.assertEqual(self.action(self.student, room, client_id=str(uuid4())).status_code, 409)
        other_room = {**room, "room_id": str(uuid4())}
        self.assertEqual(self.action(self.student, other_room).data["code"], "stale_live_room")
        left = self.action(self.student, room, "leave")
        self.assertEqual(left.status_code, 200)
        self.assertFalse(left.data["participants"]["student"]["present"])
        self.assertEqual(MobileLiveLesson.objects.get().offer, "")
        self.assertFalse(self.action(self.scholar, room).data["peer_present"])
        self.assertEqual(self.action(self.student, room).status_code, 409)
        new_client = str(uuid4())
        rejoined = self.join(self.student, new_client)
        self.assertEqual(rejoined.status_code, 200)
        self.assertGreater(rejoined.data["generation"], room["generation"])
        self.assertEqual(self.action(self.student, room).status_code, 409)
        self.assert_escrow_unchanged()

    def test_expired_peer_clears_signal_and_allows_rejoin(self):
        room = self.pair()
        self.assertEqual(self.offer(room).status_code, 200)
        MobileLiveParticipant.objects.filter(role="student").update(last_seen_at=timezone.now() - LEASE)
        heartbeat = self.action(self.scholar, room)
        self.assertEqual(heartbeat.status_code, 200)
        self.assertFalse(heartbeat.data["peer_present"])
        self.assertEqual(MobileLiveLesson.objects.get().offer, "")
        new = self.join(self.student, str(uuid4()))
        self.assertEqual(new.status_code, 200)
        self.assertGreater(new.data["generation"], room["generation"])

    def test_presence_uses_bounded_server_intervals(self):
        room = self.pair()
        MobileLiveParticipant.objects.filter(role="student").update(
            last_seen_at=timezone.now() - timedelta(seconds=5),
        )
        result = self.action(self.student, room)
        self.assertGreaterEqual(result.data["participants"]["student"]["presence_seconds"], 5)
        self.assertLess(result.data["participants"]["student"]["presence_seconds"], 20)
        MobileLiveParticipant.objects.filter(role="student").update(last_seen_at=timezone.now() - LEASE)
        self.assertEqual(self.action(self.student, room).status_code, 409)
        self.assertLess(MobileLiveParticipant.objects.get(role="student").presence_ms, 20000)

    def test_frozen_escrow_and_unverified_scholar_block_live_actions(self):
        room = self.pair()
        EscrowRecord.objects.filter(job=self.job).update(current_state="frozen")
        self.assertEqual(self.status(self.student).data["phase"], "unavailable")
        self.assertEqual(self.action(self.student, room).status_code, 409)
        EscrowRecord.objects.filter(job=self.job).update(current_state="held")
        TutorProfile.objects.filter(user=self.scholar).update(is_verified=False)
        self.assertEqual(self.join(self.student).status_code, 409)
        self.assertEqual(self.action(self.scholar, room).status_code, 409)

    def test_end_rejects_access_and_cleanup_keeps_presence(self):
        room = self.pair()
        self.assertEqual(self.offer(room).status_code, 200)
        now = timezone.now()
        # Clock progresses past the actual room end (same confirmed interval).
        from unittest.mock import patch
        later = MobileLiveLesson.objects.get().ends_at + timedelta(seconds=1)
        with patch("apps.mobile_api.live_lesson_service.timezone.now", return_value=later):
            self.assertEqual(self.status(self.student).data["phase"], "ended")
            self.assertEqual(self.action(self.student, room).status_code, 409)
            self.assertEqual(self.join(self.student).status_code, 409)
        self.assertEqual(purge_expired_signals(now=now), 0)
        self.assertEqual(purge_expired_signals(now=later), 1)
        stored = MobileLiveLesson.objects.get()
        self.assertEqual(stored.offer, "")
        self.assertEqual(stored.answer, "")
        self.assertFalse(stored.participants.filter(client_id__isnull=False).exists())
        self.assertEqual(stored.participants.filter(first_joined_at__isnull=False).count(), 2)
        self.assertEqual(purge_expired_signals(now=later), 0)
        self.assert_escrow_unchanged()

    def test_new_confirmed_interval_cannot_use_old_room(self):
        room = self.pair()
        now = timezone.now()
        MobileLessonSchedule.objects.filter(job=self.job).update(
            starts_at=now - timedelta(seconds=30), ends_at=now + timedelta(minutes=30),
        )
        self.assertEqual(self.action(self.scholar, room).data["code"], "stale_live_room")
        new_room = self.join(self.scholar)
        self.assertEqual(new_room.status_code, 200)
        self.assertNotEqual(new_room.data["room_id"], room["room_id"])
        self.assertFalse(new_room.data["peer_present"])

    def test_explicit_completion_clears_signaling_not_before(self):
        room = self.pair()
        self.assertEqual(self.offer(room).status_code, 200)
        self.assert_escrow_unchanged()
        self.authorize(self.student)
        result = self.client.post(f"{LEARNING}{self.job.pk}/completion/", {}, format="json")
        self.assertEqual(result.status_code, 200, result.data)
        self.assertEqual(EscrowRecord.objects.get(job=self.job).current_state, "released")
        self.assertEqual(MobileLiveLesson.objects.get().offer, "")
        self.assertFalse(MobileLiveParticipant.objects.filter(client_id__isnull=False).exists())
        self.assertEqual(self.status(self.student).data["phase"], "ended")
        self.assertEqual(self.join(self.student).status_code, 409)

    def test_reset_invalidates_previous_signals_until_new_negotiation(self):
        room = self.pair()
        self.assertEqual(self.offer(room).status_code, 200)
        reset = self.action(self.student, room, "reset", generation=room["generation"])
        self.assertEqual(reset.status_code, 200)
        self.assertGreater(reset.data["generation"], room["generation"])
        self.assertIsNone(reset.data["remote_signal"])
        self.assertEqual(self.offer(room).data["code"], "stale_live_generation")
        self.assertEqual(self.offer(reset.data).status_code, 200)

    def test_offer_requires_peer_presence(self):
        self.open_interval()
        room = self.join(self.scholar).data
        self.assertEqual(self.offer(room).data["code"], "live_peer_absent")
        self.assertEqual(MobileLiveLesson.objects.get().offer, "")


class LiveLessonConcurrencyTests(SchedulingFixture, APITransactionTestCase):
    @skipUnlessDBFeature("has_select_for_update")
    def test_concurrent_joins_create_one_room_and_one_active_device(self):
        self.schedule_lesson()
        now = timezone.now()
        MobileLessonSchedule.objects.filter(job=self.job).update(
            starts_at=now - timedelta(minutes=1), ends_at=now + timedelta(minutes=29),
        )
        barrier = Barrier(2)
        url = f"{BASE}{self.job.pk}/join/"

        def join():
            close_old_connections()
            try:
                client = self.authorize(self.student, APIClient())
                barrier.wait(timeout=10)
                response = client.post(url, {"client_id": str(uuid4())}, format="json")
                return response.status_code
            finally:
                close_old_connections()

        with ThreadPoolExecutor(max_workers=2) as executor:
            first = executor.submit(join)
            second = executor.submit(join)
            self.assertEqual(sorted([first.result(timeout=20), second.result(timeout=20)]), [200, 409])
        self.assertEqual(MobileLiveLesson.objects.count(), 1)
        self.assertEqual(MobileLiveParticipant.objects.filter(client_id__isnull=False).count(), 1)
        self.assert_escrow_unchanged()
