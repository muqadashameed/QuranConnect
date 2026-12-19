from django.urls import path

from .verification_views import ScholarVerificationView

app_name = "mobile_verification"

urlpatterns = [
    path("", ScholarVerificationView.as_view(), name="scholar-verification"),
]
