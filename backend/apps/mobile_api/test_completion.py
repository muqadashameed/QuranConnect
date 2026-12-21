from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from importlib import import_module
from types import SimpleNamespace
from threading import Barrier
from unittest.mock import patch
from uuid import uuid4

from django.apps import apps
from django.contrib.auth import get_user_model
from django.db import close_old_connections, connection, connections
from django.test import override_settings
from rest_framework.authtoken.models import Token
from rest_framework.test import APIClient, APITestCase, APITransactionTestCase

from apps.bookings.models import Conversation, Job, Proposal
from apps.notifications.models import Notification
from apps.payments.models import EscrowRecord, Wallet, WalletTransaction
from apps.users.models import TutorProfile

from .models import MobileLessonCompletion
from .wallet_service import MAX_BALANCE


User = get_user_model()
LEARNING = "/api/v1/learning/requests/"
WALLET = "/api/v1/wallet/"
NOTIFICATIONS = "/api/v1/notifications/"


class CompletionFixture:
    def setUp(self):
        super().setUp()
        self.student = User.objects.create_user(username="completion_student", role="student")
        self.other_student = User.objects.create_user(username="completion_other", role="student")
        self.scholar = User.objects.create_user(username="completion_scholar", role="tutor")
        self.other_scholar = User.objects.create_user(username="completion_competitor", role="tutor")
        TutorProfile.objects.create(
            user=self.scholar, certification="test-fixtures/placeholder.pdf",
            is_verified=True, verification_status="approved",
        )
        self.tokens = {
            user.pk: Token.objects.create(user=user).key
            for user in (self.student, self.other_student, self.scholar, self.other_scholar)
        }
        self.job = Job.objects.create(
            student=self.student, title="Learn Tajweed", description="Practice recitation",
            course="Tajweed", budget="$10.00 - $20.00", schedule="Evenings",
            duration="One lesson", preferred_gender="Any",
        )
        self.proposal = Proposal.objects.create(
            job=self.job, teacher=self.scholar, hourly_rate="15.25",
            proposal_text="Beginner lessons", rating=0, reviews=0,
        )
        self.student_wallet = Wallet.objects.create(user=self.student, balance=Decimal("50.00"))
        self.authorize(self.student)
        award = self.client.post(
            f"{LEARNING}{self.job.pk}/proposals/{self.proposal.pk}/award/", {}, format="json",
        )
        self.assertEqual(award.status_code, 200, award.data)
        self.escrow = EscrowRecord.objects.get(job=self.job)
        self.url = f"{LEARNING}{self.job.pk}/completion/"

    def authorize(self, user):
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {self.tokens[user.pk]}")

    def complete(self, **payload):
        return self.client.post(self.url, payload, format="json")

    def assert_no_release(self, escrow_state="held", job_status="Awarded"):
        self.student_wallet.refresh_from_db()
        self.escrow.refresh_from_db()
        self.job.refresh_from_db()
        self.assertEqual(self.student_wallet.balance, Decimal("34.75"))
        self.assertEqual(self.escrow.current_state, escrow_state)
        self.assertEqual(self.job.status, job_status)
        self.assertFalse(MobileLessonCompletion.objects.exists())
        self.assertFalse(Notification.objects.filter(type="completion").exists())
        self.assertFalse(WalletTransaction.objects.filter(
            wallet__user=self.scholar, transaction_type="credit",
        ).exists())

    def assert_completed_once(self, expected_scholar_balance="15.25"):
        self.student_wallet.refresh_from_db()
        self.escrow.refresh_from_db()
        self.job.refresh_from_db()
        self.proposal.refresh_from_db()
        self.assertEqual(self.student_wallet.balance, Decimal("34.75"))
        self.assertEqual(WalletTransaction.objects.filter(wallet=self.student_wallet).count(), 1)
        self.assertEqual(self.escrow.current_state, "released")
        self.assertEqual(self.job.status, "Closed")
        self.assertEqual(self.proposal.status, "Awarded")
        self.assertEqual(Wallet.objects.get(user=self.scholar).balance, Decimal(expected_scholar_balance))
        receipt = MobileLessonCompletion.objects.get(job=self.job)
        self.assertEqual(receipt.escrow_id, self.escrow.pk)
        self.assertEqual(receipt.credit.amount, Decimal("15.25"))
        self.assertEqual(receipt.credit.transaction_type, "credit")
        self.assertEqual(receipt.credit.wallet.user_id, self.scholar.pk)
        self.assertEqual(
            WalletTransaction.objects.filter(wallet__user=self.scholar, transaction_type="credit").count(),
            1,
        )
        self.assertEqual(Notification.objects.filter(type="completion").count(), 3)
        self.assertEqual(receipt.student_notification.user_id, self.student.pk)
        self.assertEqual(receipt.scholar_notification.user_id, self.scholar.pk)
        self.assertEqual(receipt.scholar_notification.title, "Payment received")
        self.assertEqual(receipt.scholar_project_notification.user_id, self.scholar.pk)
        self.assertEqual(receipt.scholar_project_notification.title, "Project completed")
        self.assertIn(self.job.title, receipt.scholar_notification.body)
        self.assertIn(self.job.title, receipt.scholar_project_notification.body)
        self.assertIn("15.25", receipt.scholar_notification.body)
        return receipt


class LessonCompletionTests(CompletionFixture, APITestCase):
    def test_authentication_required(self):
        self.client.credentials()
        self.assertEqual(self.client.get(self.url).status_code, 401)
        self.assertEqual(self.complete().status_code, 401)
        self.assert_no_release()

    def test_other_student_cannot_view_or_complete(self):
        self.authorize(self.other_student)
        self.assertEqual(self.client.get(self.url).status_code, 404)
        self.assertEqual(self.complete().status_code, 404)
        self.assert_no_release()

    def test_unselected_scholar_cannot_view_or_complete(self):
        self.authorize(self.other_scholar)
        self.assertEqual(self.client.get(self.url).status_code, 404)
        self.assertEqual(self.complete().status_code, 403)
        self.assert_no_release()

    def test_selected_scholar_reads_status_but_cannot_confirm(self):
        self.authorize(self.scholar)
        response = self.client.get(self.url)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertFalse(response.data["can_complete"])
        self.assertEqual(response.data["blocker_code"], "student_confirmation_required")
        self.assertEqual(response.data["wallet"]["available_balance"], "0.00")
        self.assertEqual(response.data["wallet"]["held_balance"], "15.25")
        self.assertEqual(self.complete().status_code, 403)
        self.assertFalse(Wallet.objects.filter(user=self.scholar).exists())
        self.assert_no_release()

    def test_student_previews_held_amount_without_writing(self):
        response = self.client.get(self.url)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertTrue(response.data["can_complete"])
        self.assertEqual(response.data["request_status"], "Awarded")
        self.assertEqual(response.data["escrow"]["locked_amount"], "15.25")
        self.assertEqual(response.data["escrow"]["state"], "held")
        self.assertIsNone(response.data["completed_at"])
        self.assert_no_release()

    def test_completion_releases_only_reserved_amount_and_closes_request(self):
        Wallet.objects.create(user=self.scholar, balance=Decimal("2.75"))
        response = self.complete(amount="999.00", tutor=self.other_scholar.pk, status="Open")
        self.assertEqual(response.status_code, 200, response.data)
        self.assertFalse(response.data["replayed"])
        self.assertFalse(response.data["can_complete"])
        self.assertEqual(response.data["request_status"], "Closed")
        self.assertEqual(response.data["escrow"]["state"], "released")
        self.assertEqual(response.data["escrow"]["locked_amount"], "15.25")
        self.assertEqual(response.data["wallet"]["available_balance"], "34.75")
        self.assertEqual(response.data["wallet"]["held_balance"], "0.00")
        self.assertIsNotNone(response.data["completed_at"])
        self.assert_completed_once("18.00")
        self.assertFalse(Wallet.objects.filter(user=self.other_scholar).exists())
        self.authorize(self.scholar)
        wallet = self.client.get(WALLET).data
        self.assertEqual(wallet["available_balance"], "18.00")
        self.assertEqual(wallet["held_balance"], "0.00")
        history = self.client.get(WALLET + "transactions/").data["results"]
        self.assertEqual(len(history), 1)
        self.assertEqual(history[0]["amount"], "15.25")

    def test_repeat_confirmation_returns_receipt_without_another_credit(self):
        first = self.complete()
        self.assertEqual(first.status_code, 200, first.data)
        second = self.complete()
        self.assertEqual(second.status_code, 200, second.data)
        self.assertTrue(second.data["replayed"])
        self.assertEqual(second.data["completed_at"], first.data["completed_at"])
        self.assertEqual(second.data["escrow"], first.data["escrow"])
        self.assert_completed_once()

    def test_frozen_refunded_or_previously_released_escrow_cannot_be_paid(self):
        for state in ("frozen", "refunded", "released"):
            with self.subTest(state=state):
                self.escrow.current_state = state
                self.escrow.save(update_fields=["current_state"])
                status_response = self.client.get(self.url)
                self.assertEqual(status_response.status_code, 200, status_response.data)
                self.assertFalse(status_response.data["can_complete"])
                response = self.complete()
                self.assertEqual(response.status_code, 409, response.data)
                self.assertEqual(response.data["code"], f"escrow_{state}")
                self.assert_no_release(escrow_state=state)

    def test_closed_request_without_completion_receipt_cannot_release(self):
        self.job.status = "Closed"
        self.job.save(update_fields=["status"])
        response = self.complete()
        self.assertEqual(response.status_code, 409, response.data)
        self.assert_no_release(job_status="Closed")

    def test_open_request_cannot_complete(self):
        self.job.status = "Open"
        self.job.save(update_fields=["status"])
        response = self.complete()
        self.assertEqual(response.status_code, 409, response.data)
        self.assertEqual(response.data["code"], "not_awarded")
        self.assert_no_release(job_status="Open")

    def test_missing_escrow_cannot_complete(self):
        self.escrow.delete()
        response = self.complete()
        self.assertEqual(response.status_code, 409, response.data)
        self.assertEqual(response.data["code"], "escrow_inconsistent")
        self.assertFalse(MobileLessonCompletion.objects.exists())
        self.assertFalse(Wallet.objects.filter(user=self.scholar).exists())

    def test_duplicate_escrow_cannot_complete(self):
        EscrowRecord.objects.create(
            job=self.job, student=self.student, tutor=self.scholar,
            locked_amount=Decimal("15.25"), current_state="held",
        )
        response = self.complete()
        self.assertEqual(response.status_code, 409, response.data)
        self.assertEqual(response.data["code"], "escrow_inconsistent")
        self.assert_no_release()

    def test_inconsistent_parties_or_award_cannot_complete(self):
        self.escrow.tutor = self.other_scholar
        self.escrow.save(update_fields=["tutor"])
        self.assertEqual(self.complete().data["code"], "escrow_inconsistent")
        self.escrow.tutor = self.scholar
        self.escrow.save(update_fields=["tutor"])
        self.proposal.status = "Rejected"
        self.proposal.save(update_fields=["status"])
        self.assertEqual(self.complete().data["code"], "award_inconsistent")
        self.assert_no_release()

    def test_missing_or_mismatched_original_debit_cannot_create_funds(self):
        entry = WalletTransaction.objects.get(wallet=self.student_wallet)
        entry.amount = Decimal("0.01")
        entry.save(update_fields=["amount"])
        self.assertEqual(self.complete().data["code"], "reservation_inconsistent")
        entry.delete()
        self.assertEqual(self.complete().data["code"], "reservation_inconsistent")
        self.assert_no_release()

    def test_scholar_unavailable_blocks_release(self):
        self.scholar.is_banned = True
        self.scholar.save(update_fields=["is_banned"])
        response = self.complete()
        self.assertEqual(response.status_code, 409, response.data)
        self.assertEqual(response.data["code"], "scholar_unavailable")
        self.assert_no_release()

    def test_wallet_overflow_prevents_release(self):
        Wallet.objects.create(user=self.scholar, balance=MAX_BALANCE)
        response = self.complete()
        self.assertEqual(response.status_code, 409, response.data)
        self.assertEqual(response.data["code"], "wallet_limit")
        self.assertEqual(Wallet.objects.get(user=self.scholar).balance, MAX_BALANCE)
        self.assert_no_release()

    def test_disabled_simulation_cannot_release(self):
        with override_settings(MOBILE_DEV_ALLOW_TEST_DEPOSITS=False):
            preview = self.client.get(self.url)
            self.assertFalse(preview.data["can_complete"])
            self.assertEqual(self.complete().status_code, 403)
        self.assert_no_release()

    def test_failure_creating_payment_alert_rolls_back_every_write(self):
        original_create = Notification.objects.create

        def fail_scholar_alert(**kwargs):
            if kwargs["title"] == "Payment received":
                raise RuntimeError("simulated notification failure")
            return original_create(**kwargs)

        with patch("apps.mobile_api.completion_service.Notification.objects.create",
                   side_effect=fail_scholar_alert):
            with self.assertRaises(RuntimeError):
                self.complete()
        self.assertFalse(Wallet.objects.filter(user=self.scholar).exists())
        self.assert_no_release()

    def test_completion_alerts_link_only_to_recipient_request(self):
        self.assertEqual(self.complete().status_code, 200)
        for recipient in (self.student, self.scholar):
            self.authorize(recipient)
            response = self.client.get(NOTIFICATIONS)
            alerts = [alert for alert in response.data["results"] if alert["type"] == "completion"]
            expected_titles = (
                ["Lesson completed"] if recipient == self.student
                else ["Project completed", "Payment received"]
            )
            self.assertCountEqual([alert["title"] for alert in alerts], expected_titles)
            for alert in alerts:
                self.assertEqual(alert["request_id"], self.job.pk)
                self.assertFalse(alert["is_read"])
        self.authorize(self.other_student)
        self.assertEqual(self.client.get(NOTIFICATIONS).data["results"], [])

    def test_wallet_history_titles_preserve_original_audit_references(self):
        debit = WalletTransaction.objects.get(wallet=self.student_wallet)
        self.assertEqual(debit.note, f"Escrow reserved for request #{self.job.pk}")
        student_history = self.client.get(WALLET + "transactions/").data["results"]
        self.assertEqual(student_history[0]["note"], "Escrow reserved for Learn Tajweed")
        self.assertEqual(self.complete().status_code, 200)
        receipt = self.assert_completed_once()
        self.assertEqual(receipt.credit.note, f"Escrow released for request #{self.job.pk}")
        self.authorize(self.scholar)
        scholar_history = self.client.get(WALLET + "transactions/").data["results"]
        self.assertEqual(scholar_history[0]["note"], "Escrow released for Learn Tajweed")
        self.assertEqual(scholar_history[0]["amount"], "15.25")
        self.authorize(self.other_scholar)
        self.assertEqual(self.client.get(WALLET + "transactions/").data["results"], [])
        debit.refresh_from_db()
        self.assertEqual(debit.note, f"Escrow reserved for request #{self.job.pk}")

    def test_scholar_alerts_have_independent_read_status(self):
        self.assertEqual(self.complete().status_code, 200)
        receipt = self.assert_completed_once()
        self.authorize(self.scholar)
        project_id = receipt.scholar_project_notification_id
        payment_id = receipt.scholar_notification_id
        self.assertEqual(self.client.post(f"{NOTIFICATIONS}{project_id}/read/").status_code, 204)
        receipt.scholar_project_notification.refresh_from_db()
        receipt.scholar_notification.refresh_from_db()
        self.assertTrue(receipt.scholar_project_notification.is_read)
        self.assertFalse(receipt.scholar_notification.is_read)
        self.authorize(self.other_scholar)
        self.assertEqual(self.client.post(f"{NOTIFICATIONS}{payment_id}/read/").status_code, 404)

    def test_legacy_completion_alert_upgrade_is_idempotent_without_wallet_changes(self):
        self.assertEqual(self.complete().status_code, 200)
        receipt = self.assert_completed_once()
        # Recreate the pre-migration state, using a genuine completion receipt.
        receipt.scholar_project_notification.delete()
        receipt.scholar_notification.title = "Lesson payment released"
        receipt.scholar_notification.is_read = True
        receipt.scholar_notification.save(update_fields=["title", "is_read"])
        original_payment_id = receipt.scholar_notification_id
        original_payment_time = receipt.scholar_notification.created_at
        migration = import_module("apps.mobile_api.migrations.0005_split_legacy_completion_alerts")
        editor = SimpleNamespace(connection=connection)
        migration.split_legacy_alerts(apps, editor)
        migration.split_legacy_alerts(apps, editor)
        receipt = self.assert_completed_once()
        self.assertEqual(receipt.scholar_notification_id, original_payment_id)
        self.assertEqual(receipt.scholar_notification.created_at, original_payment_time)
        self.assertTrue(receipt.scholar_notification.is_read)
        self.assertFalse(receipt.scholar_project_notification.is_read)
        self.assertEqual(receipt.scholar_project_notification.created_at, receipt.completed_at)

    def test_legacy_upgrade_skips_a_deleted_payment_alert(self):
        self.assertEqual(self.complete().status_code, 200)
        receipt = self.assert_completed_once()
        receipt.scholar_project_notification.delete()
        receipt.scholar_notification.delete()
        migration = import_module("apps.mobile_api.migrations.0005_split_legacy_completion_alerts")
        migration.split_legacy_alerts(apps, SimpleNamespace(connection=connection))
        receipt.refresh_from_db()
        self.assertIsNone(receipt.scholar_project_notification_id)
        self.assertIsNone(receipt.scholar_notification_id)
        self.assertEqual(Notification.objects.filter(type="completion").count(), 1)
        self.assertEqual(Wallet.objects.get(user=self.scholar).balance, Decimal("15.25"))

    def test_closing_request_preserves_chat_history_and_disables_new_messages(self):
        conversation = Conversation.objects.get(job=self.job)
        path = f"/api/v1/messaging/conversations/{conversation.pk}/messages/"
        request_id = str(uuid4())
        body = {"body": "Lesson finished", "request_id": request_id}
        self.assertEqual(self.client.post(path, body, format="json").status_code, 201)
        self.assertEqual(self.complete().status_code, 200)
        for participant in (self.student, self.scholar):
            self.authorize(participant)
            history = self.client.get(path)
            self.assertEqual(history.status_code, 200, history.data)
            self.assertFalse(history.data["can_send"])
            self.assertEqual(history.data["results"][0]["body"], "Lesson finished")
            blocked = self.client.post(path, {
                "body": "New message", "request_id": str(uuid4()),
            }, format="json")
            self.assertEqual(blocked.status_code, 403)
        self.authorize(self.student)
        replay = self.client.post(path, body, format="json")
        self.assertEqual(replay.status_code, 200, replay.data)
        self.assertTrue(replay.data["replayed"])


class ConcurrentCompletionTests(CompletionFixture, APITransactionTestCase):
    def test_concurrent_confirmations_credit_once(self):
        barrier = Barrier(2)
        token = self.tokens[self.student.pk]
        url = self.url

        def confirm():
            close_old_connections()
            try:
                client = APIClient()
                client.credentials(HTTP_AUTHORIZATION=f"Token {token}")
                barrier.wait(timeout=10)
                response = client.post(url, {}, format="json")
                return response.status_code, response.data.get("replayed")
            finally:
                connections.close_all()

        with ThreadPoolExecutor(max_workers=2) as executor:
            futures = [executor.submit(confirm) for _ in range(2)]
            results = [future.result(timeout=30) for future in futures]
        self.assertCountEqual(results, [(200, False), (200, True)])
        self.assert_completed_once()
