from django.urls import path

from .recitation_views import AnalyzeRecitationView, VerseView

urlpatterns = [
    path("verse/", VerseView.as_view(), name="mobile-recitation-verse"),
    path("analyze/", AnalyzeRecitationView.as_view(), name="mobile-recitation-analyze"),
]
