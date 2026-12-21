from decimal import Decimal

from rest_framework import serializers


class ScholarDirectoryQuery(serializers.Serializer):
    search = serializers.CharField(max_length=100, required=False, allow_blank=True, default="")
    subject = serializers.CharField(max_length=100, required=False, allow_blank=True, default="")
    qualification = serializers.CharField(max_length=100, required=False, allow_blank=True, default="")
    gender = serializers.ChoiceField(
        choices=("male", "female", "other"), required=False,
    )
    min_rating = serializers.DecimalField(
        max_digits=3, decimal_places=2, min_value=Decimal("1.00"),
        max_value=Decimal("5.00"), required=False,
    )
    request_id = serializers.IntegerField(
        min_value=1, max_value=9223372036854775807, required=False,
    )


class ScholarDirectorySerializer(serializers.Serializer):
    id = serializers.IntegerField(source="user_id", read_only=True)
    display_name = serializers.SerializerMethodField()
    subjects = serializers.CharField(read_only=True)
    higher_qualification = serializers.SerializerMethodField()
    institute_name = serializers.SerializerMethodField()
    teaching_experience = serializers.IntegerField(read_only=True, allow_null=True)
    gender = serializers.CharField(source="user.gender", read_only=True, allow_null=True)
    verified = serializers.SerializerMethodField()
    rating_summary = serializers.SerializerMethodField()

    def get_display_name(self, profile):
        return profile.user.get_full_name() or profile.user.username

    def get_higher_qualification(self, profile):
        return profile.higher_qualification or ""

    def get_institute_name(self, profile):
        return profile.institute_name or ""

    def get_verified(self, profile):
        return profile.is_verified and profile.verification_status == "approved"

    def get_rating_summary(self, profile):
        # Database numeric rounding matches the existing mobile review summary.
        return {
            "average_rating": (
                f"{profile.average_rating:.2f}" if profile.average_rating is not None else None
            ),
            "review_count": profile.review_count,
        }
