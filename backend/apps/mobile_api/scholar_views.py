from django.shortcuts import get_object_or_404
from rest_framework.exceptions import PermissionDenied
from rest_framework.response import Response

from .learning_views import LearningRequestPagination
from .scholar_serializers import ScholarDirectoryQuery, ScholarDirectorySerializer
from .scholar_service import directory_results, discoverable_scholars
from .views import PrivateAPIView


class StudentDirectoryAPIView(PrivateAPIView):
    def initial(self, request, *args, **kwargs):
        super().initial(request, *args, **kwargs)
        if request.user.role != "student":
            raise PermissionDenied("Only students can browse the scholar directory.")


class ScholarDirectoryView(StudentDirectoryAPIView):
    def get(self, request):
        query = ScholarDirectoryQuery(data=request.query_params)
        query.is_valid(raise_exception=True)
        scholars, matched_request = directory_results(request.user, query.validated_data)
        paginator = LearningRequestPagination()
        page = paginator.paginate_queryset(scholars, request, view=self)
        response = paginator.get_paginated_response(ScholarDirectorySerializer(page, many=True).data)
        response.data["matched_request"] = matched_request
        return response


class ScholarDetailView(StudentDirectoryAPIView):
    def get(self, request, pk):
        scholar = get_object_or_404(discoverable_scholars(), user_id=pk)
        return Response(ScholarDirectorySerializer(scholar).data)
