from django.contrib.auth import get_user_model
from django.db import connection
from django.test.utils import CaptureQueriesContext
from rest_framework.authtoken.models import Token
from rest_framework.test import APITestCase

from apps.bookings.models import Job
from apps.payments.models import WalletTransaction
from apps.users.models import TutorProfile

from .test_reviews import ReviewFixture
from .test_completion import LEARNING

User = get_user_model()
DIRECTORY = "/api/v1/scholars/"


class ScholarDirectoryTests(APITestCase):
    def setUp(self):
        self.student = User.objects.create_user(username="directory_student", role="student")
        self.other_student = User.objects.create_user(username="directory_other", role="student")
        self.male = self.make_scholar("zayd", first_name="Zayd", last_name="Ahmed",
                                     subjects="Tajweed, Hifz", gender="male")
        self.female = self.make_scholar("fatima", first_name="Fatima", last_name="Khan",
                                       subjects="Tajweed, Arabic", gender="female")
        self.arabic = self.make_scholar("arabic", first_name="Arabic", subjects="Arabic")
        self.authorize(self.student)

    def authorize(self, user):
        token, _ = Token.objects.get_or_create(user=user)
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {token.key}")

    def make_scholar(self, username, *, subjects="", qualification="Hifz certificate",
                     status="approved", verified=True, role="tutor", **user_fields):
        user = User.objects.create_user(
            username=username, role=role, email=f"{username}@example.com", **user_fields,
        )
        TutorProfile.objects.create(
            user=user, subjects=subjects, higher_qualification=qualification,
            institute_name="Test Institute", teaching_experience=3,
            certification="private/certificate.pdf", cnic_image="private/identity.png",
            verification_status=status, is_verified=verified,
            verification_review_note="Private reviewer note",
        )
        return user

    def job(self, student=None, **overrides):
        return Job.objects.create(**{
            "student": student or self.student, "title": "Learn Tajweed",
            "course": "Tajweed", "description": "Private learning preferences",
            "preferred_gender": "Female", "budget": "$10.00 - $20.00",
            "schedule": "Evenings", "duration": "One lesson", **overrides,
        })

    def ids(self, response):
        self.assertEqual(response.status_code, 200, response.data)
        return [row["id"] for row in response.data["results"]]

    def test_authentication_required_for_directory_and_detail(self):
        self.client.credentials()
        self.assertEqual(self.client.get(DIRECTORY).status_code, 401)
        self.assertEqual(self.client.get(f"{DIRECTORY}{self.male.pk}/").status_code, 401)

    def test_directory_is_student_only(self):
        self.authorize(self.male)
        self.assertEqual(self.client.get(DIRECTORY).status_code, 403)
        self.assertEqual(self.client.get(f"{DIRECTORY}{self.male.pk}/").status_code, 403)

    def test_only_approved_active_nonstaff_scholars_are_listed(self):
        hidden = [
            self.make_scholar("pending", status="pending"),
            self.make_scholar("rejected", status="rejected", verified=False),
            self.make_scholar("unverified", status="unverified", verified=False),
            self.make_scholar("inconsistent", verified=False),
            self.make_scholar("banned", is_banned=True),
            self.make_scholar("inactive", is_active=False),
            self.make_scholar("staff", is_staff=True),
            self.make_scholar("superuser", is_superuser=True),
            self.make_scholar("student_profile", role="student"),
            User.objects.create_user(username="no_profile", role="tutor"),
        ]
        result = self.client.get(DIRECTORY)
        self.assertCountEqual(self.ids(result), [self.male.pk, self.female.pk, self.arabic.pk])
        for user in hidden:
            with self.subTest(username=user.username):
                self.assertEqual(self.client.get(f"{DIRECTORY}{user.pk}/").status_code, 404)

    def test_detail_only_exposes_professional_fields_and_aggregate(self):
        result = self.client.get(f"{DIRECTORY}{self.female.pk}/")
        self.assertEqual(result.status_code, 200, result.data)
        self.assertEqual(set(result.data), {
            "id", "display_name", "subjects", "higher_qualification", "institute_name",
            "teaching_experience", "gender", "verified", "rating_summary",
        })
        self.assertEqual(result.data["display_name"], "Fatima Khan")
        self.assertEqual(result.data["subjects"], "Tajweed, Arabic")
        self.assertTrue(result.data["verified"])
        self.assertEqual(result.data["rating_summary"], {"average_rating": None, "review_count": 0})
        self.assertNotIn("private/", str(result.data))
        self.assertNotIn(self.female.email, str(result.data))

    def test_multiterm_name_search_and_username_fallback(self):
        self.assertEqual(self.ids(self.client.get(DIRECTORY, {"search": "  FATIMA khan  "})),
                         [self.female.pk])
        fallback = self.make_scholar("unnamed_teacher")
        self.assertEqual(self.ids(self.client.get(DIRECTORY, {"search": "unnamed_teacher"})),
                         [fallback.pk])

    def test_subject_qualification_gender_filters_combine(self):
        other = self.make_scholar(
            "female_diploma", subjects="Tajweed", qualification="Diploma", gender="female",
        )
        self.assertEqual(self.ids(self.client.get(DIRECTORY, {
            "subject": "tajweed", "qualification": "certificate", "gender": "female",
        })), [self.female.pk])
        self.assertNotIn(other.pk, self.ids(self.client.get(DIRECTORY, {"subject": "Arabic"})))

    def test_rating_filter_excludes_unrated_scholars(self):
        self.assertEqual(self.ids(self.client.get(DIRECTORY, {"min_rating": "1.00"})), [])

    def test_invalid_filter_values_are_rejected(self):
        for params in (
            {"search": "x" * 101}, {"subject": "x" * 101}, {"qualification": "x" * 101},
            {"gender": "invalid"}, {"min_rating": "0"}, {"min_rating": "5.01"},
            {"min_rating": "nan"}, {"request_id": "0"}, {"request_id": "not_an_id"},
        ):
            with self.subTest(params=params):
                result = self.client.get(DIRECTORY, params)
                self.assertEqual(result.status_code, 400, result.data)

    def test_recommendation_matches_owned_open_request_subject_and_gender(self):
        job = self.job()
        result = self.client.get(DIRECTORY, {"request_id": job.pk})
        self.assertEqual(self.ids(result), [self.female.pk])
        self.assertEqual(result.data["matched_request"], {
            "id": job.pk, "title": job.title, "course": "Tajweed", "preferred_gender": "Female",
        })
        self.assertNotIn("Private learning preferences", str(result.data))

    def test_any_gender_and_additional_recommendation_filters(self):
        job = self.job(preferred_gender="Any")
        result = self.client.get(DIRECTORY, {"request_id": job.pk})
        self.assertCountEqual(self.ids(result), [self.male.pk, self.female.pk])
        result = self.client.get(DIRECTORY, {"request_id": job.pk, "subject": "Arabic"})
        self.assertEqual(self.ids(result), [self.female.pk])

    def test_other_students_and_nonopen_requests_are_not_disclosed(self):
        other_job = self.job(self.other_student)
        awarded = self.job(status="Awarded")
        closed = self.job(status="Closed")
        for request_id in (other_job.pk, awarded.pk, closed.pk, closed.pk + 1000):
            with self.subTest(request_id=request_id):
                self.assertEqual(self.client.get(DIRECTORY, {"request_id": request_id}).status_code, 404)

    def test_unsupported_legacy_preferences_do_not_match_every_scholar(self):
        for job in (self.job(course=""), self.job(preferred_gender="Unknown")):
            self.assertEqual(self.client.get(DIRECTORY, {"request_id": job.pk}).status_code, 400)

    def test_directory_pagination_is_deterministic_and_bounded(self):
        for i in range(23):
            self.make_scholar(f"scholar_{i:02}", first_name="Same", subjects="Tajweed")
        with CaptureQueriesContext(connection) as queries:
            first = self.client.get(DIRECTORY)
        first_ids = self.ids(first)
        self.assertEqual(len(first_ids), 20)
        self.assertEqual(first.data["count"], 26)
        self.assertIsNotNone(first.data["next"])
        self.assertLessEqual(len(queries), 6)
        second = self.client.get(DIRECTORY, {"page": 2})
        second_ids = self.ids(second)
        self.assertEqual(len(second_ids), 6)
        self.assertFalse(set(first_ids) & set(second_ids))
        self.assertIsNone(second.data["next"])
        self.assertEqual(self.ids(self.client.get(DIRECTORY)), first_ids)

    def test_directory_state_is_refreshed_after_revocation(self):
        self.assertEqual(self.client.get(f"{DIRECTORY}{self.male.pk}/").status_code, 200)
        TutorProfile.objects.filter(user=self.male).update(verification_status="rejected", is_verified=False)
        self.assertEqual(self.client.get(f"{DIRECTORY}{self.male.pk}/").status_code, 404)
        self.assertNotIn(self.male.pk, self.ids(self.client.get(DIRECTORY)))


class ScholarDirectoryRatingTests(ReviewFixture, APITestCase):
    def test_actual_completed_reviews_are_aggregated_and_filtered(self):
        self.finish_first_lesson()
        self.assertEqual(self.send_review(rating=5, comment="Private first review.").status_code, 201)
        for rating in (4, 4):
            job = self.another_completed_request(f"Private lesson {rating}")
            response = self.client.post(f"{LEARNING}{job.pk}/review/",
                                        {"rating": rating, "comment": "Private feedback."}, format="json")
            self.assertEqual(response.status_code, 201, response.data)

        TutorProfile.objects.create(
            user=self.other_scholar, is_verified=True, verification_status="approved",
            subjects="Tajweed", certification="private/other.pdf",
        )
        self.authorize(self.other_student)
        result = self.client.get(DIRECTORY)
        self.assertEqual(result.status_code, 200, result.data)
        self.assertEqual([r["id"] for r in result.data["results"]], [self.scholar.pk, self.other_scholar.pk])
        first = result.data["results"][0]
        self.assertEqual(first["rating_summary"], {"average_rating": "4.33", "review_count": 3})
        self.assertEqual(result.data["results"][1]["rating_summary"],
                         {"average_rating": None, "review_count": 0})
        self.assertNotIn("Private first review.", str(result.data))
        self.assertNotIn("Private lesson", str(result.data))
        detail = self.client.get(f"{DIRECTORY}{self.scholar.pk}/")
        self.assertEqual(detail.data["rating_summary"], first["rating_summary"])
        self.assertNotIn("Private feedback.", str(detail.data))
        result = self.client.get(DIRECTORY, {"min_rating": "4.33"})
        self.assertEqual([r["id"] for r in result.data["results"]], [self.scholar.pk])
        self.assertEqual(self.client.get(DIRECTORY, {"min_rating": "4.34"}).data["results"], [])

    def test_reviews_with_invalid_completion_credit_do_not_contribute(self):
        receipt = self.finish_first_lesson()
        self.assertEqual(self.send_review().status_code, 201)
        WalletTransaction.objects.filter(pk=receipt.credit_id).update(amount=0)
        self.authorize(self.other_student)
        response = self.client.get(f"{DIRECTORY}{self.scholar.pk}/")
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data["rating_summary"], {"average_rating": None, "review_count": 0})

    def test_legacy_proposal_rating_does_not_create_directory_rating(self):
        self.proposal.rating = "4.9"
        self.proposal.reviews = 99
        self.proposal.save(update_fields=["rating", "reviews"])
        response = self.client.get(f"{DIRECTORY}{self.scholar.pk}/")
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data["rating_summary"], {"average_rating": None, "review_count": 0})
