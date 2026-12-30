"""Security and performance checks: query counts, SQL injection, paging, production settings,
request limits, per-IP throttle, upload checks and AI call limits."""
import io
import os
import subprocess
import sys
from unittest import mock

from django.core.files.uploadedfile import SimpleUploadedFile
from django.db import connection
from django.test import Client, SimpleTestCase, TestCase, override_settings
from django.test.utils import CaptureQueriesContext
from PIL import Image

from accounts.models import User
from accounts.tests import ApiTestCase
from families.models import FamilyGroup, GroupMember
from inventory.models import Category, ConsumptionLog, GroceryItem
from notifications.models import Notification
from ocr import receipt

KEYS_OFF = dict(ANTHROPIC_API_KEY="", GROQ_API_KEY="", GEMINI_API_KEY="")
EVIL = "'; DROP TABLE inventory_groceryitem;--"


def query_count(call):
    with CaptureQueriesContext(connection) as ctx:
        response = call()
    return len(ctx), response


class QueryCountTests(ApiTestCase):
    """The number of queries must not grow with the number of rows (no N+1)."""

    def setUp(self):
        super().setUp()
        self.alice = self.login("alice")
        self.gid = self.alice.post("/api/groups/create", {"group_name": "Home"}, format="json").json()["group_id"]
        self.group = FamilyGroup.objects.get(pk=self.gid)
        self.cat = Category.objects.get_or_create(category_name="Dairy")[0]

    def grow(self, n):
        """Adds n items, n members and n logs/notifications."""
        for i in range(n):
            item = GroceryItem.objects.create(
                group=self.group, category=self.cat, item_name=f"Item {i}", quantity=1,
                unit="pcs", low_stock_threshold=5, added_by=User.objects.get(firebase_uid="alice"),
            )
            ConsumptionLog.objects.create(
                item=item, item_name=item.item_name, unit="pcs", group=self.group,
                user=User.objects.get(firebase_uid="alice"), action_type="consumed", quantity_changed=1,
            )
            self.serial = getattr(self, "serial", 0) + 1
            u = User.objects.create(username=f"m{self.serial}", firebase_uid=f"m{self.serial}", email=f"m{self.serial}@x.com")
            GroupMember.objects.create(group=self.group, user=u)
            Notification.objects.create(user=User.objects.get(firebase_uid="alice"), group=self.group, type="low_stock", message="m")

    def assert_flat(self, url):
        self.grow(2)
        few, r = query_count(lambda: self.alice.get(url))
        self.assertEqual(r.status_code, 200, url)
        self.grow(15)
        many, r = query_count(lambda: self.alice.get(url))
        self.assertEqual(r.status_code, 200, url)
        self.assertEqual(few, many, f"{url}: {few} queries with few rows, {many} with many")
        return many

    def test_inventory_list(self):
        self.assertLessEqual(self.assert_flat(f"/api/inventory/{self.gid}"), 6)

    def test_low_stock(self):
        self.assertLessEqual(self.assert_flat(f"/api/inventory/{self.gid}/low-stock"), 6)

    def test_group_detail_and_members(self):
        self.assertLessEqual(self.assert_flat(f"/api/groups/{self.gid}"), 6)
        self.assertLessEqual(self.assert_flat(f"/api/groups/{self.gid}/members"), 6)

    def test_analytics(self):
        self.assertLessEqual(self.assert_flat(f"/api/analytics/{self.gid}/summary"), 8)
        self.assertLessEqual(self.assert_flat(f"/api/analytics/{self.gid}/logs"), 6)

    def test_notifications(self):
        uid = User.objects.get(firebase_uid="alice").id
        self.assertLessEqual(self.assert_flat(f"/api/notifications/{uid}"), 5)

    def test_adding_an_item_notifies_everyone_in_one_insert(self):
        self.grow(10)  # 11 members
        item = GroceryItem.objects.first()
        count, r = query_count(
            lambda: self.alice.put(f"/api/inventory/{item.id}", {"quantity": "0.5"}, format="json")
        )
        self.assertEqual(r.status_code, 200)
        self.assertLessEqual(count, 14)  # fixed work; does not depend on the 11 members


class SqlInjectionTests(ApiTestCase):
    def setUp(self):
        super().setUp()
        self.alice = self.login("alice")
        self.gid = self.alice.post("/api/groups/create", {"group_name": "Home"}, format="json").json()["group_id"]

    def test_code_has_no_raw_sql_except_the_health_check(self):
        """A guard: new raw SQL has to be looked at by a person."""
        root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        hits = []
        for folder, dirs, files in os.walk(root):
            dirs[:] = [d for d in dirs if d not in (".venv", "venv", "__pycache__", "migrations")]
            for name in files:
                if name.endswith(".py") and not name.startswith("test") and name != "tests.py":
                    text = open(os.path.join(folder, name), encoding="utf-8").read()
                    for marker in (".raw(", ".extra(", "RawSQL(", "cursor.execute(", "cur.execute("):
                        if marker in text:
                            hits.append((name, marker))
        self.assertEqual(hits, [("views.py", "cur.execute(")])  # SELECT 1 in /api/health

    def test_filters_treat_the_text_as_data(self):
        base = f"/api/analytics/{self.gid}/logs"
        for qs in (f"?item_id={EVIL}", f"?start={EVIL}", f"?end={EVIL}"):
            self.assertEqual(self.alice.get(base + qs).status_code, 400, qs)
        r = self.alice.get(f"/api/analytics/{self.gid}/summary?month={EVIL}")
        self.assertEqual(r.status_code, 400)

    def test_invite_code_with_sql_is_just_an_unknown_code(self):
        r = self.alice.post("/api/groups/join", {"invite_code": EVIL}, format="json")
        self.assertEqual(r.status_code, 404)

    def test_names_with_sql_are_stored_as_text_and_the_table_survives(self):
        r = self.alice.post(
            "/api/inventory/add",
            {"group_id": self.gid, "item_name": EVIL, "quantity": "1", "unit": "pcs"},
            format="json",
        )
        self.assertEqual(r.status_code, 201)
        r = self.alice.post("/api/groups/create", {"group_name": EVIL}, format="json")
        self.assertEqual(r.status_code, 201)
        self.assertEqual(GroceryItem.objects.get().item_name, EVIL)
        names = [i["item_name"] for i in self.alice.get(f"/api/inventory/{self.gid}").json()]
        self.assertEqual(names, [EVIL])

    def test_ai_endpoints_with_sql_text(self):
        with override_settings(**KEYS_OFF):
            r = self.alice.post(
                "/api/ai/meal-plan",
                {"inventory": [{"name": EVIL, "quantity": 1, "unit": "pcs"}], "preferences": EVIL},
                format="json",
            )
        self.assertIn(r.status_code, (200, 400, 503))
        self.assertTrue(GroceryItem.objects.count() == 0 and User.objects.count() == 1)


class PagingTests(ApiTestCase):
    def setUp(self):
        super().setUp()
        self.alice = self.login("alice")
        self.gid = self.alice.post("/api/groups/create", {"group_name": "Home"}, format="json").json()["group_id"]
        group = FamilyGroup.objects.get(pk=self.gid)
        user = User.objects.get(firebase_uid="alice")
        GroceryItem.objects.bulk_create(
            [GroceryItem(group=group, item_name=f"I{i:03}", quantity=0, unit="pcs", low_stock_threshold=1, added_by=user)
             for i in range(30)]
        )

    def test_default_returns_a_plain_list_with_the_total(self):
        r = self.alice.get(f"/api/inventory/{self.gid}")
        self.assertEqual(len(r.json()), 30)
        self.assertEqual(r["X-Total-Count"], "30")

    def test_limit_and_offset(self):
        r = self.alice.get(f"/api/inventory/{self.gid}?limit=10&offset=25")
        self.assertEqual(len(r.json()), 5)
        self.assertEqual(r["X-Total-Count"], "30")
        first = self.alice.get(f"/api/inventory/{self.gid}?limit=10").json()
        second = self.alice.get(f"/api/inventory/{self.gid}?limit=10&offset=10").json()
        self.assertFalse({i["item_id"] for i in first} & {i["item_id"] for i in second})

    def test_low_stock_is_paged_too(self):
        r = self.alice.get(f"/api/inventory/{self.gid}/low-stock?limit=7")
        self.assertEqual(len(r.json()), 7)
        self.assertEqual(r["X-Total-Count"], "30")
        a = self.alice.get(f"/api/inventory/{self.gid}/low-stock?limit=15").json()
        b = self.alice.get(f"/api/inventory/{self.gid}/low-stock?limit=15&offset=15").json()
        self.assertEqual(len({i["item_id"] for i in a + b}), 30)  # stable pages: no repeats, no gaps

    def test_bad_values_are_400(self):
        for qs in ("limit=0", "limit=501", "limit=abc", "offset=-1", f"limit={EVIL}"):
            self.assertEqual(self.alice.get(f"/api/inventory/{self.gid}?{qs}").status_code, 400, qs)


class RequestLimitTests(ApiTestCase):
    def setUp(self):
        super().setUp()
        self.alice = self.login("alice")

    def test_huge_json_body_is_413_before_it_is_read(self):
        r = self.alice.generic("POST", "/api/ai/predictions", b"{}", content_type="application/json", CONTENT_LENGTH="9999999")
        self.assertEqual(r.status_code, 413)
        self.assertIn("error", r.json())

    def test_huge_upload_is_413(self):
        r = self.alice.generic(
            "POST", "/api/ai/receipt", b"x", content_type="multipart/form-data; boundary=b", CONTENT_LENGTH=str(20 * 1024 * 1024)
        )
        self.assertEqual(r.status_code, 413)

    def test_a_normal_request_still_works(self):
        with override_settings(**KEYS_OFF):
            r = self.alice.post("/api/ai/predictions", {"events": []}, format="json")
        self.assertEqual(r.status_code, 422)

    def test_bad_content_length_is_400(self):
        r = Client().generic("POST", "/api/ai/predictions", b"{}", content_type="application/json", CONTENT_LENGTH="abc")
        self.assertEqual(r.status_code, 400)
        r = Client().generic("POST", "/api/ai/predictions", b"{}", content_type="application/json", CONTENT_LENGTH="-5")
        self.assertEqual(r.status_code, 400)

    def test_multipart_check_ignores_letter_case(self):
        r = self.alice.generic(
            "POST", "/api/ai/receipt", b"x", content_type="Multipart/Form-Data; boundary=b", CONTENT_LENGTH=str(20 * 1024 * 1024)
        )
        self.assertEqual(r.status_code, 413)

    def test_responses_are_gzipped_when_the_client_accepts_it(self):
        gid = self.alice.post("/api/groups/create", {"group_name": "Home"}, format="json").json()["group_id"]
        group = FamilyGroup.objects.get(pk=gid)
        user = User.objects.get(firebase_uid="alice")
        GroceryItem.objects.bulk_create(
            [GroceryItem(group=group, item_name=f"Item number {i}", quantity=1, unit="pcs", low_stock_threshold=1, added_by=user)
             for i in range(40)]
        )
        r = self.alice.get(f"/api/inventory/{gid}", HTTP_ACCEPT_ENCODING="gzip")
        self.assertEqual(r["Content-Encoding"], "gzip")
        plain = self.alice.get(f"/api/inventory/{gid}")
        self.assertNotIn("Content-Encoding", plain)

    def test_clickjacking_and_sniffing_headers(self):
        r = Client().get("/api/health")
        self.assertEqual(r["X-Frame-Options"], "DENY")
        self.assertEqual(r["X-Content-Type-Options"], "nosniff")


class IpThrottleTests(ApiTestCase):
    def test_one_address_is_limited_even_with_different_accounts(self):
        from ai.throttles import AIIPThrottle

        with override_settings(**KEYS_OFF), mock.patch.object(AIIPThrottle, "get_rate", return_value="3/hour"):
            codes = []
            for user in ("a", "b", "c", "d"):
                c = self.login(user)
                codes.append(c.post("/api/ai/predictions", {"events": []}, format="json").status_code)
        self.assertEqual(codes, [422, 422, 422, 429])

    def test_a_forged_forwarded_for_header_does_not_dodge_the_limit(self):
        """Railway's edge appends the real client address at the end; the client controls only
        what comes before it. With NUM_PROXIES=1 DRF must use that last entry."""
        from django.conf import settings

        from ai.throttles import AIIPThrottle

        rest = {**settings.REST_FRAMEWORK, "NUM_PROXIES": 1}
        with override_settings(REST_FRAMEWORK=rest, **KEYS_OFF), mock.patch.object(AIIPThrottle, "get_rate", return_value="2/hour"):
            codes = []
            for i, forged in enumerate(("1.1.1.1", "2.2.2.2", "3.3.3.3")):
                c = self.login(f"user{i}")
                r = c.post("/api/ai/predictions", {"events": []}, format="json", HTTP_X_FORWARDED_FOR=f"{forged}, 9.9.9.9")
                codes.append(r.status_code)
            other = self.login("elsewhere").post(
                "/api/ai/predictions", {"events": []}, format="json", HTTP_X_FORWARDED_FOR="1.1.1.1, 8.8.8.8"
            )
        self.assertEqual(codes, [422, 422, 429])
        self.assertEqual(other.status_code, 422)  # a different real address has its own allowance

    def test_throttle_reply_is_json_with_a_message(self):
        from ai.throttles import AIIPThrottle

        c = self.login("a")
        with override_settings(**KEYS_OFF), mock.patch.object(AIIPThrottle, "get_rate", return_value="1/hour"):
            c.post("/api/ai/predictions", {"events": []}, format="json")
            r = c.post("/api/ai/predictions", {"events": []}, format="json")
        self.assertEqual(r.status_code, 429)
        self.assertIn("error", r.json())

    def test_all_ai_endpoints_use_the_throttles(self):
        from ai.throttles import AI_THROTTLES, AIIPThrottle
        from ai.views import ForecastView, MealPlanView, ReceiptView
        from meals.views import MealGenerateView
        from ocr.views import ScanView
        from predictions.views import GeneratePredictionsView

        for view in (ForecastView, MealPlanView, ReceiptView, MealGenerateView, ScanView, GeneratePredictionsView):
            self.assertEqual(view.throttle_classes, AI_THROTTLES, view.__name__)
        self.assertIn(AIIPThrottle, AI_THROTTLES)


def png_bytes(size=(200, 300), fmt="PNG"):
    buf = io.BytesIO()
    Image.new("RGB", size, "white").save(buf, fmt)
    return buf.getvalue()


class UploadChecksTests(ApiTestCase):
    def upload(self, data, name="r.png"):
        return self.login("alice").post("/api/ai/receipt", {"image_file": SimpleUploadedFile(name, data)}, format="multipart")

    @override_settings(**KEYS_OFF)
    def test_not_an_image_is_400(self):
        r = self.upload(b"<html>not an image</html>", "r.png")
        self.assertEqual(r.status_code, 400)
        self.assertIn("JPEG, PNG or WEBP", str(r.json()))

    @override_settings(**KEYS_OFF)
    def test_other_image_types_are_refused(self):
        for fmt in ("GIF", "BMP"):
            self.assertEqual(self.upload(png_bytes(fmt=fmt), "r.jpg").status_code, 400, fmt)

    @override_settings(**KEYS_OFF)
    def test_a_php_file_named_like_a_picture_is_refused(self):
        self.assertEqual(self.upload(b"<?php system($_GET['c']); ?>", "r.jpg").status_code, 400)

    def test_over_6mb_is_refused(self):
        big = SimpleUploadedFile("r.png", b"0" * (receipt.MAX_BYTES + 1))
        from rest_framework.exceptions import ValidationError

        with self.assertRaises(ValidationError):
            receipt.prepare_image(big)

    def test_a_huge_picture_in_a_small_file_is_refused(self):
        from rest_framework.exceptions import ValidationError

        with mock.patch.object(receipt, "MAX_PIXELS", 1000):
            with self.assertRaises(ValidationError):
                receipt.prepare_image(SimpleUploadedFile("r.png", png_bytes((100, 100))))

    def test_a_good_picture_is_accepted(self):
        self.assertTrue(receipt.prepare_image(SimpleUploadedFile("r.png", png_bytes())))


class AiCallLimitTests(SimpleTestCase):
    @override_settings(ANTHROPIC_API_KEY="k", CLAUDE_MODEL="m")
    def test_claude_has_a_timeout_and_no_hidden_retries(self):
        from ai import service

        with mock.patch("anthropic.Anthropic", side_effect=RuntimeError("stop")) as client:
            with self.assertRaises(Exception):
                service._claude("s", "c", "t", "d", {}, 100, 42)
        self.assertEqual(client.call_args.kwargs["timeout"], 42)
        self.assertEqual(client.call_args.kwargs["max_retries"], 0)

    def test_every_outbound_call_passes_a_timeout(self):
        """No requests.post / get in the AI code without timeout=."""
        root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        import ast

        tree = ast.parse(open(os.path.join(root, "ai", "service.py"), encoding="utf-8").read())
        calls = [
            n for n in ast.walk(tree)
            if isinstance(n, ast.Call) and isinstance(n.func, ast.Attribute)
            and isinstance(n.func.value, ast.Name) and n.func.value.id == "requests"
            and n.func.attr in ("get", "post", "put", "request")
        ]
        self.assertTrue(calls)  # the guard really found the HTTP calls
        for call in calls:
            self.assertIn("timeout", [k.arg for k in call.keywords], f"line {call.lineno}")

    def test_the_budget_fits_inside_gunicorn(self):
        from django.conf import settings

        root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        docker = open(os.path.join(root, "Dockerfile"), encoding="utf-8").read()
        self.assertIn("--timeout 120", docker)
        self.assertIn("--graceful-timeout", docker)
        self.assertIn("gthread", docker)
        self.assertLess(settings.AI_TOTAL_BUDGET + 10, 120)  # budget plus image prep and the reply


class ProductionSettingsTests(SimpleTestCase):
    """Settings are read when the server starts, so each case starts a fresh Python."""

    def load(self, debug, extra=None):
        env = {**os.environ, "DJANGO_DEBUG": debug, "DJANGO_SECRET_KEY": "k" * 50, "DJANGO_SETTINGS_MODULE": "grocermind.settings"}
        for name in ("DJANGO_TESTING", "DATABASE_URL", "POSTGRES_DB", "DJANGO_SSL_REDIRECT", "DJANGO_HSTS_SECONDS"):
            env.pop(name, None)
        env.update(extra or {})
        code = (
            "import grocermind.settings as s, json;"
            "keys=['SESSION_COOKIE_SECURE','CSRF_COOKIE_SECURE','SECURE_SSL_REDIRECT','SECURE_REDIRECT_EXEMPT',"
            "'SECURE_HSTS_SECONDS','SECURE_PROXY_SSL_HEADER','X_FRAME_OPTIONS','SECURE_CONTENT_TYPE_NOSNIFF','CACHES','DEBUG'];"
            "d={k:getattr(s,k,None) for k in keys};d['REST_NUM_PROXIES']=s.REST_FRAMEWORK.get('NUM_PROXIES');print(json.dumps(d))"
        )
        out = subprocess.run([sys.executable, "-c", code], env=env, cwd=os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                             capture_output=True, text=True, timeout=60)
        self.assertEqual(out.returncode, 0, out.stderr)
        import json

        return json.loads(out.stdout.strip().splitlines()[-1])

    def test_production_is_locked_down(self):
        s = self.load("0")
        self.assertFalse(s["DEBUG"])
        self.assertTrue(s["SESSION_COOKIE_SECURE"] and s["CSRF_COOKIE_SECURE"])
        self.assertTrue(s["SECURE_SSL_REDIRECT"])
        self.assertEqual(s["SECURE_REDIRECT_EXEMPT"], [r"^api/health$"])
        self.assertEqual(s["SECURE_HSTS_SECONDS"], 3600)
        self.assertEqual(s["SECURE_PROXY_SSL_HEADER"], ["HTTP_X_FORWARDED_PROTO", "https"])
        self.assertEqual(s["REST_NUM_PROXIES"], 1)
        self.assertEqual(s["X_FRAME_OPTIONS"], "DENY")
        self.assertTrue(s["SECURE_CONTENT_TYPE_NOSNIFF"])
        self.assertIn("filebased", s["CACHES"]["default"]["BACKEND"])

    def test_development_keeps_working_over_http(self):
        s = self.load("1")
        self.assertTrue(s["DEBUG"])
        self.assertFalse(s["SESSION_COOKIE_SECURE"])
        self.assertFalse(s["SECURE_SSL_REDIRECT"])
        self.assertFalse(s["SECURE_HSTS_SECONDS"])
        self.assertIsNone(s["CACHES"])

    def test_the_redirect_can_be_switched_off_and_hsts_is_adjustable(self):
        s = self.load("0", {"DJANGO_SSL_REDIRECT": "0", "DJANGO_HSTS_SECONDS": "bad"})
        self.assertFalse(s["SECURE_SSL_REDIRECT"])
        self.assertEqual(s["SECURE_HSTS_SECONDS"], 3600)

    def test_no_cors_package_so_no_allow_all(self):
        from django.conf import settings

        self.assertNotIn("corsheaders", settings.INSTALLED_APPS)
        self.assertFalse(any("cors" in m.lower() for m in settings.MIDDLEWARE))
        self.assertFalse(getattr(settings, "CORS_ALLOW_ALL_ORIGINS", False))


@override_settings(SECURE_SSL_REDIRECT=True, SECURE_REDIRECT_EXEMPT=[r"^api/health$"], ALLOWED_HOSTS=["*"])
class SslRedirectTests(TestCase):
    """What Railway does: https traffic carries X-Forwarded-Proto, its health check does not."""

    def test_the_health_check_over_plain_http_is_not_redirected(self):
        r = Client().get("/api/health", secure=False)
        self.assertEqual(r.status_code, 200)

    def test_other_paths_over_plain_http_are_redirected_to_https(self):
        r = Client().post("/api/ai/predictions", secure=False)
        self.assertEqual(r.status_code, 301)
        self.assertTrue(r["Location"].startswith("https://"))

    def test_the_proxy_header_counts_as_https(self):
        r = Client().get("/api/health", secure=False, HTTP_X_FORWARDED_PROTO="https")
        self.assertNotEqual(r.status_code, 301)
        r = Client().post("/api/ai/predictions", secure=False, HTTP_X_FORWARDED_PROTO="https")
        self.assertEqual(r.status_code, 401)  # reached the API, not redirected
