from django.db import transaction
from django.db.models import Count, F, OuterRef, Q, Subquery, Value
from django.db.models.functions import Coalesce
from django.shortcuts import get_object_or_404
from rest_framework.exceptions import APIException, PermissionDenied

from apps.bookings.models import Conversation, Job, Message
from apps.notifications.models import Notification

from .authentication import can_use_mobile
from .models import MobileMessageRequest


class MessageConflict(APIException):
    status_code = 409
    default_detail = "This message request ID has already been used with different text."
    default_code = "message_conflict"


def visible_conversations(user):
    """Only the two participants of the selected award may access a chat."""
    owner_field = "student_id" if user.role == "student" else "teacher_id"
    return Conversation.objects.filter(
        **{owner_field: user.pk},
        job__student_id=F("student_id"),
        job__awarded_teacher_id=F("teacher_id"),
        job__status__in=("Awarded", "Closed"),
        student__role="student",
        teacher__role="tutor",
    )


def conversation_participants_match(conversation):
    # Also used to validate notification links when a legacy job has changed.
    return (
        conversation.job.status in ("Awarded", "Closed")
        and conversation.job.student_id == conversation.student_id
        and conversation.job.awarded_teacher_id == conversation.teacher_id
        and conversation.student.role == "student"
        and conversation.teacher.role == "tutor"
    )


def peer_for(conversation, user):
    return conversation.teacher if conversation.student_id == user.pk else conversation.student


def can_send(conversation, user):
    return (
        conversation.job.status == "Awarded"
        and can_use_mobile(user)
        and can_use_mobile(peer_for(conversation, user))
    )


def conversation_queryset(user):
    # Subqueries avoid a per-conversation history query and keep list pagination
    # independent of the number of messages stored for each conversation.
    latest = Message.objects.filter(conversation_id=OuterRef("pk")).filter(
        Q(sender_id=OuterRef("student_id")) | Q(sender_id=OuterRef("teacher_id")),
    ).order_by("-pk")
    peer_field = "teacher_id" if user.role == "student" else "student_id"
    unread = Message.objects.filter(
        conversation_id=OuterRef("pk"), sender_id=OuterRef(peer_field), is_read=False,
    ).order_by().values("conversation_id").annotate(total=Count("pk")).values("total")
    return visible_conversations(user).select_related("job", "student", "teacher").annotate(
        latest_id=Subquery(latest.values("pk")[:1]),
        latest_body=Subquery(latest.values("body")[:1]),
        latest_sender_id=Subquery(latest.values("sender_id")[:1]),
        latest_at=Subquery(latest.values("created_at")[:1]),
        unread_count=Coalesce(Subquery(unread[:1]), Value(0)),
    ).annotate(last_activity=Coalesce("latest_at", "created_at")).order_by(
        "-last_activity", "-pk",
    )


def conversation_data(conversation, user):
    peer = peer_for(conversation, user)
    return {
        "id": conversation.pk,
        "request_id": conversation.job_id,
        "request_title": conversation.job.title,
        "request_status": conversation.job.status,
        "peer_name": peer.get_full_name() or peer.username,
        "can_send": can_send(conversation, user),
        "unread_count": conversation.unread_count,
        "last_message": {
            "id": conversation.latest_id,
            "body_preview": conversation.latest_body[:180],
            "is_mine": conversation.latest_sender_id == user.pk,
            "created_at": conversation.latest_at,
        } if conversation.latest_id is not None else None,
    }


def unread_total(user):
    peer_field = "conversation__teacher_id" if user.role == "student" else "conversation__student_id"
    return Message.objects.filter(
        conversation__in=visible_conversations(user),
        sender_id=F(peer_field), is_read=False,
    ).count()


def get_conversation(user, pk):
    return get_object_or_404(
        visible_conversations(user).select_related("job", "student", "teacher"), pk=pk,
    )


def participant_messages(conversation):
    return Message.objects.filter(
        conversation=conversation, sender_id__in=(conversation.student_id, conversation.teacher_id),
    )


@transaction.atomic
def send_message(user, pk, body, request_id):
    # Check authorization before taking locks; re-check after locking the job.
    initial = get_conversation(user, pk)
    get_object_or_404(Job.objects.select_for_update(), pk=initial.job_id)
    conversation = get_object_or_404(
        visible_conversations(user).select_related("job", "student", "teacher")
        .select_for_update(of=("self",)),
        pk=pk,
    )
    previous = MobileMessageRequest.objects.select_related("message").filter(
        conversation=conversation, sender=user, request_id=request_id,
    ).first()
    if previous:
        if previous.message.body != body:
            raise MessageConflict()
        return previous.message, True

    if not can_send(conversation, user):
        raise PermissionDenied("New messages are not available for this conversation.")

    message = Message.objects.create(conversation=conversation, sender=user, body=body)
    # Avoid including private message text in notifications.
    notification = Notification.objects.create(
        user=peer_for(conversation, user),
        type="message",
        title="New message received",
        body=f'You received a new message about "{conversation.job.title}".',
    )
    MobileMessageRequest.objects.create(
        conversation=conversation, sender=user, request_id=request_id,
        message=message, notification=notification,
    )
    return message, False


@transaction.atomic
def mark_messages_read(user, conversation, through_id):
    messages = participant_messages(conversation)
    get_object_or_404(messages, pk=through_id)
    # Acknowledge incoming messages through the displayed cursor, not newer
    # incoming messages or the caller's own outgoing messages.
    received = messages.filter(
        pk__lte=through_id, sender_id=peer_for(conversation, user).pk,
    )
    received.filter(is_read=False).update(is_read=True)
    Notification.objects.filter(
        user=user, type="message", is_read=False,
        mobile_message_request__message__in=received,
    ).update(is_read=True)
