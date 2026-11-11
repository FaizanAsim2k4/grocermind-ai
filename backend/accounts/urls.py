from django.urls import path

from .views import SessionView

urlpatterns = [
    path("auth/session", SessionView.as_view()),
]
