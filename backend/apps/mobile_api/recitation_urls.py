from django.urls import path

from .recitation_views import (
    AnalyzeRecitationView, ConfirmRecitationView, DetectRecitationView, VerseView,
)

urlpatterns = [
    path("verse/", VerseView.as_view(), name="mobile-recitation-verse"),
    path("analyze/", AnalyzeRecitationView.as_view(), name="mobile-recitation-analyze"),
    path("detect/", DetectRecitationView.as_view(), name="mobile-recitation-detect"),
    path("confirm/", ConfirmRecitationView.as_view(), name="mobile-recitation-confirm"),
]
