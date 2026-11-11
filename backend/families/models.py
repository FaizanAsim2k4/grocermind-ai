import secrets
from datetime import timedelta

from django.conf import settings
from django.db import models
from django.utils import timezone

INVITE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"  # same as the app
INVITE_VALID_DAYS = 7


def generate_invite_code() -> str:
    return "".join(secrets.choice(INVITE_ALPHABET) for _ in range(6))


def default_invite_expiry():
    return timezone.now() + timedelta(days=INVITE_VALID_DAYS)


class FamilyGroup(models.Model):
    """Table 2: family_groups."""

    group_name = models.CharField(max_length=100)
    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="owned_groups")
    invite_code = models.CharField(max_length=20, unique=True)
    invite_expires_at = models.DateTimeField(default=default_invite_expiry)
    # id of the matching household document in Firestore (used for syncing)
    firestore_id = models.CharField(max_length=64, unique=True, null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "family_groups"

    def invite_is_valid(self) -> bool:
        return self.invite_expires_at > timezone.now()


class GroupMember(models.Model):
    """Table 3: group_members."""

    ROLES = [("admin", "admin"), ("member", "member")]

    group = models.ForeignKey(FamilyGroup, on_delete=models.CASCADE, related_name="members")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="memberships")
    role = models.CharField(max_length=20, choices=ROLES, default="member")
    joined_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "group_members"
        unique_together = [("group", "user")]
