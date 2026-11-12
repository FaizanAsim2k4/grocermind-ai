from django.conf import settings
from django.db import models


class MealPlan(models.Model):
    """Table 10: meal_plans. plan_data is a nested JSON object:
    {"2026-11-12": {"breakfast": {...}, "lunch": {...}, "dinner": {...}}, ...}"""

    group = models.ForeignKey("families.FamilyGroup", on_delete=models.CASCADE, related_name="meal_plans")
    generated_by = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, on_delete=models.SET_NULL)
    plan_start_date = models.DateField()
    plan_end_date = models.DateField()
    plan_data = models.JSONField()
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "meal_plans"
        ordering = ["-created_at"]
