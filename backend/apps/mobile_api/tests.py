from datetime import timedelta

from django.contrib.auth import get_user_model
from django.test import override_settings
from django.utils import timezone
from rest_framework.authtoken.models import Token
from rest_framework.test import APITestCase

from apps.users.models import StudentProfile, TutorProfile

User = get_user_model()
BASE = "/api/v1/auth/"
PASSWORD = "Violet!River_2026"


@override_settings(CACHES={"default": {"BACKEND": "django.core.cache.backends.dummy.DummyCache"}})
class MobileAuthenticationTests(APITestCase):
    def registration(self, **overrides):
        return {
            "username": "teststudent",
            "email": "student@example.com",
            "first_name": "Test",
            "last_name": "Student",
            "role": "student",
            "gender": "other",
            "password1": PASSWORD,
            "password2": PASSWORD,
            **overrides,
        }

    def create_student(self):
        return User.objects.create_user(
            username="learner", email="learner@example.com",
            password=PASSWORD, role="student", gender="other",
        )

    def login(self):
        return self.client.post(
            BASE + "login/", {"username": "learner", "password": PASSWORD}, format="json"
        )

    def authorize(self, token):
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {token}")

    def test_health(self):
        self.assertEqual(self.client.get(BASE + "health/").data, {"status": "ok"})

    def test_register_student_hashes_password_and_creates_profile(self):
        response = self.client.post(BASE + "register/", self.registration(), format="json")
        self.assertEqual(response.status_code, 201, response.data)
        user = User.objects.get(username="teststudent")
        self.assertTrue(user.check_password(PASSWORD))
        self.assertNotEqual(user.password, PASSWORD)
        self.assertTrue(StudentProfile.objects.filter(user=user).exists())
        self.assertNotIn("password", response.data["user"])

    def test_register_scholar_remains_unverified(self):
        response = self.client.post(
            BASE + "register/", self.registration(role="tutor"), format="json"
        )
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(response.data["user"]["verification_status"], "unverified")
        self.assertTrue(response.data["user"]["requires_verification"])
        self.assertFalse(TutorProfile.objects.filter(user__username="teststudent").exists())

    def test_role_and_password_validation(self):
        for overrides in [
            {"role": "admin"},
            {"password2": "Different!123"},
            {"password1": "12345678", "password2": "12345678"},
        ]:
            response = self.client.post(
                BASE + "register/", self.registration(**overrides), format="json"
            )
            self.assertEqual(response.status_code, 400, response.data)
        self.assertFalse(User.objects.filter(username="teststudent").exists())

    def test_duplicate_registration(self):
        self.client.post(BASE + "register/", self.registration(), format="json")
        for data in [self.registration(), self.registration(username="another")]:
            self.assertEqual(
                self.client.post(BASE + "register/", data, format="json").status_code, 400
            )

    def test_login_me_logout(self):
        self.create_student()
        self.assertEqual(self.client.get(BASE + "me/").status_code, 401)
        response = self.login()
        self.assertEqual(response.status_code, 200, response.data)
        self.authorize(response.data["token"])
        self.assertEqual(self.client.get(BASE + "me/").data["user"]["role"], "student")
        self.assertEqual(self.client.post(BASE + "logout/").status_code, 204)
        self.assertEqual(self.client.get(BASE + "me/").status_code, 401)

    def test_invalid_credentials(self):
        self.create_student()
        response = self.client.post(
            BASE + "login/", {"username": "learner", "password": "wrong"}, format="json"
        )
        self.assertEqual(response.status_code, 401)
        self.assertFalse(Token.objects.exists())

    def test_login_rotates_token(self):
        self.create_student()
        old = self.login().data["token"]
        new = self.login().data["token"]
        self.assertNotEqual(old, new)
        self.authorize(old)
        self.assertEqual(self.client.get(BASE + "me/").status_code, 401)
        self.authorize(new)
        self.assertEqual(self.client.get(BASE + "me/").status_code, 200)

    def test_expired_token(self):
        self.create_student()
        token = self.login().data["token"]
        Token.objects.filter(key=token).update(created=timezone.now() - timedelta(hours=25))
        self.authorize(token)
        self.assertEqual(self.client.get(BASE + "me/").status_code, 401)

    def test_banned_user_cannot_sign_in_or_continue(self):
        user = self.create_student()
        token = self.login().data["token"]
        user.is_banned = True
        user.save(update_fields=["is_banned"])
        self.authorize(token)
        self.assertEqual(self.client.get(BASE + "me/").status_code, 401)
        self.client.credentials()
        self.assertEqual(self.login().status_code, 401)
