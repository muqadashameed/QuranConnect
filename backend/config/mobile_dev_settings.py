"""Local mobile development settings. Never deploy these settings."""

import os
from pathlib import Path

from django.core.management.utils import get_random_secret_key

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = os.environ.get("MOBILE_DEV_SECRET_KEY") or get_random_secret_key()
DEBUG = True
ALLOWED_HOSTS = ["localhost", "127.0.0.1", "10.0.2.2", "testserver"]

INSTALLED_APPS = [
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "apps.users.apps.UsersConfig",
    "apps.bookings.apps.BookingsConfig",
    "apps.notifications.apps.NotificationsConfig",
    "rest_framework",
    "rest_framework.authtoken",
    "apps.mobile_api.apps.MobileApiConfig",
]
MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
]
ROOT_URLCONF = "config.mobile_dev_urls"
AUTH_USER_MODEL = "users.CustomUser"

# Deliberately fixed database name: never inherit the web app's DATABASE_URL.
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "quranconnect_mobile_dev",
        "USER": os.environ.get("MOBILE_DEV_DB_USER", os.environ.get("USER", "mac")),
        "PASSWORD": os.environ.get("MOBILE_DEV_DB_PASSWORD", ""),
        "HOST": os.environ.get("MOBILE_DEV_DB_HOST", ""),
        "PORT": os.environ.get("MOBILE_DEV_DB_PORT", ""),
    }
}
AUTH_PASSWORD_VALIDATORS = [
    {"NAME": "django.contrib.auth.password_validation.UserAttributeSimilarityValidator"},
    {"NAME": "django.contrib.auth.password_validation.MinimumLengthValidator"},
    {"NAME": "django.contrib.auth.password_validation.CommonPasswordValidator"},
    {"NAME": "django.contrib.auth.password_validation.NumericPasswordValidator"},
]
REST_FRAMEWORK = {
    "DEFAULT_RENDERER_CLASSES": ["rest_framework.renderers.JSONRenderer"],
    "DEFAULT_AUTHENTICATION_CLASSES": [
        "apps.mobile_api.authentication.MobileTokenAuthentication"
    ],
    "DEFAULT_PERMISSION_CLASSES": ["rest_framework.permissions.IsAuthenticated"],
}
DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"
LANGUAGE_CODE = "en-us"
TIME_ZONE = "UTC"
USE_TZ = True
