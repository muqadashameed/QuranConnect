from datetime import timedelta

from django.utils import timezone
from rest_framework.authentication import TokenAuthentication
from rest_framework.exceptions import AuthenticationFailed


TOKEN_LIFETIME = timedelta(hours=24)


def can_use_mobile(user):
    return (
        user.is_active
        and not user.is_banned
        and user.role in ("student", "tutor")
        and not user.is_staff
        and not user.is_superuser
    )


class MobileTokenAuthentication(TokenAuthentication):
    """Mobile-only tokens with a finite lifetime and account-status checks."""

    def authenticate_credentials(self, key):
        user, token = super().authenticate_credentials(key)
        if not can_use_mobile(user):
            raise AuthenticationFailed("This account cannot access the mobile app.")
        if timezone.now() >= token.created + TOKEN_LIFETIME:
            raise AuthenticationFailed("Session expired. Sign in again.")
        return user, token
