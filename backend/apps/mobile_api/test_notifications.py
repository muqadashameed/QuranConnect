from unittest.mock import patch

from django.contrib.auth import get_user_model
from rest_framework.authtoken.models import Token
from rest_framework.test import APITestCase

from apps.bookings.models import Job, Proposal
from apps.notifications.models import Notification
from apps.users.models import TutorProfile

User = get_user_model()
BASE = "/api/v1/notifications/"


class NotificationTests(APITestCase):
    def setUp(self):
        self.student = User.objects.create_user(
            username="notification_student", role="student"
        )
        self.other = User.objects.create_user(
            username="other_notification_student", role="student"
        )
        self.scholar = User.objects.create_user(
            username="notification_scholar", role="tutor",
            first_name="Test", last_name="Scholar",
        )
        self.profile = TutorProfile.objects.create(
            user=self.scholar, certification="test-fixtures/placeholder.pdf",
            is_verified=True, verification_status="approved",
        )
        self.tokens = {
            user.pk: Token.objects.create(user=user).key
            for user in (self.student, self.other, self.scholar)
        }
        self.job = Job.objects.create(
            student=self.student, title="Learn Tajweed", description="Practice",
            budget="$10 - $20", course="Tajweed", preferred_gender="Any",
            schedule="17:00 - 18:00 (PKT)", duration="To be discussed",
        )
        self.proposal_url = f"/api/v1/learning/requests/{self.job.pk}/proposals/"

    def authorize(self, user):
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {self.tokens[user.pk]}")

    def submit(self, **overrides):
        return self.client.post(
            self.proposal_url, {
                "hourly_rate": "15.00", "proposal_text": "I can help.",
                **overrides,
            }, format="json",
        )

    def notification(self, user, is_read=False):
        return Notification.objects.create(
            user=user, type="message", title="Test update",
            body="A test notification.", is_read=is_read,
        )

    def test_authentication_required(self):
        alert = self.notification(self.student)
        self.assertEqual(self.client.get(BASE).status_code, 401)
        self.assertEqual(self.client.post(f"{BASE}{alert.pk}/read/").status_code, 401)

    def test_submission_creates_unread_student_alert_with_request_link(self):
        self.authorize(self.scholar)
        response = self.submit()
        self.assertEqual(response.status_code, 201, response.data)
        alert = Notification.objects.get()
        self.assertEqual(alert.user, self.student)
        self.assertEqual(alert.proposal_id, response.data["id"])
        self.assertEqual(alert.type, "proposal")
        self.assertFalse(alert.is_read)
        self.assertIn("Test Scholar", alert.body)
        self.assertIn(self.job.title, alert.body)
        self.authorize(self.student)
        inbox = self.client.get(BASE)
        self.assertEqual(inbox.status_code, 200, inbox.data)
        self.assertEqual(inbox.data["unread_count"], 1)
        item = inbox.data["results"][0]
        self.assertEqual(item["request_id"], self.job.pk)
        self.assertEqual(item["id"], alert.pk)
        self.assertNotIn("user", item)

    def test_duplicate_submission_does_not_create_second_alert(self):
        self.authorize(self.scholar)
        self.assertEqual(self.submit().status_code, 201)
        self.assertEqual(self.submit().status_code, 409)
        self.assertEqual(Notification.objects.count(), 1)
        self.assertEqual(Proposal.objects.count(), 1)

    def test_invalid_or_unverified_submission_does_not_create_alert(self):
        self.authorize(self.scholar)
        self.assertEqual(self.submit(hourly_rate="0").status_code, 400)
        self.profile.is_verified = False
        self.profile.save(update_fields=["is_verified"])
        self.assertEqual(self.submit().status_code, 403)
        self.assertFalse(Notification.objects.exists())
        self.assertFalse(Proposal.objects.exists())

    def test_recipient_isolation_and_idempotent_read(self):
        own = self.notification(self.student)
        hidden = self.notification(self.other)
        self.authorize(self.student)
        response = self.client.get(BASE)
        self.assertEqual([item["id"] for item in response.data["results"]], [own.pk])
        self.assertEqual(self.client.post(f"{BASE}{hidden.pk}/read/").status_code, 404)
        self.assertEqual(self.client.post(f"{BASE}{own.pk}/read/").status_code, 204)
        self.assertEqual(self.client.post(f"{BASE}{own.pk}/read/").status_code, 204)
        self.assertEqual(self.client.get(BASE).data["unread_count"], 0)
        own.refresh_from_db()
        hidden.refresh_from_db()
        self.assertTrue(own.is_read)
        self.assertFalse(hidden.is_read)
        self.authorize(self.scholar)
        self.assertEqual(self.client.get(BASE).data["count"], 0)
        self.assertEqual(self.client.post(f"{BASE}{own.pk}/read/").status_code, 404)

    def test_unread_count_is_global_across_pages(self):
        for index in range(22):
            self.notification(self.student, is_read=index < 3)
        self.notification(self.other)
        self.authorize(self.student)
        response = self.client.get(BASE)
        self.assertEqual(response.data["count"], 22)
        self.assertEqual(response.data["unread_count"], 19)
        self.assertEqual(len(response.data["results"]), 20)
        self.assertIsNotNone(response.data["next"])
        second = self.client.get(BASE, {"page": 2})
        self.assertEqual(len(second.data["results"]), 2)
        self.assertEqual(second.data["unread_count"], 19)

    def test_legacy_and_deleted_proposal_alerts_have_no_link(self):
        legacy = self.notification(self.student)
        self.authorize(self.scholar)
        self.assertEqual(self.submit().status_code, 201)
        Proposal.objects.get().delete()
        self.authorize(self.student)
        response = self.client.get(BASE)
        results = {item["id"]: item for item in response.data["results"]}
        self.assertEqual(len(results), 2)
        self.assertIsNone(results[legacy.pk]["request_id"])
        self.assertTrue(all(item["request_id"] is None for item in results.values()))

    def test_link_is_hidden_if_request_ownership_changes(self):
        self.authorize(self.scholar)
        self.assertEqual(self.submit().status_code, 201)
        self.job.student = self.other
        self.job.save(update_fields=["student"])
        self.authorize(self.student)
        response = self.client.get(BASE)
        self.assertIsNone(response.data["results"][0]["request_id"])

    def test_proposal_rolls_back_when_alert_cannot_be_created(self):
        self.authorize(self.scholar)
        with patch(
            "apps.mobile_api.proposal_views.Notification.objects.create",
            side_effect=RuntimeError("Simulated notification write failure"),
        ):
            with self.assertRaises(RuntimeError):
                self.submit()
        self.assertFalse(Proposal.objects.exists())
        self.assertFalse(Notification.objects.exists())
