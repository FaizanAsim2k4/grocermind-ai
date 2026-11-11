from django.urls import path

from . import views

urlpatterns = [
    path("notifications/clear/<int:user_id>", views.NotificationClearView.as_view()),
    path("notifications/<int:notification_id>/read", views.NotificationReadView.as_view()),
    path("notifications/<int:user_id>", views.NotificationListView.as_view()),
]
