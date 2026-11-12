from django.urls import path

from . import views

urlpatterns = [
    path("meals/generate", views.MealGenerateView.as_view()),
    path("meals/<int:group_id>", views.MealLatestView.as_view()),
]
