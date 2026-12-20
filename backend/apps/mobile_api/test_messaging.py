from decimal import Decimal
from unittest.mock import patch
from uuid import uuid4

from django.contrib.auth import get_user_model
from rest_framework.authtoken.models import Token
from rest_framework.test import APITestCase

from apps.bookings.models import Conversation, Job, Message, Proposal
from apps.notifications.models import Notification
from apps.payments.models import Wallet
from apps.users.models import TutorProfile

from .models import MobileMessageRequest


User = get_user_model()
BASE = "/api/v1/messaging/conversations/"
NOTIFICATIONS = "/api/v1/notifications/"


class MessagingTests(APITestCase):
    def setUp(self):
        self.student = User.objects.create_user(
            username="chat_student", role="student", first_name="Test", last_name="Student",
        )
        self.scholar = User.objects.create_user(
            username="chat_scholar", role="tutor", first_name="Test", last_name="Scholar",
        )
        self.other_student = User.objects.create_user(username="chat_other_student", role="student")
        self.other_scholar = User.objects.create_user(username="chat_other_scholar", role="tutor")
        self.tokens = {
            user.pk: Token.objects.create(user=user).key
            for user in (self.student, self.scholar, self.other_student, self.other_scholar)
        }
        self.job = self.make_job(self.student, self.scholar)
        self.conversation = Conversation.objects.create(
            job=self.job, student=self.student, teacher=self.scholar,
        )
        self.other_job = self.make_job(self.other_student, self.other_scholar)
        self.other_conversation = Conversation.objects.create(
            job=self.other_job, student=self.other_student, teacher=self.other_scholar,
        )
        self.authorize(self.student)

    def make_job(self, student, scholar, status="Awarded"):
        return Job.objects.create(
            student=student, awarded_teacher=scholar if status != "Open" else None,
            title="Learn Tajweed", description="Practice Quran recitation",
            course="Tajweed", budget="$10.00 - $20.00", schedule="Evenings",
            duration="To be discussed", preferred_gender="Any", status=status,
        )

    def authorize(self, user):
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {self.tokens[user.pk]}")

    def url(self, conversation=None, suffix="messages/"):
        return f"{BASE}{(conversation or self.conversation).pk}/{suffix}"

    def send(self, body="Assalamu alaikum!", request_id=None, conversation=None, **extra):
        return self.client.post(self.url(conversation), {
            "body": body, "request_id": str(request_id or uuid4()), **extra,
        }, format="json")

    def history(self, conversation=None, **query):
        return self.client.get(self.url(conversation), query)

    def read(self, through_id, conversation=None):
        return self.client.post(self.url(conversation, "read/"), {
            "through_id": through_id,
        }, format="json")

    def test_authentication_required_for_all_endpoints(self):
        self.client.credentials()
        self.assertEqual(self.client.get(BASE).status_code, 401)
        self.assertEqual(self.client.get(self.url(suffix="")).status_code, 401)
        self.assertEqual(self.history().status_code, 401)
        self.assertEqual(self.send().status_code, 401)
        self.assertEqual(self.read(1).status_code, 401)

    def test_both_participants_have_one_empty_conversation(self):
        for user, name in ((self.student, "Test Scholar"), (self.scholar, "Test Student")):
            self.authorize(user)
            response = self.client.get(BASE)
            self.assertEqual(response.status_code, 200, response.data)
            self.assertEqual(response.data["count"], 1)
            self.assertEqual(response.data["unread_count"], 0)
            conversation = response.data["results"][0]
            self.assertEqual(conversation["id"], self.conversation.pk)
            self.assertEqual(conversation["request_id"], self.job.pk)
            self.assertEqual(conversation["peer_name"], name)
            self.assertEqual(conversation["request_status"], "Awarded")
            self.assertIsNone(conversation["last_message"])
            self.assertTrue(conversation["can_send"])
            self.assertNotIn("email", conversation)
            detail = self.client.get(self.url(suffix=""))
            self.assertEqual(detail.status_code, 200, detail.data)
            self.assertEqual(detail.data["id"], self.conversation.pk)
            self.assertEqual(self.history().data["results"], [])

    def test_other_student_and_scholar_cannot_read_send_or_mark(self):
        for user in (self.other_student, self.other_scholar):
            self.authorize(user)
            self.assertEqual(self.client.get(BASE).data["count"], 1)
            self.assertEqual(self.client.get(self.url(suffix="")).status_code, 404)
            self.assertEqual(self.history().status_code, 404)
            self.assertEqual(self.send().status_code, 404)
            self.assertEqual(self.read(1).status_code, 404)
        self.assertFalse(Message.objects.exists())
        self.assertFalse(Notification.objects.exists())

    def test_open_and_inconsistent_conversations_not_exposed(self):
        open_job = self.make_job(self.student, self.scholar, status="Open")
        before_award = Conversation.objects.create(
            job=open_job, student=self.student, teacher=self.scholar,
        )
        incorrect = Conversation.objects.create(
            job=self.job, student=self.student, teacher=self.other_scholar,
        )
        self.assertEqual(self.client.get(BASE).data["count"], 1)
        self.assertEqual(self.history(before_award).status_code, 404)
        self.assertEqual(self.send(conversation=incorrect).status_code, 404)
        self.job.student = self.other_student
        self.job.save(update_fields=["student"])
        self.assertEqual(self.history().status_code, 404)

    def test_send_uses_authenticated_sender_and_creates_private_notification(self):
        response = self.send("  Assalamu alaikum!  ", sender=self.other_scholar.pk,
                             conversation_id=self.other_conversation.pk, is_read=True)
        self.assertEqual(response.status_code, 201, response.data)
        self.assertFalse(response.data["replayed"])
        item = response.data["message"]
        self.assertTrue(item["is_mine"])
        self.assertFalse(item["is_read"])
        self.assertEqual(item["body"], "Assalamu alaikum!")
        self.assertNotIn("sender", item)
        message = Message.objects.get()
        self.assertEqual(message.sender, self.student)
        self.assertEqual(message.conversation, self.conversation)
        notification = Notification.objects.get()
        self.assertEqual(notification.user, self.scholar)
        self.assertEqual(notification.type, "message")
        self.assertNotIn(message.body, notification.body)
        self.assertEqual(MobileMessageRequest.objects.get().notification, notification)
        self.assertEqual(self.client.get(NOTIFICATIONS).data["count"], 0)
        self.authorize(self.scholar)
        inbox = self.client.get(BASE).data
        self.assertEqual(inbox["unread_count"], 1)
        self.assertEqual(inbox["results"][0]["unread_count"], 1)
        latest = inbox["results"][0]["last_message"]
        self.assertEqual(latest["body_preview"], message.body)
        self.assertFalse(latest["is_mine"])
        alert = self.client.get(NOTIFICATIONS).data["results"][0]
        self.assertEqual(alert["conversation_id"], self.conversation.pk)
        self.assertIsNone(alert["request_id"])
        history = self.history()
        self.assertEqual(history.status_code, 200, history.data)
        self.assertFalse(history.data["results"][0]["is_mine"])
        self.assertFalse(history.data["results"][0]["is_read"])

    def test_two_way_messages_and_last_message_preview(self):
        self.assertEqual(self.send("Can we start tomorrow?").status_code, 201)
        self.authorize(self.scholar)
        response = self.send("Yes, tomorrow is fine.")
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(Notification.objects.filter(user=self.student).count(), 1)
        self.authorize(self.student)
        history = self.history().data["results"]
        self.assertEqual([item["body"] for item in history],
                         ["Yes, tomorrow is fine.", "Can we start tomorrow?"])
        self.assertEqual([item["is_mine"] for item in history], [False, True])
        self.assertEqual(self.client.get(BASE).data["unread_count"], 1)

    def test_same_send_id_is_idempotent_and_reuse_with_new_text_conflicts(self):
        key = uuid4()
        first = self.send("Hello", key)
        replay = self.send("Hello", key)
        self.assertEqual(first.status_code, 201, first.data)
        self.assertEqual(replay.status_code, 200, replay.data)
        self.assertTrue(replay.data["replayed"])
        self.assertEqual(replay.data["message"]["id"], first.data["message"]["id"])
        self.assertEqual(self.send("Different text", key).status_code, 409)
        self.assertEqual(Message.objects.count(), 1)
        self.assertEqual(Notification.objects.count(), 1)
        self.assertEqual(MobileMessageRequest.objects.count(), 1)

    def test_send_request_id_is_scoped_to_sender_and_conversation(self):
        key = uuid4()
        self.assertEqual(self.send("First", key).status_code, 201)
        self.authorize(self.scholar)
        self.assertEqual(self.send("Reply", key).status_code, 201)
        new_job = self.make_job(self.student, self.scholar)
        another = Conversation.objects.create(job=new_job, student=self.student, teacher=self.scholar)
        self.authorize(self.student)
        self.assertEqual(self.send("Another request", key, another).status_code, 201)
        self.assertEqual(Message.objects.count(), 3)

    def test_invalid_text_or_request_id_does_not_create_message(self):
        for body in ("", "  ", "x" * 4001, 42, None, ["text"]):
            with self.subTest(body_type=type(body).__name__):
                self.assertEqual(self.send(body).status_code, 400)
        self.assertEqual(self.send(request_id="not-a-uuid").status_code, 400)
        self.assertEqual(self.client.post(self.url(), {"body": "Hello"}, format="json").status_code, 400)
        self.assertFalse(Message.objects.exists())
        self.assertFalse(Notification.objects.exists())
        self.assertFalse(MobileMessageRequest.objects.exists())

    def test_closed_conversation_is_read_only_but_previous_send_can_be_replayed(self):
        key = uuid4()
        self.assertEqual(self.send("Hello", key).status_code, 201)
        self.job.status = "Closed"
        self.job.save(update_fields=["status"])
        self.assertFalse(self.client.get(BASE).data["results"][0]["can_send"])
        self.assertFalse(self.history().data["can_send"])
        self.assertEqual(self.send("New message").status_code, 403)
        self.assertEqual(self.send("Hello", key).status_code, 200)
        self.assertEqual(Message.objects.count(), 1)

    def test_banned_or_inactive_peer_cannot_receive_new_messages(self):
        self.scholar.is_banned = True
        self.scholar.save(update_fields=["is_banned"])
        self.assertFalse(self.client.get(BASE).data["results"][0]["can_send"])
        self.assertEqual(self.send().status_code, 403)
        self.authorize(self.scholar)
        self.assertEqual(self.history().status_code, 401)
        self.authorize(self.student)
        self.scholar.is_banned = False
        self.scholar.is_active = False
        self.scholar.save(update_fields=["is_banned", "is_active"])
        self.assertEqual(self.send().status_code, 403)
        self.assertFalse(Message.objects.exists())

    def test_read_acknowledges_only_peer_messages_through_displayed_id(self):
        self.authorize(self.scholar)
        first = self.send("First").data["message"]["id"]
        self.authorize(self.student)
        own = self.send("Reply").data["message"]["id"]
        self.authorize(self.scholar)
        later = self.send("Newer message").data["message"]["id"]
        self.authorize(self.student)
        self.assertEqual(self.history().status_code, 200)
        self.assertEqual(self.client.get(BASE).data["unread_count"], 2)
        self.assertEqual(self.read(first).status_code, 204)
        self.assertEqual(self.read(first).status_code, 204)
        self.assertTrue(Message.objects.get(pk=first).is_read)
        self.assertFalse(Message.objects.get(pk=own).is_read)
        self.assertFalse(Message.objects.get(pk=later).is_read)
        self.assertEqual(self.client.get(BASE).data["unread_count"], 1)
        self.assertEqual(self.client.get(NOTIFICATIONS).data["unread_count"], 1)
        self.assertEqual(self.read(later).status_code, 204)
        self.assertEqual(self.client.get(BASE).data["unread_count"], 0)
        self.assertEqual(self.client.get(NOTIFICATIONS).data["unread_count"], 0)
        self.authorize(self.scholar)
        self.assertEqual(self.client.get(BASE).data["unread_count"], 1)
        self.assertEqual(self.client.get(NOTIFICATIONS).data["unread_count"], 1)

    def test_read_cursor_must_be_a_message_in_the_conversation(self):
        foreign = Message.objects.create(
            conversation=self.other_conversation, sender=self.other_scholar, body="Other",
        )
        self.assertEqual(self.read(foreign.pk).status_code, 404)
        self.assertEqual(self.read(0).status_code, 400)
        self.assertFalse(Message.objects.get(pk=foreign.pk).is_read)

    def test_history_pagination_and_incremental_cursor_exclude_other_conversations(self):
        ids = [
            Message.objects.create(conversation=self.conversation, sender=self.scholar, body=str(i)).pk
            for i in range(65)
        ]
        Message.objects.create(
            conversation=self.other_conversation, sender=self.other_scholar, body="Private",
        )
        first = self.history().data
        self.assertEqual([m["id"] for m in first["results"]], list(reversed(ids[-30:])))
        self.assertTrue(first["has_more"])
        second = self.history(before_id=first["next_before_id"]).data
        self.assertEqual([m["id"] for m in second["results"]], list(reversed(ids[5:35])))
        third = self.history(before_id=second["next_before_id"]).data
        self.assertEqual([m["id"] for m in third["results"]], list(reversed(ids[:5])))
        self.assertFalse(third["has_more"])
        self.assertIsNone(third["next_before_id"])
        incremental = self.history(after_id=ids[2]).data
        self.assertEqual([m["id"] for m in incremental["results"]], ids[3:33])
        self.assertTrue(incremental["has_more"])
        self.assertEqual(incremental["next_after_id"], ids[32])
        self.assertEqual(self.history(after_id=ids[-1]).data["results"], [])
        self.assertEqual(self.history(before_id=1, after_id=1).status_code, 400)
        self.assertEqual(self.history(before_id=-1).status_code, 400)
        self.assertEqual(self.history(after_id="invalid").status_code, 400)

    def test_inbox_pagination_orders_by_latest_activity_and_counts_unread_globally(self):
        for _ in range(21):
            job = self.make_job(self.student, self.scholar)
            Conversation.objects.create(job=job, student=self.student, teacher=self.scholar)
        message = Message.objects.create(
            conversation=self.conversation, sender=self.scholar, body="x" * 250,
        )
        Message.objects.create(conversation=self.other_conversation, sender=self.other_scholar, body="Other")
        first = self.client.get(BASE).data
        self.assertEqual(first["count"], 22)
        self.assertEqual(first["unread_count"], 1)
        self.assertEqual(len(first["results"]), 20)
        self.assertEqual(first["results"][0]["id"], self.conversation.pk)
        self.assertEqual(first["results"][0]["last_message"]["id"], message.pk)
        self.assertEqual(len(first["results"][0]["last_message"]["body_preview"]), 180)
        second = self.client.get(BASE, {"page": 2}).data
        self.assertEqual(len(second["results"]), 2)
        self.assertEqual(second["unread_count"], 1)
        self.assertIsNone(second["next"])

    def test_notification_link_hidden_when_award_no_longer_matches(self):
        self.assertEqual(self.send().status_code, 201)
        self.authorize(self.scholar)
        self.assertEqual(self.client.get(NOTIFICATIONS).data["results"][0]["conversation_id"],
                         self.conversation.pk)
        self.job.awarded_teacher = self.other_scholar
        self.job.save(update_fields=["awarded_teacher"])
        self.assertIsNone(self.client.get(NOTIFICATIONS).data["results"][0]["conversation_id"])
        self.assertEqual(self.history().status_code, 404)

    def test_notification_failure_rolls_back_message_and_send_id(self):
        with patch("apps.mobile_api.messaging_service.Notification.objects.create",
                   side_effect=RuntimeError("simulated notification failure")):
            with self.assertRaises(RuntimeError):
                self.send()
        self.assertFalse(Message.objects.exists())
        self.assertFalse(Notification.objects.exists())
        self.assertFalse(MobileMessageRequest.objects.exists())

    def test_real_mobile_award_creates_conversation_ready_for_messaging(self):
        job = self.make_job(self.student, self.scholar, status="Open")
        TutorProfile.objects.create(
            user=self.scholar, certification="test-fixtures/placeholder.pdf",
            is_verified=True, verification_status="approved",
        )
        proposal = Proposal.objects.create(
            job=job, teacher=self.scholar, hourly_rate="12.50",
            proposal_text="I can teach.", rating=0,
        )
        Wallet.objects.create(user=self.student, balance=Decimal("20.00"))
        award = self.client.post(
            f"/api/v1/learning/requests/{job.pk}/proposals/{proposal.pk}/award/",
            {}, format="json",
        )
        self.assertEqual(award.status_code, 200, award.data)
        chat = Conversation.objects.get(pk=award.data["conversation_id"])
        self.assertEqual(self.send("Assalamu alaikum", conversation=chat).status_code, 201)
        self.authorize(self.scholar)
        self.assertEqual(self.history(chat).data["results"][0]["body"], "Assalamu alaikum")
