from django.urls import path

from . import views

urlpatterns = [
    path("ocr/scan", views.ScanView.as_view()),
    path("ocr/history/<int:group_id>", views.ScanHistoryView.as_view()),
]
