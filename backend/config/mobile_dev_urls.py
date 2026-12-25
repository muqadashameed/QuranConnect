from django.urls import include, path

from apps.mobile_api.mobile_admin import mobile_review_site

urlpatterns = [
    path("admin/", mobile_review_site.urls),
    path("api/v1/verification/", include("apps.mobile_api.verification_urls")),
    path("api/v1/auth/", include("apps.mobile_api.urls")),
    path("api/v1/wallet/", include("apps.mobile_api.wallet_urls")),
    path("api/v1/learning/", include("apps.mobile_api.learning_urls")),
    path("api/v1/messaging/", include("apps.mobile_api.messaging_urls")),
    path("api/v1/notifications/", include("apps.mobile_api.notification_urls")),
    path("api/v1/reviews/", include("apps.mobile_api.review_urls")),
    path("api/v1/scholars/", include("apps.mobile_api.scholar_urls")),
    path("api/v1/ai-tutor/", include("apps.mobile_api.ai_tutor_urls")),
    path("api/v1/recitation/", include("apps.mobile_api.recitation_urls")),
    path("api/v1/scheduling/", include("apps.mobile_api.scheduling_urls")),
    path("api/v1/live-lessons/", include("apps.mobile_api.live_lesson_urls")),
]

