"""Stateless AI endpoints for the mobile app.

The app keeps its live data in Firestore, so these endpoints take a snapshot in
the request, compute an answer and store nothing. That also means a user can
only ever see the results for data they sent themselves.
"""
from datetime import date, datetime, timedelta, timezone as dt_tz
from types import SimpleNamespace

from django.utils import timezone
from rest_framework.exceptions import ValidationError
from rest_framework.response import Response
from rest_framework.views import APIView

from grocermind.limits import COOKED_CATEGORY
from meals import planner
from ocr import receipt
from predictions import engine
from predictions.views import _explain, _template

from .throttles import AI_THROTTLES

MAX_EVENTS = 5000
MAX_ITEMS = 500
APP_CATEGORIES = [
    "Dairy", "Produce", "Meat and fish", "Bakery", "Pantry", "Beverages", "Snacks", "Household",
    COOKED_CATEGORY, "Other",
]


def _number(v):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def _int_field(data, key, default, low, high):
    try:
        value = int(data.get(key, default))
    except (TypeError, ValueError):
        raise ValidationError({key: ["Must be a whole number."]})
    if not low <= value <= high:
        raise ValidationError({key: [f"Must be between {low} and {high}."]})
    return value


def _rows(data, key, limit):
    rows = data.get(key, [])
    if not isinstance(rows, list):
        raise ValidationError({key: ["Must be a list."]})
    if len(rows) > limit:
        raise ValidationError({key: [f"Too many rows (max {limit})."]})
    return [r for r in rows if isinstance(r, dict)]


def _when(value):
    """Epoch milliseconds or an ISO string -> aware datetime, else None."""
    try:
        if _number(value) is not None:
            return datetime.fromtimestamp(value / 1000, tz=dt_tz.utc)
        if isinstance(value, str):
            d = datetime.fromisoformat(value.replace("Z", "+00:00"))
            return d if d.tzinfo else d.replace(tzinfo=dt_tz.utc)
    except (ValueError, OverflowError, OSError):
        pass
    return None


def _is_cooked(row):
    return str(row.get("category", "")).strip().lower() in ("cooked food", "cooked")


def _inventory(data, skip_cooked=False):
    """Rows of the pantry snapshot as (name, quantity, unit, expires_in_days). A row the app marks as
    cooked food is left out when [skip_cooked] (a cooked dish is not an ingredient)."""
    out = []
    for r in _rows(data, "inventory", MAX_ITEMS):
        if skip_cooked and _is_cooked(r):
            continue
        name = str(r.get("name", "")).strip()[:150]
        qty = _number(r.get("quantity"))
        if name and qty is not None and 0 <= qty < 1_000_000:
            out.append((name, float(qty), str(r.get("unit", ""))[:30], _number(r.get("expires_in_days"))))
    return out


class ForecastView(APIView):
    """POST /api/ai/predictions - weekly forecast from the app's own history."""

    throttle_classes = AI_THROTTLES

    def post(self, request):
        data = request.data
        guests = _int_field(data, "guests", 0, 0, 50)
        size = _int_field(data, "household_size", 1, 1, 50)
        now = timezone.now()
        cutoff = now - timedelta(days=engine.MAX_WEEKS * 7)

        events = []
        for r in _rows(data, "events", MAX_EVENTS):
            name = str(r.get("name", "")).strip()[:150]
            qty, at = _number(r.get("quantity")), _when(r.get("at"))
            if name and qty and 0 < qty < 1_000_000 and at and cutoff <= at <= now + timedelta(days=1):
                events.append(engine.Event(name, str(r.get("unit", ""))[:30], float(qty), at))
        # Current stock per item with its unit, so 500 g in the pantry is compared with a forecast in kg.
        stock = {}
        for n, q, u, _e in _inventory(data):
            stock.setdefault(engine.name_key(n), []).append((q, u))

        try:
            forecasts = engine.predict(events, stock, now=now, guests=guests, household_size=size)
        except engine.InsufficientData as exc:
            return Response({"error": "Not enough data to generate predictions", "reason": str(exc)}, status=422)

        texts = _explain(forecasts) if data.get("explain", True) else {f.name: _template(f) for f in forecasts}
        return Response(
            {
                "model_version": engine.MODEL_VERSION,
                "predictions": [
                    {
                        "item_name": f.name,
                        "unit": f.unit,
                        "weekly_forecast": f.weekly_forecast,
                        "current_quantity": f.current_quantity,
                        "to_buy": f.to_buy,
                        "confidence": f.confidence,
                        "days_left": f.days_left,
                        "event_count": f.event_count,
                        "explanation": texts[f.name],
                    }
                    for f in forecasts
                ],
            }
        )


class MealPlanView(APIView):
    """POST /api/ai/meal-plan - 7-day plan from the app's own pantry."""

    throttle_classes = AI_THROTTLES

    def post(self, request):
        data = request.data
        guests = _int_field(data, "guests", 0, 0, 50)
        size = _int_field(data, "household_size", 1, 1, 50)
        today = timezone.localdate()
        raw_start = data.get("start_date")
        try:
            start = date.fromisoformat(raw_start) if raw_start else today
        except (TypeError, ValueError):
            raise ValidationError({"start_date": ["Use YYYY-MM-DD."]})
        preferences = str(data.get("preferences", "")).strip()[:200]

        items = [
            SimpleNamespace(
                item_name=n, quantity=q, unit=u,
                expiry_date=(today + timedelta(days=int(e))) if e is not None and abs(e) < 36500 else None,
            )
            for n, q, u, e in _inventory(data, skip_cooked=True)
            if q > 0
        ]
        items = planner.usable_items(items)  # cooked dishes are not ingredients
        if not items:  # TC-17
            return Response({"error": "Insufficient inventory for meal planning"}, status=400)

        plan = planner.generate(items, size + guests, preferences, today, start)
        return Response(
            {
                "plan_start_date": start.isoformat(),
                "plan_end_date": (start + timedelta(days=6)).isoformat(),
                "plan_data": plan,
            }
        )


class ReceiptView(APIView):
    """POST /api/ai/receipt - multipart image_file; returns items to review."""

    throttle_classes = AI_THROTTLES

    def post(self, request):
        upload = request.FILES.get("image_file")
        if upload is None:
            raise ValidationError({"image_file": ["This field is required."]})
        try:
            items = receipt.read_receipt(receipt.prepare_image(upload), APP_CATEGORIES)
        except receipt.NotAGroceryReceipt:
            return Response({"error": receipt.NOT_GROCERY_MESSAGE, "code": receipt.NOT_GROCERY_CODE}, status=422)
        if not items:  # TC-13
            return Response({"error": "OCR Failed - please upload a clearer image"}, status=422)
        return Response({"items_extracted": len(items), "items": items})
