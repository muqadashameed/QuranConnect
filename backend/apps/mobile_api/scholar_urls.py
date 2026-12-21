from django.urls import path

from .scholar_views import ScholarDetailView, ScholarDirectoryView

urlpatterns = [
    path("", ScholarDirectoryView.as_view(), name="mobile-scholar-directory"),
    path("<int:pk>/", ScholarDetailView.as_view(), name="mobile-scholar-detail"),
]
