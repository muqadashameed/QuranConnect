from django.urls import path

from .live_lesson_views import JoinRoomView, RoomActionView, RoomStatusView

app_name = "mobile_live_lesson"

urlpatterns = [
    path("requests/<int:pk>/", RoomStatusView.as_view(), name="status"),
    path("requests/<int:pk>/join/", JoinRoomView.as_view(), name="join"),
    path("requests/<int:pk>/action/", RoomActionView.as_view(), name="action"),
]
