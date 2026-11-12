from django.urls import path

from . import views

urlpatterns = [
    path("ai/predictions", views.ForecastView.as_view()),
    path("ai/meal-plan", views.MealPlanView.as_view()),
    path("ai/receipt", views.ReceiptView.as_view()),
]
