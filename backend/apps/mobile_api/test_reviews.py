from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from threading import Barrier
from unittest.mock import patch

from django.db import IntegrityError, close_old_connections, connections, transaction
from rest_framework.test import APIClient, APITestCase, APITransactionTestCase

from apps.bookings.models import Job, Proposal
from apps.notifications.models import Notification
from apps.payments.models import Wallet, WalletTransaction

from .models import MobileLessonCompletion, MobileLessonReview
from .test_completion import CompletionFixture, LEARNING, NOTIFICATIONS


RECEIVED = "/api/v1/reviews/received/"


class ReviewFixture(CompletionFixture):
    def setUp(self):
        super().setUp()
        self.review_url = f"{LEARNING}{self.job.pk}/review/"

    def finish_first_lesson(self):
        self.authorize(self.student)
        result = self.complete()
        self.assertEqual(result.status_code, 200, result.data)
        return MobileLessonCompletion.objects.get(job=self.job)

    def send_review(self, rating=5, comment="Great Tajweed lesson.", **extra):
        return self.client.post(self.review_url, {
            "rating": rating, "comment": comment, **extra,
        }, format="json")

    def another_completed_request(self, title, rate="1.00"):
        self.authorize(self.student)
        job = Job.objects.create(
            student=self.student, title=title, description="Recitation practice",
            course="Tajweed", budget="$1.00 - $20.00", schedule="Evenings",
            duration="One lesson", preferred_gender="Any",
        )
        proposal = Proposal.objects.create(
            job=job, teacher=self.scholar, hourly_rate=rate,
            proposal_text="Recitation practice", rating=0, reviews=0,
        )
        award = self.client.post(
            f"{LEARNING}{job.pk}/proposals/{proposal.pk}/award/", {}, format="json",
        )
        self.assertEqual(award.status_code, 200, award.data)
        completion = self.client.post(f"{LEARNING}{job.pk}/completion/", {}, format="json")
        self.assertEqual(completion.status_code, 200, completion.data)
        return job


class LessonReviewTests(ReviewFixture, APITestCase):
    def test_authentication_required(self):
        self.client.credentials()
        self.assertEqual(self.client.get(self.review_url).status_code, 401)
        self.assertEqual(self.send_review().status_code, 401)
        self.assertEqual(self.client.get(RECEIVED).status_code, 401)

    def test_awarded_lesson_cannot_be_reviewed_until_completed(self):
        result = self.client.get(self.review_url)
        self.assertEqual(result.status_code, 200, result.data)
        self.assertFalse(result.data["can_review"])
        self.assertEqual(result.data["blocker_code"], "lesson_not_completed")
        self.assertIsNone(result.data["review"])
        self.assertEqual(result.data["rating_summary"], {"average_rating": None, "review_count": 0})
        response = self.send_review()
        self.assertEqual(response.status_code, 409, response.data)
        self.assertFalse(MobileLessonReview.objects.exists())
        self.assertFalse(Notification.objects.filter(type="review").exists())
        self.assert_no_release()

    def test_closed_request_without_verified_completion_cannot_be_reviewed(self):
        self.job.status = "Closed"
        self.job.save(update_fields=["status"])
        self.escrow.current_state = "released"
        self.escrow.save(update_fields=["current_state"])
        self.assertEqual(self.send_review().status_code, 409)
        self.assertFalse(MobileLessonReview.objects.exists())

    def test_unrelated_accounts_cannot_view_or_review(self):
        self.finish_first_lesson()
        self.authorize(self.other_student)
        self.assertEqual(self.client.get(self.review_url).status_code, 404)
        self.assertEqual(self.send_review().status_code, 404)
        self.assertEqual(self.client.get(RECEIVED).status_code, 403)
        self.authorize(self.other_scholar)
        self.assertEqual(self.client.get(self.review_url).status_code, 404)
        self.assertEqual(self.send_review().status_code, 403)
        self.assertEqual(self.client.get(RECEIVED).data["rating_summary"], {
            "average_rating": None, "review_count": 0,
        })

    def test_selected_scholar_can_view_status_but_cannot_review(self):
        self.finish_first_lesson()
        self.authorize(self.scholar)
        result = self.client.get(self.review_url)
        self.assertEqual(result.status_code, 200, result.data)
        self.assertFalse(result.data["can_review"])
        self.assertEqual(result.data["blocker_code"], "student_review_required")
        self.assertEqual(self.send_review().status_code, 403)
        self.assertFalse(MobileLessonReview.objects.exists())

    def test_student_submits_verified_review_with_correct_project_and_scholar(self):
        receipt = self.finish_first_lesson()
        self.student.first_name = "Test"
        self.student.last_name = "Learner"
        self.student.save(update_fields=["first_name", "last_name"])
        preview = self.client.get(self.review_url)
        self.assertTrue(preview.data["can_review"])
        self.assertIsNone(preview.data["review"])
        response = self.send_review(
            rating=5, comment="  Clear and helpful lesson.  ",
            reviewer=self.other_student.pk, tutor=self.other_scholar.pk,
            request_id=999, completion_id=999,
        )
        self.assertEqual(response.status_code, 201, response.data)
        result = response.data
        self.assertFalse(result["can_review"])
        self.assertFalse(result["replayed"])
        self.assertEqual(result["blocker_code"], "already_reviewed")
        self.assertEqual(result["rating_summary"], {"average_rating": "5.00", "review_count": 1})
        review = MobileLessonReview.objects.get()
        self.assertEqual(review.completion_id, receipt.pk)
        self.assertEqual(review.rating, 5)
        self.assertEqual(review.comment, "Clear and helpful lesson.")
        self.assertEqual(result["review"]["reviewer_name"], "Test Learner")
        self.assertEqual(result["review"]["request_title"], self.job.title)
        self.assertEqual(result["review"]["request_id"], self.job.pk)
        self.assertEqual(review.notification.user_id, self.scholar.pk)
        self.assertFalse(review.notification.is_read)
        # Feedback never modifies balances, ledger entries or escrow.
        self.assert_completed_once()
        self.authorize(self.scholar)
        scholar_view = self.client.get(self.review_url)
        self.assertEqual(scholar_view.data["review"], result["review"])
        self.assertFalse(scholar_view.data["can_review"])

    def test_rating_rejects_invalid_values_and_non_integer_json(self):
        self.finish_first_lesson()
        for rating in (0, 6, -1, 4.5, 5.0, True, False, "5", None, [], {}):
            with self.subTest(rating=rating):
                response = self.send_review(rating=rating)
                self.assertEqual(response.status_code, 400, response.data)
        missing = self.client.post(self.review_url, {"comment": "No rating"}, format="json")
        self.assertEqual(missing.status_code, 400)
        self.assertFalse(MobileLessonReview.objects.exists())
        self.assertFalse(Notification.objects.filter(type="review").exists())

    def test_comment_rejects_overlong_non_text_and_null_values(self):
        self.finish_first_lesson()
        for comment in ("x" * 1001, 100, True, None, [], {}):
            with self.subTest(comment=comment):
                self.assertEqual(self.send_review(comment=comment).status_code, 400)
        self.assertFalse(MobileLessonReview.objects.exists())

    def test_rating_only_review_is_allowed_and_comment_defaults_to_empty(self):
        self.finish_first_lesson()
        response = self.client.post(self.review_url, {"rating": 1}, format="json")
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(response.data["review"]["comment"], "")
        self.assertEqual(response.data["rating_summary"]["average_rating"], "1.00")

    def test_identical_retry_replays_and_changed_review_is_rejected(self):
        self.finish_first_lesson()
        first = self.send_review(rating=4, comment="Very good")
        self.assertEqual(first.status_code, 201, first.data)
        replay = self.send_review(rating=4, comment="  Very good ")
        self.assertEqual(replay.status_code, 200, replay.data)
        self.assertTrue(replay.data["replayed"])
        self.assertEqual(first.data["review"], replay.data["review"])
        changed = self.send_review(rating=5, comment="Very good")
        self.assertEqual(changed.status_code, 409, changed.data)
        self.assertEqual(changed.data["code"], "already_reviewed")
        self.assertEqual(MobileLessonReview.objects.count(), 1)
        self.assertEqual(Notification.objects.filter(type="review").count(), 1)

    def test_review_uses_database_range_and_one_per_completion_constraints(self):
        receipt = self.finish_first_lesson()
        for stars in (0, 6):
            with self.subTest(stars=stars):
                with self.assertRaises(IntegrityError), transaction.atomic():
                    MobileLessonReview.objects.create(completion=receipt, rating=stars)
        MobileLessonReview.objects.create(completion=receipt, rating=4)
        with self.assertRaises(IntegrityError), transaction.atomic():
            MobileLessonReview.objects.create(completion=receipt, rating=3)
        self.assertEqual(MobileLessonReview.objects.count(), 1)

    def test_distinct_completed_projects_update_the_real_average(self):
        self.finish_first_lesson()
        self.assertEqual(self.send_review(rating=5).status_code, 201)
        second_job = self.another_completed_request("Practice Quran reading")
        second = self.client.post(
            f"{LEARNING}{second_job.pk}/review/", {"rating": 2, "comment": "Room to improve"},
            format="json",
        )
        self.assertEqual(second.status_code, 201, second.data)
        self.assertEqual(second.data["rating_summary"], {"average_rating": "3.50", "review_count": 2})
        third_job = self.another_completed_request("Review Arabic pronunciation")
        third = self.client.post(f"{LEARNING}{third_job.pk}/review/", {"rating": 4}, format="json")
        self.assertEqual(third.status_code, 201, third.data)
        self.assertEqual(third.data["rating_summary"], {"average_rating": "3.67", "review_count": 3})
        self.authorize(self.scholar)
        received = self.client.get(RECEIVED)
        self.assertEqual(received.status_code, 200, received.data)
        self.assertEqual(received.data["count"], 3)
        self.assertEqual(received.data["rating_summary"], third.data["rating_summary"])
        self.assertEqual([entry["request_id"] for entry in received.data["results"]],
                         [third_job.pk, second_job.pk, self.job.pk])
        self.authorize(self.other_scholar)
        self.assertEqual(self.client.get(RECEIVED).data["results"], [])

    def test_received_review_history_paginates_and_summary_covers_all_pages(self):
        self.finish_first_lesson()
        self.assertEqual(self.send_review(rating=5).status_code, 201)
        for number in range(20):
            job = self.another_completed_request(f"Practice project {number}")
            response = self.client.post(f"{LEARNING}{job.pk}/review/", {"rating": 4}, format="json")
            self.assertEqual(response.status_code, 201, response.data)
        self.authorize(self.scholar)
        first = self.client.get(RECEIVED)
        self.assertEqual(first.data["count"], 21)
        self.assertEqual(len(first.data["results"]), 20)
        self.assertIsNotNone(first.data["next"])
        second = self.client.get(RECEIVED + "?page=2")
        self.assertEqual(len(second.data["results"]), 1)
        self.assertIsNone(second.data["next"])
        expected = {"average_rating": "4.05", "review_count": 21}
        self.assertEqual(first.data["rating_summary"], expected)
        self.assertEqual(second.data["rating_summary"], expected)

    def test_unrated_scholar_does_not_have_a_fabricated_average(self):
        self.authorize(self.scholar)
        received = self.client.get(RECEIVED)
        self.assertEqual(received.status_code, 200)
        self.assertEqual(received.data["results"], [])
        self.assertEqual(received.data["rating_summary"], {"average_rating": None, "review_count": 0})

    def test_invalidated_completion_excluded_from_received_average(self):
        self.finish_first_lesson()
        self.assertEqual(self.send_review().status_code, 201)
        self.escrow.current_state = "frozen"
        self.escrow.save(update_fields=["current_state"])
        self.authorize(self.scholar)
        received = self.client.get(RECEIVED)
        self.assertEqual(received.data["results"], [])
        self.assertEqual(received.data["rating_summary"]["review_count"], 0)
        self.assertIsNone(received.data["rating_summary"]["average_rating"])
        self.assertEqual(self.client.get(self.review_url).status_code, 409)

    def test_review_notification_links_to_scholar_owned_project(self):
        self.finish_first_lesson()
        self.assertEqual(self.send_review().status_code, 201)
        review = MobileLessonReview.objects.get()
        self.authorize(self.scholar)
        alerts = self.client.get(NOTIFICATIONS).data["results"]
        review_alerts = [item for item in alerts if item["type"] == "review"]
        self.assertEqual(len(review_alerts), 1)
        alert = review_alerts[0]
        self.assertEqual(alert["id"], review.notification_id)
        self.assertEqual(alert["request_id"], self.job.pk)
        self.assertFalse(alert["is_read"])
        self.assertIn("5-star", alert["body"])
        self.authorize(self.other_scholar)
        self.assertEqual(self.client.post(f"{NOTIFICATIONS}{alert['id']}/read/").status_code, 404)
        self.authorize(self.scholar)
        self.assertEqual(self.client.post(f"{NOTIFICATIONS}{alert['id']}/read/").status_code, 204)

    def test_invalid_review_notification_recipient_never_gets_project_link(self):
        self.finish_first_lesson()
        self.assertEqual(self.send_review().status_code, 201)
        review = MobileLessonReview.objects.get()
        review.notification.user = self.other_scholar
        review.notification.save(update_fields=["user"])
        self.authorize(self.other_scholar)
        alerts = self.client.get(NOTIFICATIONS).data["results"]
        self.assertEqual(len(alerts), 1)
        self.assertIsNone(alerts[0]["request_id"])
        self.assertEqual(self.client.get(self.review_url).status_code, 404)

    def test_failed_review_insert_rolls_back_its_notification(self):
        self.finish_first_lesson()
        with patch("apps.mobile_api.review_service.MobileLessonReview.objects.create",
                   side_effect=RuntimeError("simulated review write failure")):
            with self.assertRaises(RuntimeError):
                self.send_review()
        self.assertFalse(MobileLessonReview.objects.exists())
        self.assertFalse(Notification.objects.filter(type="review").exists())
        self.assert_completed_once()


class ConcurrentReviewTests(ReviewFixture, APITransactionTestCase):
    def test_concurrent_same_payload_creates_one_review_and_alert(self):
        self.finish_first_lesson()
        barrier = Barrier(2)
        token = self.tokens[self.student.pk]
        url = self.review_url

        def submit():
            close_old_connections()
            try:
                client = APIClient()
                client.credentials(HTTP_AUTHORIZATION=f"Token {token}")
                barrier.wait(timeout=10)
                response = client.post(url, {"rating": 4, "comment": "Helpful"}, format="json")
                return response.status_code, response.data.get("replayed")
            finally:
                connections.close_all()

        with ThreadPoolExecutor(max_workers=2) as executor:
            futures = [executor.submit(submit) for _ in range(2)]
            results = [future.result(timeout=30) for future in futures]
        self.assertCountEqual(results, [(201, False), (200, True)])
        self.assertEqual(MobileLessonReview.objects.count(), 1)
        self.assertEqual(Notification.objects.filter(type="review").count(), 1)
        self.assertEqual(Wallet.objects.get(user=self.scholar).balance, Decimal("15.25"))
        self.assertEqual(WalletTransaction.objects.filter(wallet__user=self.scholar).count(), 1)
