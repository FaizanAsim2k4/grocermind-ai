from django.urls import path

from . import views

urlpatterns = [
    path("analytics/<int:group_id>/summary", views.SummaryView.as_view()),
    path("analytics/<int:group_id>/logs", views.LogsView.as_view()),
]
