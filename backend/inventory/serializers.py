from decimal import Decimal

from rest_framework import serializers

from grocermind.limits import max_quantity, quantity_limit_message

from .models import Category, GroceryItem

# A low-stock level is a few units, never more than the stored-data ceiling.
MAX_THRESHOLD = Decimal("99999")

UNITS = ["pcs", "kg", "g", "L", "ml", "pack", "dozen", "litre", "pieces"]


class CategorySerializer(serializers.ModelSerializer):
    class Meta:
        model = Category
        fields = ["category_name", "icon_url"]


class ItemCreateSerializer(serializers.Serializer):
    group_id = serializers.IntegerField()
    item_name = serializers.CharField(max_length=150)
    quantity = serializers.DecimalField(max_digits=10, decimal_places=2, min_value=Decimal("0"))
    unit = serializers.CharField(max_length=30)
    category_id = serializers.IntegerField(required=False, allow_null=True)
    expiry_date = serializers.DateField(required=False, allow_null=True)
    low_stock_threshold = serializers.DecimalField(
        max_digits=10, decimal_places=2, min_value=Decimal("0"), max_value=MAX_THRESHOLD, required=False
    )
    firestore_id = serializers.CharField(max_length=64, required=False, allow_null=True)

    def validate_unit(self, v):
        if v not in UNITS:
            raise serializers.ValidationError(f"Use one of: {', '.join(UNITS)}.")
        return v

    def validate_item_name(self, v):
        v = v.strip()
        if not v:
            raise serializers.ValidationError("This field may not be blank.")
        return v

    def validate(self, attrs):
        # A new item never goes above the per-unit limit (50, or 50000 for g and ml).
        if attrs["quantity"] > max_quantity(attrs["unit"]):
            raise serializers.ValidationError({"quantity": [quantity_limit_message(attrs["unit"])]})
        return attrs

    def validate_category_id(self, v):
        if v is not None and not Category.objects.filter(pk=v).exists():
            raise serializers.ValidationError("Unknown category.")
        return v


class ItemUpdateSerializer(serializers.Serializer):
    quantity = serializers.DecimalField(max_digits=10, decimal_places=2, min_value=Decimal("0"), required=False)
    unit = serializers.ChoiceField(choices=UNITS, required=False)
    expiry_date = serializers.DateField(required=False, allow_null=True)
    low_stock_threshold = serializers.DecimalField(
        max_digits=10, decimal_places=2, min_value=Decimal("0"), max_value=MAX_THRESHOLD, required=False
    )


def item_payload(i: GroceryItem) -> dict:
    return {
        "item_id": i.id,
        "item_name": i.item_name,
        "quantity": str(i.quantity),
        "unit": i.unit,
        "category": i.category.category_name if i.category else None,
        "low_stock_threshold": str(i.low_stock_threshold),
        "expiry_date": i.expiry_date.isoformat() if i.expiry_date else None,
    }
