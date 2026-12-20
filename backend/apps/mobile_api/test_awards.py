from decimal import Decimal
from unittest.mock import patch
from uuid import uuid4

from django.contrib.auth import get_user_model
from django.test import override_settings
from rest_framework.authtoken.models import Token
from rest_framework.test import APITestCase

from apps.bookings.models import Conversation, Job, Proposal
from apps.notifications.models import Notification
from apps.payments.models import EscrowRecord, Wallet, WalletTransaction
from apps.users.models import TutorProfile


User = get_user_model()
BASE = "/api/v1/learning/requests/"
WALLET = "/api/v1/wallet/"


class ProposalAwardTests(APITestCase):
    def setUp(self):
        self.student = User.objects.create_user(username="award_student", role="student")
        self.other_student = User.objects.create_user(username="award_other", role="student")
        self.scholar = User.objects.create_user(username="award_scholar", role="tutor")
        self.competitor = User.objects.create_user(username="award_competitor", role="tutor")
        for user in (self.scholar, self.competitor):
            TutorProfile.objects.create(
                user=user, certification="test-fixtures/placeholder.pdf",
                is_verified=True, verification_status="approved",
            )
        self.tokens = {
            user.pk: Token.objects.create(user=user).key
            for user in (self.student, self.other_student, self.scholar, self.competitor)
        }
        self.job = self.make_job(self.student)
        self.proposal = self.make_proposal(self.job, self.scholar, "15.25")
        self.other_proposal = self.make_proposal(self.job, self.competitor, "12.50")
        self.wallet = Wallet.objects.create(user=self.student, balance=Decimal("50.00"))
        self.authorize(self.student)

    def make_job(self, student):
        return Job.objects.create(
            student=student, title="Learn Tajweed", description="Practice recitation",
            course="Tajweed", budget="$10.00 - $20.00", schedule="Evenings",
            duration="One lesson", preferred_gender="Any",
        )

    def make_proposal(self, job, scholar, rate):
        return Proposal.objects.create(
            job=job, teacher=scholar, hourly_rate=rate, proposal_text="Beginner lessons",
            rating=0, reviews=0,
        )

    def authorize(self, user):
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {self.tokens[user.pk]}")

    def award(self, proposal=None, job=None, **payload):
        return self.client.post(
            f"{BASE}{(job or self.job).pk}/proposals/{(proposal or self.proposal).pk}/award/",
            payload, format="json",
        )

    def assert_unchanged(self, balance="50.00", job_status="Open", proposal_status="Pending"):
        self.wallet.refresh_from_db()
        self.job.refresh_from_db()
        self.proposal.refresh_from_db()
        self.other_proposal.refresh_from_db()
        self.assertEqual(self.wallet.balance, Decimal(balance))
        self.assertEqual(self.job.status, job_status)
        self.assertIsNone(self.job.awarded_teacher_id)
        self.assertEqual(self.proposal.status, proposal_status)
        self.assertEqual(self.other_proposal.status, "Pending")
        self.assertFalse(EscrowRecord.objects.exists())
        self.assertFalse(WalletTransaction.objects.exists())
        self.assertFalse(Conversation.objects.exists())
        self.assertFalse(Notification.objects.filter(type="award").exists())

    def test_requires_authentication(self):
        self.client.credentials()
        self.assertEqual(self.award().status_code, 401)
        self.assert_unchanged()

    def test_scholar_cannot_award(self):
        self.authorize(self.scholar)
        self.assertEqual(self.award().status_code, 403)
        self.assert_unchanged()

    def test_other_student_cannot_award(self):
        self.authorize(self.other_student)
        self.assertEqual(self.award().status_code, 404)
        self.assert_unchanged()

    def test_proposal_must_belong_to_the_requested_job(self):
        other_job = self.make_job(self.student)
        self.assertEqual(self.award(job=other_job).status_code, 404)
        self.assert_unchanged()

    def test_award_atomically_reserves_server_rate_and_updates_every_record(self):
        response = self.award(amount="0.01", hourly_rate="0.01", teacher=self.competitor.pk)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertFalse(response.data["replayed"])
        self.assertEqual(response.data["proposal"]["status"], "Awarded")
        self.assertEqual(response.data["proposal"]["job_status"], "Awarded")
        self.assertEqual(response.data["escrow"]["locked_amount"], "15.25")
        self.assertEqual(response.data["escrow"]["state"], "held")
        self.assertEqual(response.data["wallet"]["available_balance"], "34.75")
        self.assertEqual(response.data["wallet"]["held_balance"], "15.25")
        self.job.refresh_from_db()
        self.proposal.refresh_from_db()
        self.other_proposal.refresh_from_db()
        self.wallet.refresh_from_db()
        self.assertEqual(self.job.awarded_teacher, self.scholar)
        self.assertEqual(self.job.status, "Awarded")
        self.assertEqual(self.proposal.status, "Awarded")
        self.assertEqual(self.other_proposal.status, "Rejected")
        self.assertEqual(self.wallet.balance, Decimal("34.75"))
        entry = WalletTransaction.objects.get(wallet=self.wallet)
        self.assertEqual(entry.transaction_type, "debit")
        self.assertEqual(entry.amount, Decimal("15.25"))
        escrow = EscrowRecord.objects.get(job=self.job)
        self.assertEqual(escrow.student, self.student)
        self.assertEqual(escrow.tutor, self.scholar)
        self.assertEqual(escrow.locked_amount, Decimal("15.25"))
        self.assertEqual(escrow.current_state, "held")
        conversation = Conversation.objects.get(job=self.job)
        self.assertEqual(conversation.student, self.student)
        self.assertEqual(conversation.teacher, self.scholar)
        self.assertEqual(response.data["conversation_id"], conversation.pk)
        notification = Notification.objects.get(type="award")
        self.assertEqual(notification.user, self.scholar)
        self.assertIn("15.25", notification.body)
        self.assertFalse(notification.is_read)
        self.authorize(self.scholar)
        summary = self.client.get(WALLET).data
        self.assertEqual(summary["available_balance"], "0.00")
        self.assertEqual(summary["held_balance"], "15.25")
        self.assertEqual(self.client.get(WALLET + "transactions/").data["results"], [])
        self.authorize(self.competitor)
        self.assertEqual(self.client.get(WALLET).data["held_balance"], "0.00")

    def test_exact_balance_is_enough(self):
        self.wallet.balance = Decimal("15.25")
        self.wallet.save(update_fields=["balance"])
        response = self.award()
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data["wallet"]["available_balance"], "0.00")

    def test_insufficient_funds_leave_everything_unchanged(self):
        self.wallet.balance = Decimal("15.24")
        self.wallet.save(update_fields=["balance"])
        response = self.award()
        self.assertEqual(response.status_code, 409, response.data)
        self.assertEqual(response.data["code"], "insufficient_funds")
        self.assert_unchanged(balance="15.24")

    def test_missing_wallet_can_be_funded_before_retrying(self):
        self.wallet.delete()
        response = self.award()
        self.assertEqual(response.status_code, 409, response.data)
        self.assertEqual(response.data["code"], "insufficient_funds")
        self.assertFalse(Wallet.objects.filter(user=self.student).exists())
        self.assertFalse(EscrowRecord.objects.exists())
        deposit = self.client.post(WALLET + "test-deposits/", {
            "amount": "20.00", "request_id": str(uuid4()),
        }, format="json")
        self.assertEqual(deposit.status_code, 201, deposit.data)
        response = self.award()
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data["wallet"]["available_balance"], "4.75")
        self.assertEqual(WalletTransaction.objects.count(), 2)

    def test_retry_and_competing_award_do_not_duplicate_escrow(self):
        first = self.award()
        self.assertEqual(first.status_code, 200, first.data)
        replay = self.award()
        self.assertEqual(replay.status_code, 200, replay.data)
        self.assertTrue(replay.data["replayed"])
        self.assertEqual(replay.data["escrow"], first.data["escrow"])
        self.assertEqual(replay.data["conversation_id"], first.data["conversation_id"])
        self.assertEqual(self.award(self.other_proposal).status_code, 409)
        self.wallet.refresh_from_db()
        self.assertEqual(self.wallet.balance, Decimal("34.75"))
        self.assertEqual(WalletTransaction.objects.count(), 1)
        self.assertEqual(EscrowRecord.objects.count(), 1)
        self.assertEqual(Conversation.objects.count(), 1)
        self.assertEqual(Notification.objects.filter(type="award").count(), 1)

    def test_closed_requests_and_nonpending_proposals_cannot_be_awarded(self):
        self.job.status = "Closed"
        self.job.save(update_fields=["status"])
        self.assertEqual(self.award().status_code, 409)
        self.assert_unchanged(job_status="Closed")
        self.job.status = "Open"
        self.job.save(update_fields=["status"])
        self.proposal.status = "Rejected"
        self.proposal.save(update_fields=["status"])
        self.assertEqual(self.award().status_code, 409)
        self.assert_unchanged(proposal_status="Rejected")

    def test_invalid_stored_rates_are_rejected_without_rounding(self):
        for rate in ("0", "-1.00", "NaN", "Infinity", "7.999", "$15", "10000000.00", "1e2"):
            with self.subTest(rate=rate):
                self.proposal.hourly_rate = rate
                self.proposal.save(update_fields=["hourly_rate"])
                response = self.award()
                self.assertEqual(response.status_code, 409, response.data)
                self.assertEqual(response.data["code"], "invalid_rate")
                self.assert_unchanged()

    def test_unverified_or_unavailable_scholar_cannot_be_awarded(self):
        profile = TutorProfile.objects.get(user=self.scholar)
        profile.verification_status = "rejected"
        profile.save(update_fields=["verification_status"])
        self.assertEqual(self.award().data["code"], "scholar_unavailable")
        profile.verification_status = "approved"
        profile.is_verified = False
        profile.save(update_fields=["verification_status", "is_verified"])
        self.assertEqual(self.award().data["code"], "scholar_unavailable")
        profile.is_verified = True
        profile.save(update_fields=["is_verified"])
        for field, value in (("is_banned", True), ("is_active", False), ("is_staff", True)):
            with self.subTest(field=field):
                original = getattr(self.scholar, field)
                setattr(self.scholar, field, value)
                self.scholar.save(update_fields=[field])
                response = self.award()
                self.assertEqual(response.status_code, 409, response.data)
                self.assertEqual(response.data["code"], "scholar_unavailable")
                setattr(self.scholar, field, original)
                self.scholar.save(update_fields=[field])
        self.assert_unchanged()

    def test_existing_escrow_blocks_another_reservation(self):
        EscrowRecord.objects.create(
            job=self.job, student=self.student, tutor=self.scholar,
            locked_amount=Decimal("15.25"), current_state="held",
        )
        self.assertEqual(self.award().status_code, 409)
        self.assertEqual(EscrowRecord.objects.count(), 1)
        self.wallet.refresh_from_db()
        self.assertEqual(self.wallet.balance, Decimal("50.00"))
        self.assertFalse(WalletTransaction.objects.exists())
        self.assertFalse(Notification.objects.filter(type="award").exists())

    @override_settings(MOBILE_DEV_ALLOW_TEST_DEPOSITS=False)
    def test_award_is_disabled_outside_simulated_funding_mode(self):
        self.assertEqual(self.award().status_code, 403)
        self.assert_unchanged()

    def test_all_writes_rollback_if_award_notification_fails(self):
        with patch("apps.mobile_api.award_service.Notification.objects.create",
                   side_effect=RuntimeError("simulated notification failure")):
            with self.assertRaises(RuntimeError):
                self.award()
        self.assert_unchanged()

    def test_two_requests_cannot_spend_more_than_available_balance(self):
        second_job = self.make_job(self.student)
        second = self.make_proposal(second_job, self.competitor, "40.00")
        self.assertEqual(self.award().status_code, 200)
        response = self.award(second, second_job)
        self.assertEqual(response.status_code, 409, response.data)
        self.assertEqual(response.data["code"], "insufficient_funds")
        self.wallet.refresh_from_db()
        second_job.refresh_from_db()
        second.refresh_from_db()
        self.assertEqual(self.wallet.balance, Decimal("34.75"))
        self.assertEqual(second_job.status, "Open")
        self.assertEqual(second.status, "Pending")
        self.assertEqual(EscrowRecord.objects.count(), 1)
        self.assertEqual(WalletTransaction.objects.count(), 1)
