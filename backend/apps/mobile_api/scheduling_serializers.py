"""Strict scheduling input validation; users, prices and status are server-owned."""

from datetime import timedelta

from django.utils import timezone
from django.utils.dateparse import parse_datetime
from rest_framework import serializers


class AwareDateTimeField(serializers.DateTimeField):
    def to_internal_value(self, value):
        if not isinstance(value, str) or len(value) > 64:
            self.fail("invalid", format="ISO 8601 with a UTC offset")
        try:
            parsed = parse_datetime(value)
        except (ValueError, OverflowError):
            parsed = None
        if parsed is None or timezone.is_naive(parsed):
            self.fail("invalid", format="ISO 8601 with a UTC offset")
        return super().to_internal_value(value)


class TimeRangeSerializer(serializers.Serializer):
    starts_at = AwareDateTimeField()
    ends_at = AwareDateTimeField()
    maximum_duration = timedelta(hours=8)

    def validate(self, attrs):
        start, end = attrs["starts_at"], attrs["ends_at"]
        now = timezone.now()
        if start <= now or end > now + timedelta(days=90):
            raise serializers.ValidationError("Choose a future time within the next 90 days.")
        if not timedelta(minutes=15) <= end - start <= self.maximum_duration:
            raise serializers.ValidationError(
                f"Choose a duration of 15 minutes to {int(self.maximum_duration.total_seconds() / 60)} minutes."
            )
        return attrs


class ProposalSerializer(TimeRangeSerializer):
    maximum_duration = timedelta(hours=2)
    # Revision zero denotes no existing schedule. Stale commands never
    # overwrite a newer response or create a second notification.
    revision = serializers.IntegerField(min_value=0, max_value=2147483646)


class RevisionSerializer(serializers.Serializer):
    revision = serializers.IntegerField(min_value=1, max_value=2147483646)


class ResponseSerializer(RevisionSerializer):
    decision = serializers.ChoiceField(choices=["accept", "reject", "withdraw"])


class CalendarQuerySerializer(serializers.Serializer):
    starts_at = AwareDateTimeField(required=False)
    ends_at = AwareDateTimeField(required=False)
    status = serializers.ChoiceField(
        choices=["pending", "scheduled", "cancelled", "completed"], required=False,
    )

    def validate(self, attrs):
        start, end = attrs.get("starts_at"), attrs.get("ends_at")
        if (start is None) != (end is None):
            raise serializers.ValidationError("Provide both starts_at and ends_at for a calendar range.")
        if start is not None and (end <= start or end - start > timedelta(days=366)):
            raise serializers.ValidationError("Choose a valid calendar range of up to 366 days.")
        return attrs
