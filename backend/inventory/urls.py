from django.urls import path

from . import views

urlpatterns = [
    path("categories", views.CategoryListView.as_view()),
    path("categories/add", views.CategoryAddView.as_view()),
    path("inventory/add", views.InventoryAddView.as_view()),
    path("inventory/<int:pk>", views.InventoryRouteView.as_view()),
    path("inventory/<int:group_id>/low-stock", views.LowStockView.as_view()),
]
