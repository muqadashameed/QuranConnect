from rest_framework.parsers import MultiPartParser
from rest_framework.response import Response
from rest_framework.throttling import UserRateThrottle

from .recitation_serializers import RecitationSerializer, VerseSerializer
from .recitation_service import (
    InvalidRecording, RecitationUnavailable, VerseNotFound,
    analyze_recitation, get_verse, prepare_audio,
)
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
            return Response(analyze_recitation(data["surah"], data["ayah"], wav_bytes))
        except InvalidRecording as exc:
            return Response({"audio_file": [str(exc)]}, status=400)
        except VerseNotFound:
            return _not_found()
        except RecitationUnavailable:
            return _unavailable()
