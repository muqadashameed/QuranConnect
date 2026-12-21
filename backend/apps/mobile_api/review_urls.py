from django.urls import path

from .review_views import ReceivedReviewListView

app_name = "mobile_reviews"

urlpatterns = [
    path("received/", ReceivedReviewListView.as_view(), name="received"),
]
