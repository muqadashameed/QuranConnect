from django.urls import path

from .learning_views import LearningRequestDetailView, LearningRequestListView
from .proposal_views import MyProposalListView, RequestProposalListView

app_name = "mobile_learning"

urlpatterns = [
    path("requests/", LearningRequestListView.as_view(), name="list"),
    path("requests/<int:pk>/", LearningRequestDetailView.as_view(), name="detail"),
    path("requests/<int:pk>/proposals/", RequestProposalListView.as_view(), name="request-proposals"),
    path("proposals/", MyProposalListView.as_view(), name="my-proposals"),
]
