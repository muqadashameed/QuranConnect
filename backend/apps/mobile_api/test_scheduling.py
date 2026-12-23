from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta, timezone as utc_timezone
from decimal import Decimal
from threading import Barrier

from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.db import close_old_connections
from django.test import skipUnlessDBFeature
from django.utils import timezone
from rest_framework.authtoken.models import Token
from rest_framework.test import APIClient, APITestCase, APITransactionTestCase

from apps.bookings.models import Job, Proposal
from apps.notifications.models import Notification
from apps.payments.models import EscrowRecord, Wallet, WalletTransaction
from apps.users.models import TutorProfile

from .models import MobileLessonSchedule, MobileScholarAvailability
from .scheduling_service import send_due_reminders

User = get_user_model()
BASE = "/api/v1/scheduling/"
LEARNING = "/api/v1/learning/requests/"


class SchedulingFixture:
    def setUp(self):
        super().setUp()
        cache.clear()
        self.student = User.objects.create_user(username="schedule_student", role="student")
        self.other_student = User.objects.create_user(username="schedule_second_student", role="student")
        self.scholar = User.objects.create_user(username="schedule_scholar", role="tutor")
        self.other_scholar = User.objects.create_user(username="schedule_second_scholar", role="tutor")
        self.unverified = User.objects.create_user(username="schedule_unverified", role="tutor")
        for scholar in [self.scholar, self.other_scholar]:
            TutorProfile.objects.create(user=scholar, certification="test/certificate.pdf",
                                        is_verified=True, verification_status="approved")
        for student in [self.student, self.other_student]:
            Wallet.objects.create(user=student, balance=Decimal("100.00"))
        self.tokens = {
            user.pk: Token.objects.create(user=user).key
            for user in [self.student, self.other_student, self.scholar, self.other_scholar, self.unverified]
        }
        self.start = (timezone.now() + timedelta(days=2)).replace(second=0, microsecond=0)
        self.end = self.start + timedelta(hours=1)
        self.job = self.award_job(self.student, self.scholar)

    def authorize(self, user, client=None):
        client = client or self.client
        client.credentials(HTTP_AUTHORIZATION=f"Token {self.tokens[user.pk]}")
        return client

    def award_job(self, student, scholar):
        job = Job.objects.create(
            student=student, title="Learn Tajweed", description="Practice Quran",
            course="Tajweed", budget="$10.00 - $20.00", schedule="Evenings",
            duration="One lesson", preferred_gender="Any",
        )
        proposal = Proposal.objects.create(
            job=job, teacher=scholar, hourly_rate="15.00", proposal_text="Practice session",
        )
        self.authorize(student)
        response = self.client.post(
            f"{LEARNING}{job.pk}/proposals/{proposal.pk}/award/", {}, format="json",
        )
        self.assertEqual(response.status_code, 200, response.data)
        job.refresh_from_db()
        return job

    def endpoint(self, action="", job=None):
        job = job or self.job
        return f"{BASE}requests/{job.pk}/" + (f"{action}/" if action else "")

    def payload(self, starts_at=None, ends_at=None, **extra):
        return {
            "starts_at": (starts_at or self.start).isoformat(),
            "ends_at": (ends_at or self.end).isoformat(), **extra,
        }

    def add_slot(self, scholar=None, starts_at=None, ends_at=None):
        self.authorize(scholar or self.scholar)
        response = self.client.post(f"{BASE}availability/", self.payload(
            starts_at or self.start, ends_at or self.start + timedelta(hours=4),
        ), format="json")
        self.assertEqual(response.status_code, 201, response.data)
        return response.data["id"]

    def propose(self, who=None, job=None, revision=0, starts_at=None, ends_at=None):
        self.authorize(who or self.scholar)
        return self.client.post(self.endpoint("propose", job),
                                self.payload(starts_at, ends_at, revision=revision), format="json")

    def respond(self, who=None, job=None, revision=1, decision="accept"):
        self.authorize(who or self.student)
        return self.client.post(self.endpoint("respond", job),
                                {"decision": decision, "revision": revision}, format="json")

    def schedule_lesson(self):
        self.add_slot()
        proposed = self.propose()
        self.assertEqual(proposed.status_code, 200, proposed.data)
        accepted = self.respond()
        self.assertEqual(accepted.status_code, 200, accepted.data)
        return accepted.data["schedule"]

    def assert_escrow_unchanged(self):
        self.assertEqual(EscrowRecord.objects.get(job=self.job).current_state, "held")
        self.assertEqual(Job.objects.get(pk=self.job.pk).status, "Awarded")
        self.assertEqual(Wallet.objects.get(user=self.student).balance, Decimal("85.00"))
        self.assertEqual(WalletTransaction.objects.filter(wallet__user=self.student).count(), 1)
        self.assertFalse(WalletTransaction.objects.filter(wallet__user=self.scholar).exists())


class SchedulingTests(SchedulingFixture, APITestCase):
    def test_authentication_and_role_restrictions(self):
        self.client.credentials()
        self.assertEqual(self.client.get(f"{BASE}lessons/").status_code, 401)
        self.authorize(self.student)
        self.assertEqual(self.client.post(f"{BASE}availability/", self.payload(), format="json").status_code, 403)
        self.authorize(self.unverified)
        self.assertEqual(self.client.post(f"{BASE}availability/", self.payload(), format="json").status_code, 403)

    def test_request_detail_and_calendar_are_private(self):
        self.schedule_lesson()
        for actor in (self.other_student, self.other_scholar):
            self.authorize(actor)
            self.assertEqual(self.client.get(self.endpoint()).status_code, 404)
            self.assertEqual(self.client.get(self.endpoint("availability")).status_code, 404)
            self.assertEqual(self.client.get(f"{BASE}lessons/").data["count"], 0)
            self.assertEqual(self.client.get(f"{BASE}requests/").data["count"], 0)
            self.assertEqual(self.propose(actor, revision=2).status_code, 404)
            self.assertEqual(self.respond(actor, revision=2).status_code, 404)
        for actor in (self.student, self.scholar):
            self.authorize(actor)
            data = self.client.get(self.endpoint()).data
            self.assertEqual(data["request_title"], "Learn Tajweed")
            self.assertEqual(data["schedule"]["status"], "scheduled")
            self.assertEqual(self.client.get(f"{BASE}lessons/").data["count"], 1)

    def test_awarded_request_visible_before_scheduling(self):
        self.authorize(self.student)
        result = self.client.get(f"{BASE}requests/")
        self.assertEqual(result.status_code, 200)
        self.assertEqual(result.data["count"], 1)
        self.assertIsNone(result.data["results"][0]["schedule"])
        self.assertEqual(self.client.get(f"{BASE}lessons/").data["count"], 0)

    def test_available_windows_are_scoped_and_duplicates_idempotent(self):
        slot_id = self.add_slot()
        self.authorize(self.scholar)
        retry = self.client.post(f"{BASE}availability/", self.payload(
            self.start, self.start + timedelta(hours=4),
        ), format="json")
        self.assertEqual(retry.status_code, 200)
        self.assertEqual(retry.data["id"], slot_id)
        self.assertEqual(MobileScholarAvailability.objects.count(), 1)
        self.authorize(self.other_scholar)
        self.assertEqual(self.client.delete(f"{BASE}availability/{slot_id}/").status_code, 404)
        self.assertEqual(self.client.get(f"{BASE}availability/").data["count"], 0)
        self.authorize(self.student)
        result = self.client.get(self.endpoint("availability"))
        self.assertEqual(result.data["results"][0]["id"], slot_id)

    def test_bad_time_ranges_rejected_and_offsets_normalized(self):
        self.authorize(self.scholar)
        for payload in [
            {"starts_at": "2027-01-01T10:00:00", "ends_at": "2027-01-01T11:00:00"},
            self.payload(self.end, self.start),
            self.payload(timezone.now() - timedelta(hours=1), timezone.now() + timedelta(hours=1)),
            self.payload(self.start, self.start + timedelta(minutes=10)),
            self.payload(self.start, self.start + timedelta(hours=9)),
            self.payload(self.start + timedelta(days=91), self.end + timedelta(days=91)),
        ]:
            result = self.client.post(f"{BASE}availability/", payload, format="json")
            self.assertEqual(result.status_code, 400, result.data)
        zone = utc_timezone(timedelta(hours=5))
        result = self.client.post(f"{BASE}availability/", self.payload(
            self.start.astimezone(zone), self.end.astimezone(zone),
        ), format="json")
        self.assertEqual(result.status_code, 201, result.data)
        self.assertEqual(MobileScholarAvailability.objects.get().starts_at, self.start)

    def test_availability_overlap_rejected_adjacent_allowed(self):
        self.add_slot(starts_at=self.start, ends_at=self.end)
        result = self.client.post(f"{BASE}availability/", self.payload(
            self.start + timedelta(minutes=30), self.end + timedelta(minutes=30),
        ), format="json")
        self.assertEqual(result.status_code, 409)
        self.add_slot(starts_at=self.end, ends_at=self.end + timedelta(hours=1))
        self.assertEqual(MobileScholarAvailability.objects.count(), 2)

    def test_proposal_requires_available_time_and_valid_award(self):
        result = self.propose()
        self.assertEqual(result.status_code, 409)
        self.assertEqual(result.data["code"], "outside_availability")
        self.add_slot()
        EscrowRecord.objects.filter(job=self.job).update(current_state="frozen")
        self.assertEqual(self.propose().status_code, 409)
        self.assertFalse(MobileLessonSchedule.objects.exists())

    def test_propose_accept_notify_and_preserve_wallet(self):
        self.add_slot()
        result = self.propose()
        self.assertEqual(result.status_code, 200)
        self.assertEqual(result.data["schedule"]["status"], "pending")
        self.assertFalse(result.data["schedule"]["pending_proposal"]["can_accept"])
        self.assertEqual(Notification.objects.filter(type="schedule", user=self.student).count(), 1)
        self.assertEqual(self.respond(who=self.scholar).status_code, 403)
        result = self.respond()
        self.assertEqual(result.status_code, 200)
        self.assertEqual(result.data["schedule"]["revision"], 2)
        self.assertIsNone(result.data["schedule"]["pending_proposal"])
        self.assertEqual(Notification.objects.filter(type="schedule", user=self.scholar).count(), 1)
        self.assert_escrow_unchanged()

    def test_stale_retries_do_not_duplicate_notifications(self):
        self.schedule_lesson()
        self.assertEqual(self.respond().status_code, 409)
        self.assertEqual(self.propose(revision=0).status_code, 409)
        self.assertEqual(Notification.objects.filter(type="schedule").count(), 2)
        self.assertEqual(MobileLessonSchedule.objects.count(), 1)

    def test_initial_rejection_then_new_proposal(self):
        self.add_slot()
        self.assertEqual(self.propose().status_code, 200)
        result = self.respond(decision="reject")
        self.assertEqual(result.data["schedule"]["status"], "cancelled")
        self.assertEqual(self.propose(revision=2).status_code, 200)
        self.assertEqual(self.respond(revision=3).data["schedule"]["status"], "scheduled")
        self.assert_escrow_unchanged()

    def test_pending_reschedule_keeps_original_and_rejection_restores_it(self):
        self.schedule_lesson()
        new_start = self.start + timedelta(hours=2)
        result = self.propose(who=self.student, revision=2, starts_at=new_start,
                              ends_at=new_start + timedelta(hours=1))
        self.assertEqual(result.status_code, 200, result.data)
        self.assertEqual(result.data["schedule"]["starts_at"], self.start)
        self.assertTrue(result.data["schedule"]["pending_proposal"]["is_reschedule"])
        result = self.respond(who=self.scholar, revision=3, decision="reject")
        self.assertEqual(result.data["schedule"]["starts_at"], self.start)
        self.assertIsNone(result.data["schedule"]["pending_proposal"])
        self.assertEqual(result.data["schedule"]["status"], "scheduled")

    def test_reschedule_accept_moves_time_without_extra_payment(self):
        self.schedule_lesson()
        new_start = self.start + timedelta(hours=2)
        self.assertEqual(self.propose(who=self.student, revision=2, starts_at=new_start,
                                      ends_at=new_start + timedelta(hours=1)).status_code, 200)
        result = self.respond(who=self.scholar, revision=3)
        self.assertEqual(result.status_code, 200, result.data)
        self.assertEqual(result.data["schedule"]["starts_at"], new_start)
        self.assert_escrow_unchanged()

    def test_proposer_can_withdraw_change_without_canceling_confirmed_time(self):
        self.schedule_lesson()
        new_start = self.start + timedelta(hours=2)
        self.propose(who=self.student, revision=2, starts_at=new_start, ends_at=new_start + timedelta(hours=1))
        self.assertEqual(self.respond(who=self.scholar, revision=3, decision="withdraw").status_code, 403)
        result = self.respond(who=self.student, revision=3, decision="withdraw")
        self.assertEqual(result.data["schedule"]["status"], "scheduled")
        self.assertEqual(result.data["schedule"]["starts_at"], self.start)

    def test_acceptance_rechecks_conflict_for_same_scholar(self):
        self.add_slot()
        job2 = self.award_job(self.other_student, self.scholar)
        self.assertEqual(self.propose().status_code, 200)
        self.assertEqual(self.propose(job=job2).status_code, 200)
        self.assertEqual(self.respond().status_code, 200)
        result = self.respond(who=self.other_student, job=job2)
        self.assertEqual(result.status_code, 409, result.data)
        self.assertEqual(result.data["code"], "time_conflict")
        self.assertEqual(MobileLessonSchedule.objects.filter(status="scheduled").count(), 1)

    def test_student_conflict_across_different_scholars(self):
        self.schedule_lesson()
        job2 = self.award_job(self.student, self.other_scholar)
        self.add_slot(self.other_scholar)
        result = self.propose(who=self.other_scholar, job=job2)
        self.assertEqual(result.status_code, 409)
        self.assertEqual(result.data["code"], "time_conflict")

    def test_adjacent_lessons_do_not_overlap(self):
        self.schedule_lesson()
        job2 = self.award_job(self.other_student, self.scholar)
        result = self.propose(job=job2, starts_at=self.end, ends_at=self.end + timedelta(hours=1))
        self.assertEqual(result.status_code, 200, result.data)
        self.assertEqual(self.respond(who=self.other_student, job=job2).status_code, 200)

    def test_removing_availability_after_proposal_blocks_acceptance(self):
        slot_id = self.add_slot()
        self.propose()
        self.authorize(self.scholar)
        self.assertEqual(self.client.delete(f"{BASE}availability/{slot_id}/").status_code, 204)
        self.assertEqual(self.respond().data["code"], "outside_availability")

    def test_cancellation_preserves_escrow_and_releases_slot(self):
        slot_id = self.add_slot()
        self.propose()
        self.respond()
        self.authorize(self.scholar)
        url = f"{BASE}availability/{slot_id}/"
        self.assertEqual(self.client.delete(url).status_code, 409)
        self.authorize(self.student)
        result = self.client.post(self.endpoint("cancel"), {"revision": 2}, format="json")
        self.assertEqual(result.data["schedule"]["status"], "cancelled")
        self.assert_escrow_unchanged()
        self.authorize(self.scholar)
        self.assertEqual(self.client.delete(url).status_code, 204)

    def test_calendar_range_and_status_filters(self):
        self.schedule_lesson()
        self.authorize(self.student)
        result = self.client.get(f"{BASE}lessons/", self.payload(
            self.start - timedelta(minutes=1), self.end + timedelta(minutes=1), status="scheduled",
        ))
        self.assertEqual(result.data["count"], 1)
        result = self.client.get(f"{BASE}lessons/", self.payload(
            self.end, self.end + timedelta(hours=1),
        ))
        self.assertEqual(result.data["count"], 0)
        self.assertEqual(self.client.get(f"{BASE}lessons/", {"status": "completed"}).data["count"], 0)
        self.assertEqual(self.client.get(f"{BASE}lessons/", {"starts_at": self.start.isoformat()}).status_code, 400)

    def test_reminders_once_per_confirmed_time(self):
        self.schedule_lesson()
        now = self.start - timedelta(minutes=20)
        self.assertEqual(send_due_reminders(now=now), 1)
        self.assertEqual(send_due_reminders(now=now), 0)
        self.assertEqual(Notification.objects.filter(title="Upcoming lesson reminder").count(), 2)
        self.assert_escrow_unchanged()

    def test_expired_initial_proposal_cannot_be_accepted_and_can_be_replaced(self):
        self.add_slot()
        self.propose()
        now = timezone.now()
        MobileLessonSchedule.objects.filter(job=self.job).update(
            starts_at=now - timedelta(hours=2), ends_at=now - timedelta(hours=1),
        )
        self.authorize(self.student)
        pending = self.client.get(self.endpoint()).data["schedule"]["pending_proposal"]
        self.assertTrue(pending["expired"])
        self.assertFalse(pending["can_accept"])
        self.assertEqual(self.respond().data["code"], "invalid_time")
        self.assertEqual(self.propose(revision=1).status_code, 200)
        self.assertEqual(self.respond(revision=2).status_code, 200)

    def test_reminder_resets_on_confirmed_reschedule(self):
        self.schedule_lesson()
        self.assertEqual(send_due_reminders(now=self.start - timedelta(minutes=20)), 1)
        start = self.start + timedelta(hours=2)
        end = start + timedelta(hours=1)
        self.assertEqual(self.propose(revision=2, starts_at=start, ends_at=end).status_code, 200)
        self.assertEqual(self.respond(revision=3).status_code, 200)
        self.assertEqual(send_due_reminders(now=start - timedelta(minutes=20)), 1)
        self.assertEqual(send_due_reminders(now=start - timedelta(minutes=20)), 0)
        self.assertEqual(Notification.objects.filter(title="Upcoming lesson reminder").count(), 4)
        self.assert_escrow_unchanged()

    def test_completion_marks_scheduled_lesson_complete_without_changing_receipt(self):
        self.schedule_lesson()
        self.authorize(self.student)
        result = self.client.post(f"{LEARNING}{self.job.pk}/completion/", {}, format="json")
        self.assertEqual(result.status_code, 200, result.data)
        self.assertEqual(EscrowRecord.objects.get(job=self.job).current_state, "released")
        self.assertEqual(MobileLessonSchedule.objects.get(job=self.job).status, "completed")
        self.assertEqual(Wallet.objects.get(user=self.scholar).balance, Decimal("15.00"))
        self.assertEqual(self.client.get(self.endpoint()).data["schedule"]["status"], "completed")
        result = self.client.post(f"{LEARNING}{self.job.pk}/completion/", {}, format="json")
        self.assertTrue(result.data["replayed"])
        self.assertEqual(WalletTransaction.objects.filter(wallet__user=self.scholar).count(), 1)

    def test_verification_revoked_before_accepting(self):
        self.add_slot()
        self.propose()
        TutorProfile.objects.filter(user=self.scholar).update(is_verified=False, verification_status="rejected")
        self.assertEqual(self.respond().data["code"], "scholar_unavailable")


class SchedulingConcurrencyTests(SchedulingFixture, APITransactionTestCase):
    @skipUnlessDBFeature("has_select_for_update")
    def test_simultaneous_acceptance_for_same_scholar_confirms_only_one(self):
        self.add_slot()
        job2 = self.award_job(self.other_student, self.scholar)
        self.assertEqual(self.propose().status_code, 200)
        self.assertEqual(self.propose(job=job2).status_code, 200)
        barrier = Barrier(2)

        def accept(student, job):
            close_old_connections()
            try:
                client = self.authorize(student, APIClient())
                barrier.wait(timeout=10)
                response = client.post(self.endpoint("respond", job),
                                       {"revision": 1, "decision": "accept"}, format="json")
                return response.status_code
            finally:
                close_old_connections()

        with ThreadPoolExecutor(max_workers=2) as executor:
            first = executor.submit(accept, self.student, self.job)
            second = executor.submit(accept, self.other_student, job2)
            self.assertEqual(sorted([first.result(timeout=20), second.result(timeout=20)]), [200, 409])
        self.assertEqual(MobileLessonSchedule.objects.filter(status="scheduled").count(), 1)
