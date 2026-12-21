from django.urls import path

from .ai_tutor_views import TutorQuestionView

urlpatterns = [
    path("ask/", TutorQuestionView.as_view(), name="mobile-tutor-ask"),
]
