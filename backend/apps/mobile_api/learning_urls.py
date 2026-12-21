from django.urls import path

from .award_views import ProposalAwardView
from .completion_views import LessonCompletionView
from .learning_views import LearningRequestDetailView, LearningRequestListView
from .proposal_views import MyProposalListView, RequestProposalListView
from .review_views import LessonReviewView

app_name = "mobile_learning"

urlpatterns = [
    path("requests/", LearningRequestListView.as_view(), name="list"),
    path("requests/<int:pk>/", LearningRequestDetailView.as_view(), name="detail"),
    path("requests/<int:pk>/completion/", LessonCompletionView.as_view(), name="completion"),
    path("requests/<int:pk>/review/", LessonReviewView.as_view(), name="review"),
    path("requests/<int:pk>/proposals/", RequestProposalListView.as_view(), name="request-proposals"),
    path(
        "requests/<int:pk>/proposals/<int:proposal_id>/award/",
        ProposalAwardView.as_view(), name="award-proposal",
    ),
    path("proposals/", MyProposalListView.as_view(), name="my-proposals"),
]
