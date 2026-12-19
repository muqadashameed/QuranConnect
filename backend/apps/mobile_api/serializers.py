from django.contrib.auth import get_user_model
from django.contrib.auth.password_validation import validate_password
from django.contrib.auth.validators import UnicodeUsernameValidator
from django.core.exceptions import ValidationError as DjangoValidationError
from django.db import IntegrityError, transaction
from rest_framework import serializers

from apps.users.models import TutorProfile

User = get_user_model()


def account_data(user):
    verification_status = None
    verified = False
    if user.role == "tutor":
        profile = TutorProfile.objects.filter(user=user).first()
        verification_status = profile.verification_status if profile else "unverified"
        verified = bool(
            profile and profile.is_verified and verification_status == "approved"
        )
    return {
        "id": user.pk,
        "username": user.username,
        "first_name": user.first_name,
        "last_name": user.last_name,
        "email": user.email,
        "role": user.role,
        "gender": user.gender,
        "verification_status": verification_status,
        "verified": verified,
        "requires_verification": user.role == "tutor" and not verified,
    }


class RegisterSerializer(serializers.Serializer):
    username = serializers.CharField(max_length=150, validators=[UnicodeUsernameValidator()])
    first_name = serializers.CharField(max_length=150)
    last_name = serializers.CharField(max_length=150)
    email = serializers.EmailField(max_length=254)
    role = serializers.ChoiceField(choices=User.ROLE_CHOICES)
    gender = serializers.ChoiceField(choices=User.GENDER_CHOICES)
    password1 = serializers.CharField(write_only=True, trim_whitespace=False, max_length=128)
    password2 = serializers.CharField(write_only=True, trim_whitespace=False, max_length=128)

    def validate(self, attrs):
        if attrs["password1"] != attrs["password2"]:
            raise serializers.ValidationError({"password2": "Passwords do not match."})
        if attrs["role"] == "student" and len(attrs["first_name"] + " " + attrs["last_name"]) > 120:
            raise serializers.ValidationError({"last_name": "Your full name must be at most 120 characters."})
        candidate = User(
            username=User.normalize_username(attrs["username"]),
            first_name=attrs["first_name"],
            last_name=attrs["last_name"],
            email=User.objects.normalize_email(attrs["email"]),
            role=attrs["role"],
            gender=attrs["gender"],
        )
        if User.objects.filter(username=candidate.username).exists():
            raise serializers.ValidationError({"username": "This username is already in use."})
        if User.objects.filter(email__iexact=candidate.email).exists():
            raise serializers.ValidationError({"email": "This email is already in use."})
        try:
            validate_password(attrs["password1"], user=candidate)
        except DjangoValidationError as exc:
            raise serializers.ValidationError({"password1": exc.messages}) from exc
        attrs["username"] = candidate.username
        attrs["email"] = candidate.email
        return attrs

    def create(self, validated_data):
        password = validated_data.pop("password1")
        validated_data.pop("password2")
        try:
            with transaction.atomic():
                return User.objects.create_user(password=password, **validated_data)
        except IntegrityError as exc:
            raise serializers.ValidationError(
                {"username": "Unable to create the account. Check your username."}
            ) from exc


class LoginSerializer(serializers.Serializer):
    username = serializers.CharField(max_length=150)
    password = serializers.CharField(write_only=True, trim_whitespace=False, max_length=128)
