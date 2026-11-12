from django.conf import settings
from django.db import models


class Notification(models.Model):
    """Table 11: notifications."""

    TYPES = [
        ("low_stock", "low_stock"),
        ("prediction_ready", "prediction_ready"),
        ("sync_update", "sync_update"),
    ]

    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="notifications")
    group = models.ForeignKey("families.FamilyGroup", null=True, on_delete=models.CASCADE)
    item = models.ForeignKey("inventory.GroceryItem", null=True, blank=True, on_delete=models.SET_NULL)
    type = models.CharField(max_length=50, choices=TYPES)
    message = models.TextField()
    is_read = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "notifications"
        ordering = ["-created_at"]
