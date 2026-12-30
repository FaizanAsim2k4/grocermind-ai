import json
import logging
import time

from django.conf import settings

logger = logging.getLogger("grocermind.request")


class RequestLogMiddleware:
    """One JSON log line per request and a Server-Timing header.

    The line holds only: method, path (no query string, which could carry names or dates),
    status and duration in ms. No headers, tokens, bodies, names, emails or addresses. Every
    route with a path parameter uses a whole number (a group or item id), so no secret can be
    part of a matched path; a path that matches no route (scanner traffic) is logged as
    "<unmatched>" so junk cannot enter the log or multiply the endpoint list.

    A view exception does not reach this code as an exception: Django turns it into a 500
    response inside the layer below, so it is logged once, with status 500.
    """

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        started = time.perf_counter()
        response = self.get_response(request)
        ms = (time.perf_counter() - started) * 1000
        if getattr(settings, "REQUEST_LOG", True):
            matched = getattr(request, "resolver_match", None) is not None
            line = {
                "kind": "req",
                "method": request.method,
                "path": request.path if matched else "<unmatched>",
                "status": response.status_code,
                "ms": round(ms, 1),
            }
            logger.info(json.dumps(line, separators=(",", ":")))
        response["Server-Timing"] = f"app;dur={ms:.1f}"
        return response
