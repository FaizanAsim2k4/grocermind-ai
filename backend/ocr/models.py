from django.conf import settings
from django.db import models


class InvoiceScan(models.Model):
    """Table 7: invoice_scans. The image itself is not kept (privacy), so
    image_url stays empty; the extracted items are stored as JSON text."""

    STATUSES = [("pending", "pending"), ("success", "success"), ("failed", "failed")]

    user = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, on_delete=models.SET_NULL)
    group = models.ForeignKey("families.FamilyGroup", on_delete=models.CASCADE, related_name="scans")
    image_url = models.TextField(blank=True, default="")
    extracted_text = models.TextField(null=True, blank=True)
    items_extracted = models.IntegerField(default=0)
    status = models.CharField(max_length=20, choices=STATUSES, default="pending")
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "invoice_scans"
        ordering = ["-created_at"]
