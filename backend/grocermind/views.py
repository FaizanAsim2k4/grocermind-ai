from ai import service
from django.db import connection
from rest_framework.decorators import api_view, authentication_classes, permission_classes, throttle_classes
from rest_framework.permissions import AllowAny
from rest_framework.response import Response


@api_view(["GET"])
@authentication_classes([])
@permission_classes([AllowAny])
@throttle_classes([])
def health(request):
    """Used by the host to check the server is up. No login, no secrets."""
    try:
        with connection.cursor() as cur:
            cur.execute("SELECT 1")
        database = "ok"
    except Exception:
        database = "down"
    body = {
        "status": "ok" if database == "ok" else "degraded",
        "database": database,
        "ai_configured": service.is_configured(),
        "ai_text_provider": service.pick_provider(),
        "ai_vision_provider": service.pick_provider(image=True),
    }
    return Response(body, status=200 if database == "ok" else 503)
