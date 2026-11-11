from rest_framework.views import exception_handler


def api_exception_handler(exc, context):
    """Every error is JSON shaped like {"error": "..."} (plus "details")."""
    response = exception_handler(exc, context)
    if response is None:
        return None
    data = response.data
    if isinstance(data, dict) and set(data) == {"detail"}:
        response.data = {"error": str(data["detail"])}
    else:
        response.data = {"error": "Validation error", "details": data}
    return response
