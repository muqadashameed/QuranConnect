from uuid import uuid4

from django.core import signing
from django.utils import timezone

from rest_framework.parsers import MultiPartParser
from rest_framework.response import Response
from rest_framework.throttling import UserRateThrottle

from .recitation_serializers import (
    ConfirmRecitationSerializer, RecitationSerializer, RecordingSerializer, VerseSerializer,
)
from .recitation_service import (
    InvalidRecording, RecitationUnavailable, VerseNotFound,
    analyze_recitation, detect_recitation, get_passage, get_verse, prepare_audio, result_from_transcript,
)
from .recitation_progress import with_history_token
from .views import PrivateAPIView


class RecitationThrottle(UserRateThrottle):
    scope = "mobile_recitation"
    rate = "5/min"


def _not_found():
    return Response({"detail": "The selected verse was not found in the Quran index."}, status=404)


def _unavailable():
    return Response({"detail": "Recitation practice is temporarily unavailable."}, status=503)


class VerseView(PrivateAPIView):
    def get(self, request):
        serializer = VerseSerializer(data=request.query_params)
        serializer.is_valid(raise_exception=True)
        try:
            return Response(get_verse(**serializer.validated_data))
        except VerseNotFound:
            return _not_found()
        except RecitationUnavailable:
            return _unavailable()


class AnalyzeRecitationView(PrivateAPIView):
    parser_classes = [MultiPartParser]
    throttle_classes = [RecitationThrottle]

    def post(self, request):
        serializer = RecitationSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        try:
            wav_bytes = prepare_audio(data["audio_file"])
            result = analyze_recitation(data["surah"], data["ayah"], wav_bytes)
            return Response(with_history_token(request.user, result, source="manual"))
        except InvalidRecording as exc:
            return Response({"audio_file": [str(exc)]}, status=400)
        except VerseNotFound:
            return _not_found()
        except RecitationUnavailable:
            return _unavailable()


DETECTION_SALT = "quranconnect.mobile.recitation.detection.v1"
DETECTION_TTL = 600


class DetectRecitationView(PrivateAPIView):
    parser_classes = [MultiPartParser]
    # Share the five-per-minute audio upload allowance with manual analysis.
    throttle_classes = [RecitationThrottle]

    def post(self, request):
        serializer = RecordingSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        try:
            wav_bytes = prepare_audio(serializer.validated_data["audio_file"])
            result = detect_recitation(wav_bytes)
            # The learner already sees the transcript. A signed, short-lived
            # token binds it to the authenticated user without storing audio.
            result["detection_token"] = signing.dumps(
                {"user": str(request.user.pk), "transcript": result["transcript"],
                 "attempt_id": str(uuid4()), "practiced_at": timezone.now().isoformat()},
                salt=DETECTION_SALT, compress=True,
            )
            return Response(result)
        except InvalidRecording as exc:
            return Response({"audio_file": [str(exc)]}, status=400)
        except RecitationUnavailable:
            return _unavailable()


class ConfirmRecitationThrottle(UserRateThrottle):
    scope = "mobile_recitation_confirm"
    rate = "15/min"


class ConfirmRecitationView(PrivateAPIView):
    throttle_classes = [ConfirmRecitationThrottle]

    def post(self, request):
        serializer = ConfirmRecitationSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        try:
            payload = signing.loads(
                data["detection_token"], salt=DETECTION_SALT, max_age=DETECTION_TTL,
            )
            if (
                not isinstance(payload, dict)
                or payload.get("user") != str(request.user.pk)
                or not isinstance(payload.get("transcript"), str)
                or len(payload["transcript"]) > 4000
            ):
                raise signing.BadSignature()
        except (signing.BadSignature, ValueError, TypeError):
            return Response({"detection_token": [
                "Verse detection has expired or is invalid. Detect the recording again."
            ]}, status=400)
        try:
            verse = (
                get_passage(data["surah"], data["ayah"], data["end_ayah"])
                if "end_ayah" in data else get_verse(data["surah"], data["ayah"])
            )
            result = result_from_transcript(verse, payload["transcript"])
            # Older, already issued detection tokens remain usable for
            # confirmation, but have no stable attempt ID for history.
            if payload.get("attempt_id") and payload.get("practiced_at"):
                result = with_history_token(
                    request.user, result, source="automatic",
                    attempt_id=payload["attempt_id"], practiced_at=payload["practiced_at"],
                )
            return Response(result)
        except VerseNotFound:
            return _not_found()
        except RecitationUnavailable:
            return _unavailable()

