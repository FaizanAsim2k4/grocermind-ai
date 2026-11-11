from django.urls import path

from . import views

urlpatterns = [
    path("groups/create", views.GroupCreateView.as_view()),
    path("groups/join", views.GroupJoinView.as_view()),
    path("groups/<int:group_id>", views.GroupDetailView.as_view()),
    path("groups/<int:group_id>/members", views.GroupMembersView.as_view()),
]
