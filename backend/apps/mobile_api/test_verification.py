from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from PIL import Image

from django.contrib.auth import get_user_model
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import Client, override_settings
from rest_framework.authtoken.models import Token
from rest_framework.test import APITestCase

from apps.bookings.models import Job
from apps.notifications.models import Notification
from apps.users.models import TutorProfile
from .verification_serializers import MAX_DOCUMENT_BYTES
from .verification_service import review_verification

User = get_user_model()
BASE = "/api/v1/verification/"


def document(name, image_format):
    buffer = BytesIO()
    Image.new("RGB", (24, 24), color="white").save(buffer, format=image_format)
    mime = "application/pdf" if image_format == "PDF" else "image/png"
    return SimpleUploadedFile(name, buffer.getvalue(), content_type=mime)


class ScholarVerificationTests(APITestCase):
    def setUp(self):
        self.media_dir = TemporaryDirectory()
        self.addCleanup(self.media_dir.cleanup)
        settings = override_settings(MEDIA_ROOT=self.media_dir.name)
        settings.enable()
        self.addCleanup(settings.disable)

        self.scholar = User.objects.create_user(username="verification_scholar", role="tutor")
        self.student = User.objects.create_user(username="verification_student", role="student")
        self.other_scholar = User.objects.create_user(username="other_scholar", role="tutor")
        self.reviewer = User.objects.create_superuser(
            username="verification_admin", email="admin@example.com", password="TestOnly!4826",
        )
        self.staff = User.objects.create_user(username="unauthorized_staff", is_staff=True)
        self.tokens = {
            user.pk: Token.objects.create(user=user).key
            for user in (self.scholar, self.student, self.other_scholar)
        }
        self.admin = Client()
        self.admin.force_login(self.reviewer)

    def authorize(self, user):
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {self.tokens[user.pk]}")

    def payload(self, **overrides):
        return {
            "higher_qualification": "Test teaching certificate",
            "institute_name": "Example institute",
            "teaching_experience": 3,
            "subjects": "Tajweed",
            "certification": document("sample.pdf", "PDF"),
            "cnic_image": document("sample.png", "PNG"),
            **overrides,
        }

    def submit(self, **overrides):
        return self.client.post(BASE, self.payload(**overrides), format="multipart")

    @staticmethod
    def decision(profile, decision, note=""):
        return {
            "decision": decision, "note": note,
            "submission_version": profile.verification_submitted_at.isoformat(),
        }

    def submit_pending(self):
        self.authorize(self.scholar)
        response = self.submit()
        self.assertEqual(response.status_code, 201, response.data)
        return TutorProfile.objects.get(user=self.scholar)

    @staticmethod
    def review_url(profile):
        return f"/admin/users/tutorprofile/{profile.pk}/review/"

    @staticmethod
    def download_url(profile, kind):
        return f"/admin/users/tutorprofile/{profile.pk}/document/{kind}/"

    def test_authentication_and_scholar_role_required(self):
        self.assertEqual(self.client.get(BASE).status_code, 401)
        self.assertEqual(self.submit().status_code, 401)
        self.authorize(self.student)
        self.assertEqual(self.client.get(BASE).status_code, 403)
        self.assertEqual(self.submit().status_code, 403)

    def test_unverified_scholar_can_start_and_other_scholar_is_isolated(self):
        self.authorize(self.scholar)
        data = self.client.get(BASE).data
        self.assertEqual(data["verification_status"], "unverified")
        self.assertTrue(data["can_submit"])
        self.submit_pending()
        self.authorize(self.other_scholar)
        data = self.client.get(BASE).data
        self.assertEqual(data["verification_status"], "unverified")
        self.assertFalse(data["has_certificate"])
        self.assertEqual(data["higher_qualification"], "")
        self.assertIsNone(data["submitted_at"])

    def test_valid_submission_is_private_and_cannot_self_approve(self):
        self.authorize(self.scholar)
        response = self.submit(
            user=self.other_scholar.pk, is_verified=True, verification_status="approved",
        )
        self.assertEqual(response.status_code, 201, response.data)
        profile = TutorProfile.objects.get(user=self.scholar)
        self.assertEqual(profile.verification_status, "pending")
        self.assertFalse(profile.is_verified)
        self.assertIsNotNone(profile.verification_submitted_at)
        self.assertTrue(profile.certification.storage.exists(profile.certification.name))
        self.assertTrue(profile.cnic_image.storage.exists(profile.cnic_image.name))
        self.assertNotIn("sample.pdf", profile.certification.name)
        self.assertNotIn("sample.png", profile.cnic_image.name)
        self.assertTrue(response.data["has_certificate"])
        self.assertTrue(response.data["has_identity_image"])
        self.assertFalse(response.data["can_submit"])
        self.assertNotIn("certification", response.data)
        self.assertNotIn("cnic_image", response.data)
        self.assertEqual(
            Client().get("/mobile-private-media/" + profile.certification.name).status_code,
            404,
        )

    def test_invalid_and_oversize_documents_are_rejected(self):
        self.authorize(self.scholar)
        bad_cert = SimpleUploadedFile("not.pdf", b"not a document", content_type="application/pdf")
        bad_id = document("identity.pdf", "PDF")
        oversized = SimpleUploadedFile("big.pdf", b"x" * (MAX_DOCUMENT_BYTES + 1))
        for overrides in (
            {"certification": bad_cert}, {"cnic_image": bad_id},
            {"certification": oversized}, {"teaching_experience": -1},
            {"higher_qualification": " "},
        ):
            with self.subTest(fields=tuple(overrides)):
                self.assertEqual(self.submit(**overrides).status_code, 400)
        self.assertFalse(TutorProfile.objects.exists())
        self.assertFalse(any(path.is_file() for path in Path(self.media_dir.name).rglob("*")))

    def test_pending_submission_cannot_be_replaced(self):
        profile = self.submit_pending()
        old_name = profile.certification.name
        response = self.submit()
        self.assertEqual(response.status_code, 409, response.data)
        profile.refresh_from_db()
        self.assertEqual(profile.certification.name, old_name)
        self.assertEqual(TutorProfile.objects.count(), 1)

    def test_approved_scholar_cannot_overwrite_reviewed_documents(self):
        profile = self.submit_pending()
        review_verification(
            profile.pk, self.reviewer, "approved",
            expected_submission=profile.verification_submitted_at.isoformat(),
        )
        self.assertEqual(self.submit().status_code, 409)
        profile.refresh_from_db()
        self.assertTrue(profile.is_verified)

    def test_pending_scholar_cannot_submit_proposal(self):
        self.submit_pending()
        job = self.make_job()
        response = self.client.post(
            f"/api/v1/learning/requests/{job.pk}/proposals/",
            {"hourly_rate": "15.00", "proposal_text": "Test proposal"}, format="json",
        )
        self.assertEqual(response.status_code, 403)

    def make_job(self):
        return Job.objects.create(
            student=self.student, title="Practice Tajweed", description="Practice",
            course="Tajweed", preferred_gender="Any", budget="$10 - $20",
            schedule="17:00 - 18:00 (PKT)", duration="To be discussed",
        )

    def test_staff_without_review_permission_and_anonymous_cannot_access_documents(self):
        profile = self.submit_pending()
        review_url = self.review_url(profile)
        document_url = self.download_url(profile, "certificate")
        anonymous = Client()
        self.assertEqual(anonymous.get(review_url).status_code, 302)
        self.assertEqual(anonymous.get(document_url).status_code, 302)
        anonymous.force_login(self.scholar)
        self.assertEqual(anonymous.post(review_url, self.decision(profile, "approved")).status_code, 302)
        anonymous.force_login(self.staff)
        self.assertEqual(anonymous.get(document_url).status_code, 403)
        self.assertEqual(anonymous.post(review_url, self.decision(profile, "approved")).status_code, 403)
        profile.refresh_from_db()
        self.assertEqual(profile.verification_status, "pending")

    def test_admin_can_view_and_download_documents_as_attachments(self):
        profile = self.submit_pending()
        self.assertEqual(self.admin.get("/admin/").status_code, 200)
        self.assertEqual(self.admin.get(self.review_url(profile)).status_code, 200)
        response = self.admin.get(self.download_url(profile, "certificate"))
        self.assertEqual(response.status_code, 200)
        self.assertIn("attachment", response["Content-Disposition"])
        self.assertIn("no-store", response["Cache-Control"])
        self.assertEqual(response["X-Content-Type-Options"], "nosniff")
        # Django’s test client closes an exhausted streaming response itself.
        self.assertTrue(b"".join(response.streaming_content).startswith(b"%PDF-"))
        self.assertEqual(self.admin.get(self.download_url(profile, "unknown")).status_code, 404)

    def test_admin_approval_unlocks_proposals_and_creates_one_notification(self):
        profile = self.submit_pending()
        response = self.admin.post(self.review_url(profile), self.decision(profile, "approved"))
        self.assertEqual(response.status_code, 302)
        profile.refresh_from_db()
        self.assertEqual(profile.verification_status, "approved")
        self.assertTrue(profile.is_verified)
        self.assertEqual(profile.verification_reviewed_by, self.reviewer)
        self.assertIsNotNone(profile.verification_reviewed_at)
        alert = Notification.objects.get(user=self.scholar, type="verification")
        self.assertFalse(alert.is_read)
        self.assertIn("approved", alert.title)
        response = self.client.get("/api/v1/auth/me/")
        self.assertFalse(response.data["user"]["requires_verification"])
        job = self.make_job()
        response = self.client.post(
            f"/api/v1/learning/requests/{job.pk}/proposals/",
            {"hourly_rate": "15.00", "proposal_text": "Test proposal"}, format="json",
        )
        self.assertEqual(response.status_code, 201, response.data)
        # Repeating or changing a decision via an old form cannot notify twice.
        self.admin.post(self.review_url(profile), self.decision(profile, "rejected", "Old form"))
        self.assertEqual(Notification.objects.filter(user=self.scholar, type="verification").count(), 1)
        profile.refresh_from_db()
        self.assertTrue(profile.is_verified)

    def test_rejection_requires_feedback_and_allows_resubmission(self):
        profile = self.submit_pending()
        response = self.admin.post(self.review_url(profile), self.decision(profile, "rejected"))
        self.assertEqual(response.status_code, 200)
        profile.refresh_from_db()
        self.assertEqual(profile.verification_status, "pending")
        response = self.admin.post(
            self.review_url(profile), self.decision(profile, "rejected", "Upload a clearer certificate."),
        )
        self.assertEqual(response.status_code, 302)
        profile.refresh_from_db()
        self.assertEqual(profile.verification_status, "rejected")
        self.assertFalse(profile.is_verified)
        data = self.client.get(BASE).data
        self.assertTrue(data["can_submit"])
        self.assertEqual(data["review_note"], "Upload a clearer certificate.")
        self.assertEqual(Notification.objects.filter(user=self.scholar, type="verification").count(), 1)
        old_cert = profile.certification.name
        old_id = profile.cnic_image.name
        storage = profile.certification.storage
        with self.captureOnCommitCallbacks(execute=True):
            response = self.submit()
        self.assertEqual(response.status_code, 201, response.data)
        profile.refresh_from_db()
        self.assertEqual(profile.verification_status, "pending")
        self.assertEqual(profile.verification_review_note, "")
        self.assertIsNone(profile.verification_reviewed_by)
        self.assertFalse(storage.exists(old_cert))
        self.assertFalse(storage.exists(old_id))
        self.assertTrue(storage.exists(profile.certification.name))

    def test_admin_cannot_approve_missing_document(self):
        profile = self.submit_pending()
        profile.cnic_image.storage.delete(profile.cnic_image.name)
        response = self.admin.post(self.review_url(profile), self.decision(profile, "approved"))
        self.assertEqual(response.status_code, 200)
        profile.refresh_from_db()
        self.assertFalse(profile.is_verified)
        self.assertEqual(profile.verification_status, "pending")
        self.assertFalse(Notification.objects.exists())

    def test_failed_approval_rolls_back_status_and_alert(self):
        profile = self.submit_pending()
        with patch(
            "apps.mobile_api.verification_service.Notification.objects.create",
            side_effect=RuntimeError("Simulated alert write failure"),
        ):
            with self.assertRaises(RuntimeError):
                review_verification(
                    profile.pk, self.reviewer, "approved",
                    expected_submission=profile.verification_submitted_at.isoformat(),
                )
        profile.refresh_from_db()
        self.assertEqual(profile.verification_status, "pending")
        self.assertFalse(profile.is_verified)
        self.assertFalse(Notification.objects.exists())

    def test_stale_review_form_cannot_approve_newer_documents(self):
        profile = self.submit_pending()
        stale_form = self.decision(profile, "approved")
        self.admin.post(
            self.review_url(profile), self.decision(profile, "rejected", "Upload again."),
        )
        self.assertEqual(self.submit().status_code, 201)
        response = self.admin.post(self.review_url(profile), stale_form)
        self.assertEqual(response.status_code, 200)
        profile.refresh_from_db()
        self.assertEqual(profile.verification_status, "pending")
        self.assertFalse(profile.is_verified)
        self.assertEqual(Notification.objects.filter(user=self.scholar).count(), 1)

    def test_failed_submission_removes_new_files(self):
        self.authorize(self.scholar)
        with patch.object(TutorProfile, "save", side_effect=RuntimeError("Simulated save failure")):
            with self.assertRaises(RuntimeError):
                self.submit()
        self.assertFalse(TutorProfile.objects.exists())
        self.assertFalse(any(path.is_file() for path in Path(self.media_dir.name).rglob("*")))
