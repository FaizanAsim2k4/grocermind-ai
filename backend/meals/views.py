from datetime import date, timedelta

from django.utils import timezone
from rest_framework.exceptions import NotFound, ValidationError
from rest_framework.response import Response
from rest_framework.views import APIView

from ai.throttles import AI_THROTTLES
from families.access import group_for_member

from . import planner
from .models import MealPlan


def _payload(plan):
    return {
        "plan_id": plan.id,
        "plan_start_date": plan.plan_start_date.isoformat(),
        "plan_end_date": plan.plan_end_date.isoformat(),
        "plan_data": plan.plan_data,
    }


class MealGenerateView(APIView):
    throttle_classes = AI_THROTTLES

    def post(self, request):
        try:
            group_id = int(request.data.get("group_id"))
        except (TypeError, ValueError):
            raise ValidationError({"group_id": ["This field is required."]})
        group = group_for_member(request.user, group_id)

        today = timezone.localdate()
        raw_start = request.data.get("start_date")
        try:
            start = date.fromisoformat(raw_start) if raw_start else today
        except (TypeError, ValueError):
            raise ValidationError({"start_date": ["Use YYYY-MM-DD."]})
        try:
            guests = int(request.data.get("guests", 0))
        except (TypeError, ValueError):
            raise ValidationError({"guests": ["Must be a whole number."]})
        if not 0 <= guests <= 50:
            raise ValidationError({"guests": ["Must be between 0 and 50."]})
        preferences = str(request.data.get("preferences", "")).strip()[:200]

        items = planner.usable_items(group.items.filter(quantity__gt=0))
        if not items:  # TC-17
            return Response({"error": "Insufficient inventory for meal planning"}, status=400)

        data = planner.generate(items, group.members.count() + guests, preferences, today, start)
        plan = MealPlan.objects.create(
            group=group,
            generated_by=request.user,
            plan_start_date=start,
            plan_end_date=start + timedelta(days=6),
            plan_data=data,
        )
        return Response(_payload(plan), status=201)


class MealLatestView(APIView):
    def get(self, request, group_id):
        group = group_for_member(request.user, group_id)
        plan = group.meal_plans.first()
        if plan is None:
            raise NotFound("No meal plan yet")
        return Response(_payload(plan))
