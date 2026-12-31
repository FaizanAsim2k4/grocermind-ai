import json

from rest_framework.exceptions import ValidationError
from rest_framework.response import Response
from rest_framework.views import APIView

from ai.throttles import AI_THROTTLES
from families.access import group_for_member
from inventory.models import Category

from . import receipt
from .models import InvoiceScan


class ScanView(APIView):
    throttle_classes = AI_THROTTLES

    def post(self, request):
        try:
            group_id = int(request.data.get("group_id"))
        except (TypeError, ValueError):
            raise ValidationError({"group_id": ["This field is required."]})
        group = group_for_member(request.user, group_id)
        upload = request.FILES.get("image_file")
        if upload is None:
            raise ValidationError({"image_file": ["This field is required."]})

        b64 = receipt.prepare_image(upload)
        categories = list(Category.objects.values_list("category_name", flat=True)) or ["Other"]
        try:
            items = receipt.read_receipt(b64, categories)
        except receipt.NotAGroceryReceipt:
            InvoiceScan.objects.create(group=group, user=request.user, status="failed")
            return Response(
                {"error": receipt.NOT_GROCERY_MESSAGE, "code": receipt.NOT_GROCERY_CODE}, status=422
            )

        if not items:  # TC-13
            InvoiceScan.objects.create(group=group, user=request.user, status="failed")
            return Response(
                {"error": "OCR Failed - please upload a clearer image"}, status=422
            )
        scan = InvoiceScan.objects.create(
            group=group,
            user=request.user,
            extracted_text=json.dumps(items),
            items_extracted=len(items),
            status="success",
        )
        return Response({"scan_id": scan.id, "items_extracted": len(items), "items": items})


class ScanHistoryView(APIView):
    def get(self, request, group_id):
        group = group_for_member(request.user, group_id)
        return Response(
            [
                {
                    "scan_id": s.id,
                    "items_extracted": s.items_extracted,
                    "status": s.status,
                    "created_at": s.created_at.isoformat(),
                }
                for s in group.scans.all()[:50]
            ]
        )
