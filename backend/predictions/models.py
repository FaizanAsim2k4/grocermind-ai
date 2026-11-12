from django.db import models


class Prediction(models.Model):
    """Table 9: predictions."""

    group = models.ForeignKey("families.FamilyGroup", on_delete=models.CASCADE, related_name="predictions")
    item = models.ForeignKey("inventory.GroceryItem", null=True, blank=True, on_delete=models.SET_NULL)
    item_name = models.CharField(max_length=150)
    unit = models.CharField(max_length=30)
    predicted_quantity = models.DecimalField(max_digits=10, decimal_places=2)
    current_quantity = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    to_buy = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    confidence_score = models.DecimalField(max_digits=5, decimal_places=2, null=True)
    days_left = models.IntegerField(null=True, blank=True)
    explanation = models.TextField(blank=True)
    prediction_week = models.DateField()
    model_version = models.CharField(max_length=20, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "predictions"
        indexes = [models.Index(fields=["group", "prediction_week"])]
