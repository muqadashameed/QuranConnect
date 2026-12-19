from django.urls import path

from .notification_views import NotificationListView, NotificationReadView

app_name = "mobile_notifications"

urlpatterns = [
    path("", NotificationListView.as_view(), name="list"),
    path("<int:pk>/read/", NotificationReadView.as_view(), name="mark-read"),
]
