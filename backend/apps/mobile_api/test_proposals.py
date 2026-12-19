from django.contrib.auth import get_user_model
from rest_framework.authtoken.models import Token
from rest_framework.test import APITestCase

from apps.bookings.models import Job, Proposal
from apps.users.models import TutorProfile

User = get_user_model()
BASE = "/api/v1/learning/requests/"
MINE = "/api/v1/learning/proposals/"


class ProposalTests(APITestCase):
    def setUp(self):
        self.student = User.objects.create_user(
            username="proposal_student", role="student", email="student@example.com"
        )
        self.other_student = User.objects.create_user(
            username="other_student", role="student", email="other@example.com"
        )
        self.scholar = User.objects.create_user(
            username="verified_scholar", role="tutor", email="scholar@example.com",
            first_name="Verified", last_name="Scholar",
        )
        self.other_scholar = User.objects.create_user(
            username="another_scholar", role="tutor", email="another@example.com"
        )
        for scholar in (self.scholar, self.other_scholar):
            TutorProfile.objects.create(
                user=scholar, certification="test-fixtures/placeholder.pdf",
                is_verified=True, verification_status="approved",
            )
        self.tokens = {
            user.pk: Token.objects.create(user=user).key
            for user in (self.student, self.other_student, self.scholar, self.other_scholar)
        }
        self.job = self.make_job(self.student)
        self.url = f"{BASE}{self.job.pk}/proposals/"

    def make_job(self, student, status="Open"):
        return Job.objects.create(
            student=student, title="Learn Tajweed", description="Practice recitation",
            course="Tajweed", budget="$10.00 - $20.00",
            schedule="17:00 - 18:00 (PKT)", duration="To be discussed",
            preferred_gender="Any", status=status,
        )

    def authorize(self, user):
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {self.tokens[user.pk]}")

    def payload(self, **overrides):
        return {
            "hourly_rate": "12.50",
            "proposal_text": "I can teach beginner Tajweed.",
            "availability": "Weekday evenings",
            **overrides,
        }

    def submit(self, url=None, **overrides):
        return self.client.post(url or self.url, self.payload(**overrides), format="json")

    def test_authentication_required(self):
        self.assertEqual(self.client.get(self.url).status_code, 401)
        self.assertEqual(self.client.get(MINE).status_code, 401)
        self.assertEqual(self.submit().status_code, 401)

    def test_verified_scholar_can_submit_with_server_controlled_fields(self):
        self.authorize(self.scholar)
        other_job = self.make_job(self.other_student)
        response = self.submit(
            teacher=self.other_scholar.pk, job=other_job.pk, status="Awarded",
            rating="4.9", reviews=99,
        )
        self.assertEqual(response.status_code, 201, response.data)
        proposal = Proposal.objects.get(pk=response.data["id"])
        self.assertEqual(proposal.teacher, self.scholar)
        self.assertEqual(proposal.job, self.job)
        self.assertEqual(proposal.status, "Pending")
        self.assertEqual(proposal.hourly_rate, "12.50")
        self.assertEqual(proposal.rating, 0)
        self.assertEqual(proposal.reviews, 0)
        self.assertEqual(response.data["scholar_name"], "Verified Scholar")
        self.assertEqual(response.data["job_id"], self.job.pk)
        self.job.refresh_from_db()
        self.assertEqual(self.job.status, "Open")
        self.assertIsNone(self.job.awarded_teacher)

    def test_both_verification_flags_are_required(self):
        self.authorize(self.scholar)
        profile = TutorProfile.objects.get(user=self.scholar)
        profile.is_verified = False
        profile.save(update_fields=["is_verified"])
        self.assertEqual(self.submit().status_code, 403)
        profile.is_verified = True
        profile.verification_status = "pending"
        profile.save(update_fields=["is_verified", "verification_status"])
        self.assertEqual(self.submit().status_code, 403)
        profile.delete()
        self.assertEqual(self.submit().status_code, 403)
        self.assertFalse(Proposal.objects.exists())

    def test_student_cannot_submit(self):
        self.authorize(self.student)
        self.assertEqual(self.submit().status_code, 403)
        self.assertFalse(Proposal.objects.exists())

    def test_duplicate_submission_conflicts(self):
        self.authorize(self.scholar)
        response = self.submit()
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(self.submit().status_code, 409)
        self.assertEqual(Proposal.objects.filter(job=self.job).count(), 1)

    def test_invalid_proposal_data(self):
        self.authorize(self.scholar)
        for data in (
            {"hourly_rate": "0"}, {"hourly_rate": "-1"},
            {"hourly_rate": "12.345"}, {"hourly_rate": "not a number"},
            {"proposal_text": " "}, {"proposal_text": "a" * 4001},
            {"availability": "a" * 101},
        ):
            with self.subTest(fields=data.keys()):
                response = self.submit(**data)
                self.assertEqual(response.status_code, 400, response.data)
        self.assertFalse(Proposal.objects.exists())

    def test_non_open_or_banned_student_requests_are_unavailable(self):
        self.authorize(self.scholar)
        for job_status in ("Closed", "Awarded"):
            job = self.make_job(self.student, status=job_status)
            self.assertEqual(self.submit(f"{BASE}{job.pk}/proposals/").status_code, 404)
        self.other_student.is_banned = True
        self.other_student.save(update_fields=["is_banned"])
        banned_job = self.make_job(self.other_student)
        self.assertEqual(self.submit(f"{BASE}{banned_job.pk}/proposals/").status_code, 404)
        self.assertFalse(Proposal.objects.exists())

    def test_student_reviews_only_owned_request(self):
        for scholar in (self.scholar, self.other_scholar):
            self.authorize(scholar)
            response = self.submit()
            self.assertEqual(response.status_code, 201, response.data)
        self.authorize(self.student)
        response = self.client.get(self.url)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data["count"], 2)
        for item in response.data["results"]:
            self.assertNotIn("email", item)
            self.assertNotIn("teacher", item)
        self.authorize(self.other_student)
        self.assertEqual(self.client.get(self.url).status_code, 404)

    def test_scholar_sees_only_own_proposals_even_after_award(self):
        self.authorize(self.scholar)
        first = self.submit()
        self.assertEqual(first.status_code, 201, first.data)
        self.authorize(self.other_scholar)
        second = self.submit()
        self.assertEqual(second.status_code, 201, second.data)
        self.job.status = "Awarded"
        self.job.save(update_fields=["status"])
        self.authorize(self.scholar)
        for url in (self.url, MINE):
            response = self.client.get(url)
            self.assertEqual(response.status_code, 200, response.data)
            self.assertEqual([item["id"] for item in response.data["results"]], [first.data["id"]])
        unrelated = self.make_job(self.student, status="Closed")
        self.assertEqual(self.client.get(f"{BASE}{unrelated.pk}/proposals/").status_code, 404)
        self.authorize(self.student)
        self.assertEqual(self.client.get(MINE).status_code, 403)

    def test_proposal_list_pagination(self):
        for _ in range(21):
            job = self.make_job(self.student)
            Proposal.objects.create(
                job=job, teacher=self.scholar, hourly_rate="12.50",
                proposal_text="I can teach Tajweed.", rating=0,
            )
        self.authorize(self.scholar)
        response = self.client.get(MINE)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data["count"], 21)
        self.assertEqual(len(response.data["results"]), 20)
        self.assertIsNotNone(response.data["next"])
        self.assertEqual(len(self.client.get(MINE, {"page": 2}).data["results"]), 1)
