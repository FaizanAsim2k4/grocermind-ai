from django.conf import settings
from django.db import models
from django.utils import timezone


class Category(models.Model):
    """Table 4: categories."""

    category_name = models.CharField(max_length=100, unique=True)
    icon_url = models.TextField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "categories"


class GroceryItem(models.Model):
    """Table 5: grocery_items."""

    group = models.ForeignKey("families.FamilyGroup", on_delete=models.CASCADE, related_name="items")
    category = models.ForeignKey(Category, null=True, blank=True, on_delete=models.SET_NULL)
    item_name = models.CharField(max_length=150)
    quantity = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    unit = models.CharField(max_length=30)
    low_stock_threshold = models.DecimalField(max_digits=10, decimal_places=2, default=1)
    expiry_date = models.DateField(null=True, blank=True)
    added_by = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, on_delete=models.SET_NULL)
    # id of the matching item document in Firestore (used for syncing)
    firestore_id = models.CharField(max_length=64, null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        db_table = "grocery_items"
        indexes = [models.Index(fields=["group"])]

    @property
    def is_low_stock(self) -> bool:
        return self.quantity <= self.low_stock_threshold


class ConsumptionLog(models.Model):
    """Table 8: consumption_logs. item_name is kept so history survives an
    item being deleted."""

    ACTIONS = [("added", "added"), ("consumed", "consumed"), ("removed", "removed")]

    item = models.ForeignKey(GroceryItem, null=True, on_delete=models.SET_NULL, related_name="logs")
    item_name = models.CharField(max_length=150)
    unit = models.CharField(max_length=30, blank=True)
    group = models.ForeignKey("families.FamilyGroup", on_delete=models.CASCADE, related_name="logs")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, on_delete=models.SET_NULL)
    action_type = models.CharField(max_length=20, choices=ACTIONS)
    quantity_changed = models.DecimalField(max_digits=10, decimal_places=2)
    log_date = models.DateField(default=timezone.localdate)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "consumption_logs"
        indexes = [models.Index(fields=["group", "log_date"])]
