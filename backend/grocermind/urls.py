from django.urls import include, path

urlpatterns = [
    path("api/", include("accounts.urls")),
    path("api/", include("families.urls")),
    path("api/", include("inventory.urls")),
    path("api/", include("notifications.urls")),
    path("api/", include("analytics.urls")),
    path("api/", include("predictions.urls")),
    path("api/", include("meals.urls")),
    path("api/", include("ocr.urls")),
    path("api/", include("ai.urls")),
]
