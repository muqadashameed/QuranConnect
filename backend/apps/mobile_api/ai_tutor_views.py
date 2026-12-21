from rest_framework import status
from rest_framework.response import Response
from rest_framework.throttling import UserRateThrottle

from .ai_tutor_serializers import TutorQuestionSerializer
from .ai_tutor_service import TutorUnavailable, ask_tutor
from .views import PrivateAPIView


class TutorQuestionThrottle(UserRateThrottle):
    scope = "mobile_tutor_question"
    rate = "10/min"


class TutorQuestionView(PrivateAPIView):
    throttle_classes = [TutorQuestionThrottle]

    def post(self, request):
        serializer = TutorQuestionSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        try:
            answer = ask_tutor(serializer.validated_data["question"])
        except TutorUnavailable:
            return Response(
                {"detail": "The AI Quran Tutor is currently unavailable. Try again later."},
                status=status.HTTP_503_SERVICE_UNAVAILABLE,
            )
        return Response(answer)
