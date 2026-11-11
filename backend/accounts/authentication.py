from rest_framework.authentication import BaseAuthentication, get_authorization_header
from rest_framework.exceptions import AuthenticationFailed

from . import firebase
from .models import User


def user_from_claims(claims: dict) -> User:
    uid = claims.get("user_id") or claims.get("sub")
    if not uid:
        raise AuthenticationFailed("Invalid token")
    email = claims.get("email", "") or ""
    name = claims.get("name", "") or (email.split("@")[0] if email else "")
    user, created = User.objects.get_or_create(
        firebase_uid=uid,
        defaults={"username": uid, "email": email, "full_name": name},
    )
    if not created:
        changed = False
        if email and user.email != email:
            user.email, changed = email, True
        if name and not user.full_name:
            user.full_name, changed = name, True
        if changed:
            user.save(update_fields=["email", "full_name"])
    return user


class FirebaseAuthentication(BaseAuthentication):
    """Authorization: Bearer <Firebase ID token>."""

    def authenticate(self, request):
        parts = get_authorization_header(request).split()
        if not parts or parts[0].lower() != b"bearer":
            return None
        if len(parts) != 2:
            raise AuthenticationFailed("Invalid Authorization header")
        try:
            claims = firebase.verify_token(parts[1].decode())
        except Exception:
            raise AuthenticationFailed("Invalid or expired token")
        return (user_from_claims(claims), claims)

    def authenticate_header(self, request):
        return "Bearer"
