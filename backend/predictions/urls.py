from django.urls import path

from . import views

urlpatterns = [
    path("predictions/generate/<int:group_id>", views.GeneratePredictionsView.as_view()),
    path("predictions/<int:group_id>", views.PredictionListView.as_view()),
]
