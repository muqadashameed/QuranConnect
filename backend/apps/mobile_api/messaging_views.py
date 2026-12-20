from django.shortcuts import get_object_or_404
from rest_framework import status
from rest_framework.response import Response

from .learning_views import LearningRequestPagination
from .messaging_serializers import (
    MarkMessagesReadSerializer, MessageHistorySerializer, MessageSerializer,
    SendMessageSerializer,
)
from .messaging_service import (
    can_send, conversation_data, conversation_queryset, get_conversation,
    mark_messages_read, participant_messages, send_message, unread_total,
)
from .views import PrivateAPIView


MESSAGE_PAGE_SIZE = 30


class ConversationListView(PrivateAPIView):
    def get(self, request):
        paginator = LearningRequestPagination()
        page = paginator.paginate_queryset(conversation_queryset(request.user), request, view=self)
        response = paginator.get_paginated_response([
            conversation_data(conversation, request.user) for conversation in page
        ])
        response.data["unread_count"] = unread_total(request.user)
        return response


class ConversationDetailView(PrivateAPIView):
    def get(self, request, pk):
        conversation = get_object_or_404(conversation_queryset(request.user), pk=pk)
        return Response(conversation_data(conversation, request.user))


class MessageListView(PrivateAPIView):
    def get(self, request, pk):
        conversation = get_conversation(request.user, pk)
        serializer = MessageHistorySerializer(data=request.query_params)
        serializer.is_valid(raise_exception=True)
        query = serializer.validated_data
        messages = participant_messages(conversation)
        after = query.get("after_id")
        if after is not None:
            messages = messages.filter(pk__gt=after).order_by("pk")
        else:
            before = query.get("before_id")
            if before is not None:
                messages = messages.filter(pk__lt=before)
            messages = messages.order_by("-pk")

        batch = list(messages[:MESSAGE_PAGE_SIZE + 1])
        has_more = len(batch) > MESSAGE_PAGE_SIZE
        page = batch[:MESSAGE_PAGE_SIZE]
        return Response({
            "results": MessageSerializer(page, many=True, context={"user": request.user}).data,
            "has_more": has_more,
            "next_before_id": page[-1].pk if after is None and has_more else None,
            "next_after_id": page[-1].pk if after is not None and page else after,
            "can_send": can_send(conversation, request.user),
        })

    def post(self, request, pk):
        # Return 404 for a private conversation before validating a payload.
        get_conversation(request.user, pk)
        serializer = SendMessageSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        message, replayed = send_message(request.user, pk, **serializer.validated_data)
        return Response({
            "message": MessageSerializer(message, context={"user": request.user}).data,
            "replayed": replayed,
        }, status=status.HTTP_200_OK if replayed else status.HTTP_201_CREATED)


class MessagesReadView(PrivateAPIView):
    def post(self, request, pk):
        conversation = get_conversation(request.user, pk)
        serializer = MarkMessagesReadSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        mark_messages_read(request.user, conversation, serializer.validated_data["through_id"])
        return Response(status=status.HTTP_204_NO_CONTENT)
