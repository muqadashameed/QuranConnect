from rest_framework.permissions import BasePermission, IsAuthenticated
from rest_framework.response import Response
from rest_framework.throttling import UserRateThrottle

from .models import MobileRecitationAttempt
from .recitation_progress import (
    HistoryConflict, InvalidHistoryToken, history_data, progress_summary, save_history,
)
from .recitation_progress_serializers import (
    HistoryQuerySerializer, ProgressQuerySerializer, SaveHistorySerializer,
)
from .views import PrivateAPIView


class IsStudent(BasePermission):
    message = "Recitation progress is available to student accounts only."

    def has_permission(self, request, view):
        return getattr(request.user, "role", None) == "student"


class ProgressThrottle(UserRateThrottle):
    scope = "mobile_recitation_progress"
    rate = "60/min"


class StudentProgressView(PrivateAPIView):
    permission_classes = [IsAuthenticated, IsStudent]
    throttle_classes = [ProgressThrottle]


class RecitationHistoryView(StudentProgressView):
    def get(self, request):
        serializer = HistoryQuerySerializer(data=request.query_params)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        attempts = MobileRecitationAttempt.objects.filter(student=request.user)
        if "surah" in data:
            attempts = attempts.filter(surah=data["surah"])
        offset, limit = data["offset"], data["limit"]
        count = attempts.count()
        return Response({
            "count": count, "offset": offset, "limit": limit,
            "attempts": [history_data(attempt) for attempt in attempts[offset:offset + limit]],
        })

    def post(self, request):
        serializer = SaveHistorySerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        try:
            attempt, created = save_history(request.user, serializer.validated_data["history_token"])
        except InvalidHistoryToken:
            return Response({"history_token": ["The result is invalid or expired. Analyze a new recording."]}, status=400)
        except HistoryConflict:
            return Response({"detail": "A different result for this recording is already saved."}, status=409)
        return Response({"attempt": history_data(attempt)}, status=201 if created else 200)


class RecitationHistoryDetailView(StudentProgressView):
    def delete(self, request, attempt_id):
        deleted, _ = MobileRecitationAttempt.objects.filter(
            student=request.user, attempt_id=attempt_id,
        ).delete()
        if not deleted:
            return Response({"detail": "Practice attempt not found."}, status=404)
        return Response(status=204)


class RecitationProgressView(StudentProgressView):
    def get(self, request):
        serializer = ProgressQuerySerializer(data=request.query_params)
        serializer.is_valid(raise_exception=True)
        return Response(progress_summary(request.user, serializer.validated_data["timezone"]))
