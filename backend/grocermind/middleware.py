from django.conf import settings
from django.http import JsonResponse


class BodyLimitMiddleware:
    """Answers 413 for a request whose declared size is too big, before anything reads it.

    Uploads (multipart) may be a little over the 6 MB photo limit; JSON snapshots from the app
    are far smaller. The limits are in settings.py.
    """

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        # Only the declared length is checked. A request without Content-Length (chunked) is read
        # by Django as an empty body, so it cannot carry a large payload.
        try:
            length = int(request.META.get("CONTENT_LENGTH") or 0)
        except ValueError:
            return JsonResponse({"error": "Invalid Content-Length."}, status=400)
        if length < 0:
            return JsonResponse({"error": "Invalid Content-Length."}, status=400)
        if length > 0:
            kind = request.META.get("CONTENT_TYPE", "").lower()
            limit = settings.MAX_UPLOAD_REQUEST_BYTES if kind.startswith("multipart/") else settings.MAX_JSON_REQUEST_BYTES
            if length > limit:
                return JsonResponse({"error": "Request is too large."}, status=413)
        return self.get_response(request)
