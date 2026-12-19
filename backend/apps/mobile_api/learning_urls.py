from django.urls import path

from .learning_views import LearningRequestDetailView, LearningRequestListView

app_name = "mobile_learning"

urlpatterns = [
    path("requests/", LearningRequestListView.as_view(), name="list"),
    path("requests/<int:pk>/", LearningRequestDetailView.as_view(), name="detail"),
]
