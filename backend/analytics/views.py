from datetime import date, datetime

from django.db.models import Count, Sum
from rest_framework.exceptions import ValidationError
from rest_framework.response import Response
from rest_framework.views import APIView

from families.access import group_for_member
from inventory.models import ConsumptionLog


def _month(value):
    if not value:
        t = date.today()
        return t.year, t.month
    try:
        d = datetime.strptime(value, "%Y-%m")
    except ValueError:
        raise ValidationError({"month": ["Use YYYY-MM."]})
    return d.year, d.month


class SummaryView(APIView):
    def get(self, request, group_id):
        group = group_for_member(request.user, group_id)
        year, month = _month(request.query_params.get("month"))
        used = ConsumptionLog.objects.filter(
            group=group, action_type="consumed", log_date__year=year, log_date__month=month
        )
        # Quantities in different units are not added together, so the totals
        # are per item and unit, and the ranking uses how often it was used.
        top = (
            used.values("item_name", "unit")
            .annotate(times_used=Count("id"), total=Sum("quantity_changed"))
            .order_by("-times_used", "-total")[:5]
        )
        trend = used.values("log_date").annotate(uses=Count("id")).order_by("log_date")
        return Response(
            {
                "month": f"{year:04d}-{month:02d}",
                "total_items_consumed": used.count(),
                "top_items": [
                    {
                        "item_name": t["item_name"],
                        "unit": t["unit"],
                        "times_used": t["times_used"],
                        "total_quantity": str(t["total"]),
                    }
                    for t in top
                ],
                "monthly_trend": [
                    {"date": t["log_date"].isoformat(), "uses": t["uses"]} for t in trend
                ],
            }
        )


class LogsView(APIView):
    def get(self, request, group_id):
        group = group_for_member(request.user, group_id)
        qs = ConsumptionLog.objects.filter(group=group)
        p = request.query_params
        if p.get("item_id"):
            try:
                qs = qs.filter(item_id=int(p["item_id"]))
            except ValueError:
                raise ValidationError({"item_id": ["Must be a whole number."]})
        try:
            if p.get("start"):
                qs = qs.filter(log_date__gte=date.fromisoformat(p["start"]))
            if p.get("end"):
                qs = qs.filter(log_date__lte=date.fromisoformat(p["end"]))
        except ValueError:
            raise ValidationError({"detail": ["Dates must be YYYY-MM-DD."]})
        return Response(
            [
                {
                    "log_id": l.id,
                    "item_name": l.item_name,
                    "action_type": l.action_type,
                    "quantity_changed": str(l.quantity_changed),
                    "log_date": l.log_date.isoformat(),
                }
                for l in qs.order_by("-created_at")[:500]
            ]
        )
