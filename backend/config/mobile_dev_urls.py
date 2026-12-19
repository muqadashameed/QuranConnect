from django.urls import include, path

urlpatterns = [
    path("api/v1/auth/", include("apps.mobile_api.urls")),
    path("api/v1/learning/", include("apps.mobile_api.learning_urls")),
    path("api/v1/notifications/", include("apps.mobile_api.notification_urls")),
]
