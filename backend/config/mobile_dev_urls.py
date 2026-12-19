from django.urls import include, path

urlpatterns = [
    path("api/v1/auth/", include("apps.mobile_api.urls")),
]
