from django.urls import path

from .scheduling_views import (
    AvailabilityDetailView, CancelTimeView, LessonCalendarView, OwnAvailabilityView, ProposeTimeView,
    RequestAvailabilityView, RequestDetailView, RequestListView, RespondToTimeView,
)

app_name = "mobile_scheduling"

urlpatterns = [
    path("requests/", RequestListView.as_view(), name="requests"),
    path("requests/<int:pk>/", RequestDetailView.as_view(), name="request"),
    path("requests/<int:pk>/availability/", RequestAvailabilityView.as_view(), name="request-availability"),
    path("requests/<int:pk>/propose/", ProposeTimeView.as_view(), name="propose"),
    path("requests/<int:pk>/respond/", RespondToTimeView.as_view(), name="respond"),
    path("requests/<int:pk>/cancel/", CancelTimeView.as_view(), name="cancel"),
    path("lessons/", LessonCalendarView.as_view(), name="calendar"),
    path("availability/", OwnAvailabilityView.as_view(), name="availability"),
    path("availability/<int:pk>/", AvailabilityDetailView.as_view(), name="availability-detail"),
]
