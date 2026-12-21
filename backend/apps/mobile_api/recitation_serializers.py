from rest_framework import serializers

from .recitation_service import MAX_AUDIO_BYTES


class VerseSerializer(serializers.Serializer):
    surah = serializers.IntegerField(min_value=1, max_value=114)
    ayah = serializers.IntegerField(min_value=1, max_value=286)


class RecordingSerializer(serializers.Serializer):
    consent = serializers.BooleanField(required=True)
    audio_file = serializers.FileField(allow_empty_file=False, max_length=255)

    def validate_consent(self, value):
        if not value:
            raise serializers.ValidationError("Consent to external audio transcription is required.")
        return value

    def validate_audio_file(self, value):
        if value.size > MAX_AUDIO_BYTES:
            raise serializers.ValidationError("The recording must be at most 6 MiB.")
        return value


class RecitationSerializer(VerseSerializer, RecordingSerializer):
    pass


class ConfirmRecitationSerializer(VerseSerializer):
    detection_token = serializers.CharField(max_length=32000)
