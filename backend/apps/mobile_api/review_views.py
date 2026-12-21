from rest_framework import status
from rest_framework.exceptions import PermissionDenied
from rest_framework.response import Response

from .learning_views import LearningRequestPagination
from .review_serializers import CreateLessonReviewSerializer, LessonReviewSerializer
from .review_service import lesson_review_status, rating_summary, received_reviews, submit_lesson_review
from .views import PrivateAPIView


class LessonReviewView(PrivateAPIView):
    def get(self, request, pk):
        return Response(lesson_review_status(request.user, pk))

    def post(self, request, pk):
        if request.user.role != "student":
            raise PermissionDenied("Only students can submit lesson reviews.")
        serializer = CreateLessonReviewSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        result = submit_lesson_review(request.user, pk, **serializer.validated_data)
        return Response(result, status=status.HTTP_200_OK if result["replayed"] else status.HTTP_201_CREATED)


class ReceivedReviewListView(PrivateAPIView):
    def get(self, request):
        if request.user.role != "tutor":
            raise PermissionDenied("Only scholars can view their received reviews.")
        queryset = received_reviews(request.user)
        paginator = LearningRequestPagination()
        page = paginator.paginate_queryset(queryset, request, view=self)
        response = paginator.get_paginated_response(LessonReviewSerializer(page, many=True).data)
        response.data["rating_summary"] = rating_summary(queryset)
        return response
