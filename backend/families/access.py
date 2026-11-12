from rest_framework.exceptions import NotFound, PermissionDenied

from .models import FamilyGroup, GroupMember


def group_for_member(user, group_id) -> FamilyGroup:
    """The group if it exists and the user belongs to it, else 404 / 403."""
    try:
        group = FamilyGroup.objects.get(pk=group_id)
    except (FamilyGroup.DoesNotExist, ValueError, TypeError):
        raise NotFound("Group not found")
    if not GroupMember.objects.filter(group=group, user=user).exists():
        raise PermissionDenied("You are not a member of this group")
    return group
