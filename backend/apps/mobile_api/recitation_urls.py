from django.urls import path

from .recitation_progress_views import (
    RecitationHistoryView, RecitationHistoryDetailView, RecitationProgressView,
)

from .recitation_views import (
    AnalyzeRecitationView, ConfirmRecitationView, DetectRecitationView, VerseView,
)

urlpatterns = [
    path("history/", RecitationHistoryView.as_view(), name="mobile-recitation-history"),
    path("history/<uuid:attempt_id>/", RecitationHistoryDetailView.as_view(), name="mobile-recitation-history-detail"),
    path("progress/", RecitationProgressView.as_view(), name="mobile-recitation-progress"),
    path("verse/", VerseView.as_view(), name="mobile-recitation-verse"),
    path("analyze/", AnalyzeRecitationView.as_view(), name="mobile-recitation-analyze"),
    path("detect/", DetectRecitationView.as_view(), name="mobile-recitation-detect"),
    path("confirm/", ConfirmRecitationView.as_view(), name="mobile-recitation-confirm"),
]

