from rest_framework import serializers, status
from rest_framework.exceptions import NotFound
from rest_framework.response import Response

from apps.notifications.models import Notification

from .learning_views import LearningRequestPagination
from .views import PrivateAPIView


class NotificationSerializer(serializers.ModelSerializer):
    request_id = serializers.SerializerMethodField()

    class Meta:
        model = Notification
        fields = (
            "id", "type", "title", "body", "is_read", "created_at", "request_id",
        )
        read_only_fields = fields

    def get_request_id(self, obj):
        # Older or deleted proposals have no deep link. Only link to a
        # request still owned by this notification's recipient.
        if obj.type != "proposal" or obj.proposal_id is None:
            return None
        if obj.proposal.job.student_id != obj.user_id:
            return None
        return obj.proposal.job_id


class NotificationListView(PrivateAPIView):
    def get(self, request):
        owned = Notification.objects.filter(user=request.user)
        queryset = owned.select_related("proposal__job").order_by("-created_at", "-pk")
        paginator = LearningRequestPagination()
        page = paginator.paginate_queryset(queryset, request, view=self)
        response = paginator.get_paginated_response(
            NotificationSerializer(page, many=True).data
        )
        response.data["unread_count"] = owned.filter(is_read=False).count()
        return response


class NotificationReadView(PrivateAPIView):
    def post(self, request, pk):
        # Scope the write to the authenticated recipient. Repeated marks
        # are idempotent and another recipient's ID is never disclosed.
        updated = Notification.objects.filter(pk=pk, user=request.user).update(is_read=True)
        if not updated:
            raise NotFound("This notification is not available.")
        return Response(status=status.HTTP_204_NO_CONTENT)
