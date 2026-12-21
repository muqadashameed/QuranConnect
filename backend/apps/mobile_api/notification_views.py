from rest_framework import serializers, status
from rest_framework.exceptions import NotFound
from rest_framework.response import Response

from apps.notifications.models import Notification

from .learning_views import LearningRequestPagination
from .messaging_service import conversation_participants_match
from .views import PrivateAPIView


class NotificationSerializer(serializers.ModelSerializer):
    request_id = serializers.SerializerMethodField()
    conversation_id = serializers.SerializerMethodField()

    class Meta:
        model = Notification
        fields = (
            "id", "type", "title", "body", "is_read", "created_at", "request_id",
            "conversation_id",
        )
        read_only_fields = fields

    def get_request_id(self, obj):
        if obj.type == "review":
            review = getattr(obj, "mobile_lesson_review", None)
            if review is None:
                return None
            receipt = review.completion
            job, escrow, credit = receipt.job, receipt.escrow, receipt.credit
            if (
                review.notification_id == obj.pk
                and job.status == "Closed" and escrow.current_state == "released"
                and job.awarded_teacher_id == obj.user_id
                and escrow.job_id == job.pk and escrow.student_id == job.student_id
                and escrow.tutor_id == obj.user_id and credit.wallet.user_id == obj.user_id
                and credit.transaction_type == "credit" and credit.amount == escrow.locked_amount
                and credit.amount > 0
            ):
                return job.pk
            return None
        if obj.type == "completion":
            receipt = (
                getattr(obj, "mobile_student_completion", None)
                or getattr(obj, "mobile_scholar_completion", None)
                or getattr(obj, "mobile_scholar_project_completion", None)
            )
            if receipt is None:
                return None
            job = receipt.job
            escrow = receipt.escrow
            if (
                job.status != "Closed" or escrow.current_state != "released"
                or escrow.job_id != job.pk
                or escrow.student_id != job.student_id
                or escrow.tutor_id != job.awarded_teacher_id
            ):
                return None
            if (
                (receipt.student_notification_id == obj.pk and job.student_id == obj.user_id)
                or (
                    obj.pk in (receipt.scholar_notification_id, receipt.scholar_project_notification_id)
                    and job.awarded_teacher_id == obj.user_id
                )
            ):
                return job.pk
            return None
        # Older or deleted proposals have no deep link. Only link to a
        # request still owned by this notification's recipient.
        if obj.type != "proposal" or obj.proposal_id is None:
            return None
        if obj.proposal.job.student_id != obj.user_id:
            return None
        return obj.proposal.job_id

    def get_conversation_id(self, obj):
        if obj.type != "message":
            return None
        receipt = getattr(obj, "mobile_message_request", None)
        if receipt is None:
            return None
        message = receipt.message
        conversation = message.conversation
        participants = (conversation.student_id, conversation.teacher_id)
        if (
            obj.user_id not in participants
            or message.sender_id not in participants
            or message.sender_id == obj.user_id
            or receipt.sender_id != message.sender_id
            or receipt.conversation_id != conversation.pk
            or not conversation_participants_match(conversation)
        ):
            return None
        return conversation.pk


class NotificationListView(PrivateAPIView):
    def get(self, request):
        owned = Notification.objects.filter(user=request.user)
        queryset = owned.select_related(
            "proposal__job",
            "mobile_student_completion__job", "mobile_student_completion__escrow",
            "mobile_scholar_completion__job", "mobile_scholar_completion__escrow",
            "mobile_scholar_project_completion__job", "mobile_scholar_project_completion__escrow",
            "mobile_lesson_review__completion__job", "mobile_lesson_review__completion__escrow",
            "mobile_lesson_review__completion__credit__wallet",
            "mobile_message_request__message__conversation__job",
            "mobile_message_request__message__conversation__student",
            "mobile_message_request__message__conversation__teacher",
        ).order_by("-created_at", "-pk")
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
