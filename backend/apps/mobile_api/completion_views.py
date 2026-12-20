from rest_framework.response import Response

from .completion_service import complete_lesson, lesson_completion_status
from .views import PrivateAPIView


class LessonCompletionView(PrivateAPIView):
    def get(self, request, pk):
        return Response(lesson_completion_status(request.user, pk))

    def post(self, request, pk):
        # No amount, recipient, or status supplied by the client is trusted.
        return Response(complete_lesson(request.user, pk))
