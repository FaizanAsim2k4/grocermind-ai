from django.conf import settings
from google.auth.transport import requests as google_requests
from google.oauth2 import id_token

_request = google_requests.Request()


def verify_token(token: str) -> dict:
    """Checks a Firebase ID token (signature, expiry, project) and returns its
    claims. Raises ValueError if the token is not valid. Tests replace this."""
    return id_token.verify_firebase_token(
        token, _request, audience=settings.FIREBASE_PROJECT_ID
    )
