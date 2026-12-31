from decimal import Decimal

from django.db import transaction
from django.utils import timezone
from rest_framework import status
from rest_framework.exceptions import NotFound, PermissionDenied
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from rest_framework.views import APIView

from families.access import group_for_member
from families.models import FamilyGroup, GroupMember
from grocermind.limits import (
    MAX_PANTRY_ITEMS,
    PANTRY_FULL_MESSAGE,
    default_low_stock,
    max_quantity,
    quantity_limit_message,
)
from grocermind.paging import page_bounds
from notifications.services import notify_group

from .models import Category, ConsumptionLog, GroceryItem
from .serializers import (
    CategorySerializer,
    ItemCreateSerializer,
    ItemUpdateSerializer,
    item_payload,
)


def _log(item, user, action, qty):
    if qty <= 0:
        return
    ConsumptionLog.objects.create(
        item=item if action != "removed" else None,
        item_name=item.item_name,
        unit=item.unit,
        group=item.group,
        user=user,
        action_type=action,
        quantity_changed=qty,
    )


def _alert_if_low(item, was_low: bool, decreased: bool):
    """TC-09: tell the household once per item per day."""
    if not item.is_low_stock or (was_low and not decreased):
        return
    from notifications.models import Notification

    today = timezone.localdate()
    if Notification.objects.filter(
        item=item, type="low_stock", created_at__date=today
    ).exists():
        return
    notify_group(
        item.group,
        "low_stock",
        f"{item.item_name} is running low ({item.quantity.normalize():f} {item.unit} left)",
        item=item,
    )


def _item_for_member(user, item_id) -> GroceryItem:
    try:
        item = GroceryItem.objects.select_related("group", "category").get(pk=item_id)
    except GroceryItem.DoesNotExist:
        raise NotFound("Item not found")
    if not GroupMember.objects.filter(group=item.group, user=user).exists():
        raise PermissionDenied("You are not a member of this group")
    return item


class InventoryListView(APIView):
    def get(self, request, group_id):
        group = group_for_member(request.user, group_id)
        offset, limit = page_bounds(request.query_params)
        items = group.items.select_related("category").order_by("-created_at", "-id")
        total = items.count()
        response = Response([item_payload(i) for i in items[offset : offset + limit]])
        response["X-Total-Count"] = str(total)
        return response


class InventoryAddView(APIView):
    def post(self, request):
        s = ItemCreateSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        d = s.validated_data
        group = group_for_member(request.user, d["group_id"])
        with transaction.atomic():
            # Lock the household row so two members adding at once cannot both take the last slot.
            FamilyGroup.objects.select_for_update().get(pk=group.pk)
            # A pantry that is already over the limit keeps its items; it just cannot add more.
            if group.items.count() >= MAX_PANTRY_ITEMS:
                return Response(
                    {"error": PANTRY_FULL_MESSAGE, "code": "pantry_full"},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            item = GroceryItem.objects.create(
                group=group,
                category_id=d.get("category_id"),
                item_name=d["item_name"],
                quantity=d["quantity"],
                unit=d["unit"],
                expiry_date=d.get("expiry_date"),
                low_stock_threshold=d.get("low_stock_threshold", Decimal(str(default_low_stock(d["unit"])))),
                added_by=request.user,
                firestore_id=d.get("firestore_id"),
            )
            _log(item, request.user, "added", item.quantity)
        _alert_if_low(item, was_low=False, decreased=False)
        return Response(
            {"item_id": item.id, "item_name": item.item_name},
            status=status.HTTP_201_CREATED,
        )


class InventoryItemView(APIView):
    def put(self, request, item_id):
        item = _item_for_member(request.user, item_id)
        s = ItemUpdateSerializer(data=request.data, partial=True)
        s.is_valid(raise_exception=True)
        d = s.validated_data
        # Raising a quantity above the limit is refused; lowering an old, too-big one is fine.
        new_unit = d.get("unit", item.unit)
        new_qty = d.get("quantity", item.quantity)
        allowed = max(max_quantity(new_unit), item.quantity if new_unit == item.unit else 0)
        if new_qty > allowed:
            return Response(
                {"error": quantity_limit_message(new_unit), "code": "quantity_limit"},
                status=status.HTTP_400_BAD_REQUEST,
            )
        was_low = item.is_low_stock
        old_qty = item.quantity
        for field in ("quantity", "unit", "expiry_date", "low_stock_threshold"):
            if field in d:
                setattr(item, field, d[field])
        with transaction.atomic():
            item.save()
            diff = item.quantity - old_qty
            if diff < 0:
                _log(item, request.user, "consumed", -diff)  # TC-07
            elif diff > 0:
                _log(item, request.user, "added", diff)
        _alert_if_low(item, was_low=was_low, decreased=diff < 0)
        return Response({"item_id": item.id, **{k: str(v) if isinstance(v, Decimal) else (v.isoformat() if hasattr(v, "isoformat") else v) for k, v in d.items()}})

    def delete(self, request, item_id):
        item = _item_for_member(request.user, item_id)
        with transaction.atomic():
            _log(item, request.user, "removed", item.quantity)
            item.delete()
        return Response({"message": "Item deleted"})


class InventoryRouteView(APIView):
    """/api/inventory/{id}: GET lists a group's items, PUT and DELETE change one
    item (the same path shape the Phase 2 API table specifies)."""

    def get(self, request, pk):
        return InventoryListView().get(request, group_id=pk)

    def put(self, request, pk):
        return InventoryItemView().put(request, item_id=pk)

    def delete(self, request, pk):
        return InventoryItemView().delete(request, item_id=pk)


class LowStockView(APIView):
    def get(self, request, group_id):
        group = group_for_member(request.user, group_id)
        offset, limit = page_bounds(request.query_params)
        low = [i for i in group.items.order_by("id") if i.is_low_stock]
        response = Response(
            [
                {
                    "item_id": i.id,
                    "item_name": i.item_name,
                    "quantity": str(i.quantity),
                    "threshold": str(i.low_stock_threshold),
                }
                for i in low[offset : offset + limit]
            ]
        )
        response["X-Total-Count"] = str(len(low))
        return response


class CategoryListView(APIView):
    permission_classes = [AllowAny]
    authentication_classes = []

    def get(self, request):
        return Response(
            [
                {"category_id": c.id, "category_name": c.category_name, "icon_url": c.icon_url}
                for c in Category.objects.order_by("category_name")
            ]
        )


class CategoryAddView(APIView):
    def post(self, request):
        s = CategorySerializer(data=request.data)
        if not s.is_valid():
            if "category_name" in s.errors and any(
                getattr(e, "code", "") == "unique" for e in s.errors["category_name"]
            ):
                return Response({"error": "Already exists"}, status=status.HTTP_400_BAD_REQUEST)
            s.is_valid(raise_exception=True)
        c = s.save()
        return Response(
            {"category_id": c.id, "category_name": c.category_name},
            status=status.HTTP_201_CREATED,
        )
