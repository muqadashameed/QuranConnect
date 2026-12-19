from django.shortcuts import get_object_or_404
from rest_framework import status
from rest_framework.exceptions import PermissionDenied
from rest_framework.pagination import PageNumberPagination
from rest_framework.response import Response

from .learning_serializers import (
    CreateLearningRequestSerializer,
    LearningRequestSerializer,
    visible_jobs,
)
from .views import PrivateAPIView


class LearningRequestPagination(PageNumberPagination):
    page_size = 20


class LearningRequestListView(PrivateAPIView):
    def get(self, request):
        paginator = LearningRequestPagination()
        page = paginator.paginate_queryset(visible_jobs(request.user), request, view=self)
        serializer = LearningRequestSerializer(page, many=True)
        return paginator.get_paginated_response(serializer.data)

    def post(self, request):
        if request.user.role != "student":
            raise PermissionDenied("Only students can post learning requests.")
        serializer = CreateLearningRequestSerializer(
            data=request.data, context={"request": request}
        )
        serializer.is_valid(raise_exception=True)
        job = serializer.save()
        created = visible_jobs(request.user).get(pk=job.pk)
        return Response(
            LearningRequestSerializer(created).data, status=status.HTTP_201_CREATED
        )


class LearningRequestDetailView(PrivateAPIView):
    def get(self, request, pk):
        job = get_object_or_404(visible_jobs(request.user), pk=pk)
        return Response(LearningRequestSerializer(job).data)
