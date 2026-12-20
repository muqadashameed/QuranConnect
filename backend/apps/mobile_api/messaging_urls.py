from django.urls import path

from .messaging_views import (
    ConversationDetailView, ConversationListView, MessageListView, MessagesReadView,
)

app_name = "mobile_messaging"

urlpatterns = [
    path("conversations/", ConversationListView.as_view(), name="list"),
    path("conversations/<int:pk>/", ConversationDetailView.as_view(), name="detail"),
    path("conversations/<int:pk>/messages/", MessageListView.as_view(), name="messages"),
    path("conversations/<int:pk>/read/", MessagesReadView.as_view(), name="read"),
]
