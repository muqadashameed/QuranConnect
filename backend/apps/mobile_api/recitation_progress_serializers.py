from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from rest_framework import serializers

from .recitation_service import MAX_PASSAGE_AYAHS, MAX_WORDS


class SaveHistorySerializer(serializers.Serializer):
    history_token = serializers.CharField(max_length=64000)


class HistoryQuerySerializer(serializers.Serializer):
    surah = serializers.IntegerField(min_value=1, max_value=114, required=False)
    limit = serializers.IntegerField(min_value=1, max_value=100, default=20)
    offset = serializers.IntegerField(min_value=0, max_value=1000000, default=0)


class ProgressQuerySerializer(serializers.Serializer):
    timezone = serializers.CharField(max_length=100, default="UTC")

    def validate_timezone(self, value):
        try:
            return ZoneInfo(value)
        except (ZoneInfoNotFoundError, ValueError):
            raise serializers.ValidationError("Choose a valid IANA time zone, such as Asia/Karachi.")


class ReviewWordSerializer(serializers.Serializer):
    word = serializers.CharField(max_length=500)
    missing_count = serializers.IntegerField(min_value=0, max_value=MAX_WORDS)
    different_count = serializers.IntegerField(min_value=0, max_value=MAX_WORDS)


class HistoryClaimsSerializer(serializers.Serializer):
    """Internal schema for authenticated server-signed claims, not client scores."""

    attempt_id = serializers.UUIDField()
    source = serializers.ChoiceField(choices=["manual", "automatic"])
    surah = serializers.IntegerField(min_value=1, max_value=114)
    ayah = serializers.IntegerField(min_value=1, max_value=286)
    end_ayah = serializers.IntegerField(min_value=1, max_value=286)
    word_match_percent = serializers.IntegerField(min_value=0, max_value=100)
    correct_count = serializers.IntegerField(min_value=0, max_value=MAX_WORDS)
    different_count = serializers.IntegerField(min_value=0, max_value=MAX_WORDS)
    missing_count = serializers.IntegerField(min_value=0, max_value=MAX_WORDS)
    extra_count = serializers.IntegerField(min_value=0, max_value=MAX_WORDS)
    review_words = ReviewWordSerializer(many=True, max_length=MAX_WORDS)
    practiced_at = serializers.DateTimeField()

    def validate(self, attrs):
        if not attrs["ayah"] <= attrs["end_ayah"] < attrs["ayah"] + MAX_PASSAGE_AYAHS:
            raise serializers.ValidationError("Invalid practice range.")
        expected = attrs["correct_count"] + attrs["different_count"] + attrs["missing_count"]
        heard = attrs["correct_count"] + attrs["different_count"] + attrs["extra_count"]
        total = expected + attrs["extra_count"]
        if not 1 <= expected <= MAX_WORDS or not 1 <= heard <= MAX_WORDS:
            raise serializers.ValidationError("Invalid word counts.")
        if attrs["word_match_percent"] != round(100 * attrs["correct_count"] / total):
            raise serializers.ValidationError("Invalid wording score.")
        review = attrs["review_words"]
        if (len({row["word"] for row in review}) != len(review)
                or any(not row["missing_count"] + row["different_count"] for row in review)
                or sum(row["missing_count"] for row in review) != attrs["missing_count"]
                or sum(row["different_count"] for row in review) != attrs["different_count"]):
            raise serializers.ValidationError("Invalid review words.")
        return attrs
