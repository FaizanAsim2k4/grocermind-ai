from unittest import mock

from django.test import TestCase
from rest_framework.test import APIClient

from accounts.models import User


def client_for(uid, email=None, name=None):
    """An API client whose Firebase token check is faked."""
    c = APIClient()
    c.credentials(HTTP_AUTHORIZATION=f"Bearer token-{uid}")
    return c


class FakeFirebase:
    """Token 'token-<uid>' is valid and belongs to <uid>."""

    def __enter__(self):
        def fake(token):
            if not token.startswith("token-"):
                raise ValueError("bad token")
            uid = token[len("token-"):]
            return {"user_id": uid, "email": f"{uid}@example.com", "name": uid.title()}

        self.p = mock.patch("accounts.firebase.verify_token", side_effect=fake)
        self.p.start()
        return self

    def __exit__(self, *a):
        self.p.stop()


class ApiTestCase(TestCase):
    def setUp(self):
        from django.core.cache import cache

        cache.clear()  # AI rate limits live in the cache
        self.fb = FakeFirebase().__enter__()
        self.addCleanup(self.fb.__exit__)

    def login(self, uid):
        c = client_for(uid)
        c.post("/api/auth/session")  # creates the user
        return c


class AuthTests(ApiTestCase):
    def test_tc05_no_token_is_401(self):
        r = APIClient().get("/api/inventory/1")
        self.assertEqual(r.status_code, 401)

    def test_bad_token_is_401(self):
        c = APIClient()
        c.credentials(HTTP_AUTHORIZATION="Bearer nonsense")
        self.assertEqual(c.post("/api/auth/session").status_code, 401)

    def test_tc03_valid_token_creates_profile(self):
        r = client_for("alice").post("/api/auth/session")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["email"], "alice@example.com")
        self.assertEqual(r.json()["full_name"], "Alice")
        self.assertEqual(User.objects.count(), 1)

    def test_same_user_is_not_duplicated(self):
        c = client_for("alice")
        c.post("/api/auth/session")
        c.post("/api/auth/session")
        self.assertEqual(User.objects.count(), 1)

    def test_update_profile(self):
        c = client_for("alice")
        r = c.patch("/api/auth/session", {"full_name": "Alice A", "phone_number": "0300"}, format="json")
        self.assertEqual(r.json()["full_name"], "Alice A")
