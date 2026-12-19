from django.contrib.auth import get_user_model
from rest_framework.authtoken.models import Token
from rest_framework.test import APITestCase

from apps.bookings.models import Job, Proposal

User = get_user_model()
BASE = "/api/v1/learning/requests/"


class LearningRequestTests(APITestCase):
    def setUp(self):
        self.student = User.objects.create_user(
            username="student_one", role="student", email="one@example.com",
            first_name="First", last_name="Student", gender="other",
        )
        self.other = User.objects.create_user(
            username="student_two", role="student", email="two@example.com",
            first_name="Second", last_name="Student", gender="other",
        )
        self.scholar = User.objects.create_user(
            username="scholar_one", role="tutor", email="scholar@example.com",
            first_name="Test", last_name="Scholar", gender="other",
        )
        self.tokens = {
            user.pk: Token.objects.create(user=user).key
            for user in (self.student, self.other, self.scholar)
        }

    def authorize(self, user):
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {self.tokens[user.pk]}")

    def payload(self, **overrides):
        return {
            "title": "Learn Quran recitation",
            "course": "Tajweed",
            "description": "I would like help with correct pronunciation.",
            "preferred_gender": "Any",
            "start_time": "17:00",
            "end_time": "18:00",
            "budget_min": "10.00",
            "budget_max": "20.00",
            **overrides,
        }

    def job(self, user, status="Open", title="Practice Tajweed"):
        return Job.objects.create(
            student=user, title=title, course="Tajweed", description="Practice",
            preferred_gender="Any", budget="$10.00 - $20.00",
            schedule="17:00 - 18:00 (PKT)", duration="To be discussed", status=status,
        )

    def test_authentication_required(self):
        self.assertEqual(self.client.get(BASE).status_code, 401)
        self.assertEqual(
            self.client.post(BASE, self.payload(), format="json").status_code, 401
        )

    def test_student_creates_request_with_server_controlled_owner_and_status(self):
        self.authorize(self.student)
        response = self.client.post(
            BASE,
            self.payload(student=self.other.pk, awarded_teacher=self.scholar.pk, status="Awarded"),
            format="json",
        )
        self.assertEqual(response.status_code, 201, response.data)
        job = Job.objects.get(pk=response.data["id"])
        self.assertEqual(job.student, self.student)
        self.assertEqual(job.status, "Open")
        self.assertIsNone(job.awarded_teacher)
        self.assertEqual(job.budget, "$10.00 - $20.00")
        self.assertEqual(job.schedule, "17:00 - 18:00 (PKT)")
        self.assertEqual(response.data["proposal_count"], 0)

    def test_invalid_schedule_budget_and_course(self):
        self.authorize(self.student)
        for data in (
            self.payload(end_time="16:00"),
            self.payload(budget_min="-1"),
            self.payload(budget_min="30", budget_max="10"),
            self.payload(course="Unknown"),
            self.payload(preferred_gender="Unknown"),
            self.payload(title=" "),
        ):
            response = self.client.post(BASE, data, format="json")
            self.assertEqual(response.status_code, 400, response.data)
        self.assertFalse(Job.objects.exists())

    def test_student_only_lists_owned_requests_and_proposal_counts(self):
        own = self.job(self.student)
        self.job(self.other)
        closed = self.job(self.student, status="Closed")
        Proposal.objects.create(
            job=own, teacher=self.scholar, hourly_rate="10", proposal_text="I can help."
        )
        self.authorize(self.student)
        response = self.client.get(BASE)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data["count"], 2)
        results = {item["id"]: item for item in response.data["results"]}
        self.assertEqual(set(results), {own.pk, closed.pk})
        self.assertEqual(results[own.pk]["proposal_count"], 1)

    def test_student_cannot_view_other_students_request(self):
        own = self.job(self.student)
        other = self.job(self.other)
        self.authorize(self.student)
        self.assertEqual(self.client.get(f"{BASE}{own.pk}/").status_code, 200)
        self.assertEqual(self.client.get(f"{BASE}{other.pk}/").status_code, 404)

    def test_scholar_can_browse_only_open_active_student_requests(self):
        own = self.job(self.student)
        closed = self.job(self.student, status="Closed")
        awarded = self.job(self.student, status="Awarded")
        self.job(self.other)
        self.other.is_banned = True
        self.other.save(update_fields=["is_banned"])
        self.authorize(self.scholar)
        response = self.client.get(BASE)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual([item["id"] for item in response.data["results"]], [own.pk])
        self.assertNotIn("student", response.data["results"][0])
        self.assertEqual(self.client.get(f"{BASE}{own.pk}/").status_code, 200)
        self.assertEqual(self.client.get(f"{BASE}{closed.pk}/").status_code, 404)
        self.assertEqual(self.client.get(f"{BASE}{awarded.pk}/").status_code, 404)

    def test_scholar_cannot_post_request(self):
        self.authorize(self.scholar)
        self.assertEqual(
            self.client.post(BASE, self.payload(), format="json").status_code, 403
        )
        self.assertFalse(Job.objects.exists())

    def test_pagination_is_bounded(self):
        for number in range(21):
            self.job(self.student, title=f"Request {number}")
        self.authorize(self.student)
        response = self.client.get(BASE)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data["count"], 21)
        self.assertEqual(len(response.data["results"]), 20)
        self.assertIsNotNone(response.data["next"])
        self.assertEqual(len(self.client.get(BASE, {"page": 2}).data["results"]), 1)
