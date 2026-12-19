from decimal import Decimal

from django.db.models import Count
from rest_framework import serializers

from apps.bookings.models import Job


# Match the categories and gender preferences in the existing web request form.
COURSE_CHOICES = (
    "Hifz", "Nazra", "Tajweed", "Qirat", "Tafsir", "Arabic",
    "Islamic Studies", "Duas", "Basic Quran",
)
GENDER_CHOICES = ("Male", "Female", "Any")


def visible_jobs(user):
    """Never expose another student's private requests or closed jobs to scholars."""
    jobs = Job.objects.all()
    if user.role == "student":
        jobs = jobs.filter(student=user)
    elif user.role == "tutor":
        jobs = jobs.filter(
            status="Open",
            student__role="student",
            student__is_active=True,
            student__is_banned=False,
        )
    else:
        return jobs.none()
    return jobs.annotate(proposal_count=Count("proposals")).order_by("-created_at", "-pk")


class LearningRequestSerializer(serializers.ModelSerializer):
    proposal_count = serializers.IntegerField(read_only=True)

    class Meta:
        model = Job
        fields = (
            "id", "title", "course", "description", "preferred_gender", "budget",
            "schedule", "duration", "status", "created_at", "proposal_count",
        )
        read_only_fields = fields


class CreateLearningRequestSerializer(serializers.Serializer):
    title = serializers.CharField(max_length=255)
    course = serializers.ChoiceField(choices=COURSE_CHOICES)
    description = serializers.CharField(max_length=4000)
    preferred_gender = serializers.ChoiceField(choices=GENDER_CHOICES)
    start_time = serializers.TimeField(input_formats=["%H:%M"])
    end_time = serializers.TimeField(input_formats=["%H:%M"])
    budget_min = serializers.DecimalField(
        max_digits=9, decimal_places=2, min_value=Decimal("0.01")
    )
    budget_max = serializers.DecimalField(
        max_digits=9, decimal_places=2, min_value=Decimal("0.01")
    )

    def validate(self, attrs):
        if attrs["end_time"] <= attrs["start_time"]:
            raise serializers.ValidationError({
                "end_time": "End time must be later than start time on the same day."
            })
        if attrs["budget_max"] < attrs["budget_min"]:
            raise serializers.ValidationError({
                "budget_max": "Maximum budget must be at least the minimum budget."
            })
        return attrs

    def create(self, validated_data):
        # Ownership and status come from the authenticated account, not the payload.
        start = validated_data.pop("start_time").strftime("%H:%M")
        end = validated_data.pop("end_time").strftime("%H:%M")
        minimum = validated_data.pop("budget_min")
        maximum = validated_data.pop("budget_max")
        return Job.objects.create(
            student=self.context["request"].user,
            budget=f"${minimum:.2f} - ${maximum:.2f}",
            schedule=f"{start} - {end} (PKT)",
            duration="To be discussed",
            status="Open",
            **validated_data,
        )
