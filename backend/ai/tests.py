from django.test import SimpleTestCase, override_settings
from rest_framework.exceptions import APIException

from ai import service


class ServiceTests(SimpleTestCase):
    @override_settings(ANTHROPIC_API_KEY="", GROQ_API_KEY="", GEMINI_API_KEY="")
    def test_no_key_raises_503_without_calling_anything(self):
        with self.assertRaises(APIException) as cm:
            service.call_tool(system="s", content="c", tool_name="t", description="d", schema={})
        self.assertEqual(cm.exception.status_code, 503)


# ---- stateless endpoints used by the mobile app ----
import io
from datetime import datetime, timedelta, timezone as dt_tz
from unittest import mock

from django.core.files.uploadedfile import SimpleUploadedFile
from PIL import Image

from accounts.tests import ApiTestCase


def ms(days_ago):
    return int((datetime.now(dt_tz.utc) - timedelta(days=days_ago)).timestamp() * 1000)


def milk_events(n=28):
    return [{"name": "Milk", "unit": "L", "quantity": 1, "at": ms(k + 0.5)} for k in range(n)]


def png():
    buf = io.BytesIO()
    Image.new("RGB", (200, 300), "white").save(buf, "PNG")
    return SimpleUploadedFile("r.png", buf.getvalue(), content_type="image/png")


PLAN = {"days": [{s: {"name": f"{s}{i}", "ingredients": [{"name": "Eggs", "in_pantry": True}]}
                  for s in ("breakfast", "lunch", "dinner")} for i in range(7)]}


@override_settings(ANTHROPIC_API_KEY="", GROQ_API_KEY="", GEMINI_API_KEY="")
class StatelessForecastTests(ApiTestCase):
    def setUp(self):
        super().setUp()
        self.c = self.login("alice")

    def post(self, body):
        return self.c.post("/api/ai/predictions", body, format="json")

    def test_forecast_from_snapshot(self):
        r = self.post({"events": milk_events(), "inventory": [{"name": "Milk", "quantity": 2, "unit": "L"}]})
        self.assertEqual(r.status_code, 200)
        p = r.json()["predictions"][0]
        self.assertEqual(p["item_name"], "Milk")
        self.assertAlmostEqual(p["weekly_forecast"], 7, delta=1.0)
        self.assertIn("a week", p["explanation"])

    def test_needs_login(self):
        from rest_framework.test import APIClient

        self.assertEqual(APIClient().post("/api/ai/predictions", {}, format="json").status_code, 401)

    def test_not_enough_data_is_422(self):
        self.assertEqual(self.post({"events": milk_events(2)}).status_code, 422)
        self.assertEqual(self.post({}).status_code, 422)

    def test_bad_input(self):
        self.assertEqual(self.post({"events": "nope"}).status_code, 400)
        self.assertEqual(self.post({"events": [], "guests": 99}).status_code, 400)
        self.assertEqual(self.post({"events": [], "household_size": 0}).status_code, 400)

    def test_junk_rows_are_skipped(self):
        junk = [1, "x", {"name": "", "quantity": 1, "at": ms(1)}, {"name": "Tea", "quantity": -1, "at": ms(1)},
                {"name": "Tea", "quantity": 1, "at": "not a date"}]
        r = self.post({"events": milk_events() + junk})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(len(r.json()["predictions"]), 1)

    def test_guests_raise_forecast(self):
        a = self.post({"events": milk_events(), "household_size": 2}).json()["predictions"][0]
        b = self.post({"events": milk_events(), "household_size": 2, "guests": 2}).json()["predictions"][0]
        self.assertGreater(b["weekly_forecast"], a["weekly_forecast"])

    def test_claude_text_used_when_available(self):
        reply = {"explanations": [{"item_name": "Milk", "text": "About a litre a day."}]}
        with mock.patch("ai.service.call_tool", return_value=reply):
            r = self.post({"events": milk_events()})
        self.assertEqual(r.json()["predictions"][0]["explanation"], "About a litre a day.")


class StatelessMealTests(ApiTestCase):
    def setUp(self):
        super().setUp()
        self.c = self.login("alice")

    def post(self, body):
        return self.c.post("/api/ai/meal-plan", {"start_date": "2026-11-12", **body}, format="json")

    def test_plan_from_snapshot(self):
        inv = [{"name": "Eggs", "quantity": 6, "unit": "pcs", "expires_in_days": 2}]
        with mock.patch("ai.service.call_tool", return_value=PLAN) as call:
            r = self.post({"inventory": inv, "household_size": 3, "guests": 1, "preferences": "vegetarian"})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(len(r.json()["plan_data"]), 7)
        self.assertEqual(r.json()["plan_end_date"], "2026-11-18")
        sent = call.call_args.kwargs["content"]
        self.assertIn("People eating: 4", sent)
        self.assertIn("expires_in_days", sent)
        self.assertIn("vegetarian", sent)

    def test_tc17_empty_or_zero_stock(self):
        with mock.patch("ai.service.call_tool") as call:
            for inv in ([], [{"name": "Milk", "quantity": 0, "unit": "L"}]):
                r = self.post({"inventory": inv})
                self.assertEqual(r.status_code, 400)
                self.assertEqual(r.json()["error"], "Insufficient inventory for meal planning")
        call.assert_not_called()

    @override_settings(ANTHROPIC_API_KEY="", GROQ_API_KEY="", GEMINI_API_KEY="")
    def test_no_key_is_503(self):
        self.assertEqual(self.post({"inventory": [{"name": "Eggs", "quantity": 1, "unit": "pcs"}]}).status_code, 503)


class StatelessReceiptTests(ApiTestCase):
    def setUp(self):
        super().setUp()
        self.c = self.login("alice")

    def scan(self, image=None):
        return self.c.post("/api/ai/receipt", {"image_file": image or png()}, format="multipart")

    def test_items_returned_with_app_categories(self):
        reply = {"receipt_type": "grocery", "items": [{"name": "Milk", "quantity": 2, "unit": "litres", "category": "Dairy"}]}
        with mock.patch("ai.service.call_tool", return_value=reply):
            r = self.scan()
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["items"][0], {"name": "Milk", "quantity": 2, "unit": "L", "category": "Dairy"})

    def test_tc13_unreadable(self):
        with mock.patch("ai.service.call_tool", return_value={"is_receipt": False, "items": []}):
            r = self.scan()
        self.assertEqual(r.status_code, 422)
        self.assertIn("OCR Failed", r.json()["error"])

    def test_bad_uploads(self):
        self.assertEqual(self.c.post("/api/ai/receipt", {}, format="multipart").status_code, 400)
        fake = SimpleUploadedFile("r.png", b"hello", content_type="image/png")
        self.assertEqual(self.scan(fake).status_code, 400)


class HealthAndLimitTests(ApiTestCase):
    @override_settings(ANTHROPIC_API_KEY="", GROQ_API_KEY="", GEMINI_API_KEY="")
    def test_health_needs_no_login_and_reveals_no_secrets(self):
        from rest_framework.test import APIClient

        r = APIClient().get("/api/health")
        self.assertEqual(r.status_code, 200)
        body = r.json()
        self.assertEqual((body["status"], body["database"]), ("ok", "ok"))
        self.assertIs(body["ai_configured"], False)
        self.assertNotIn("key", str(r.json()).replace("ai_configured", ""))

    @override_settings(ANTHROPIC_API_KEY="", GROQ_API_KEY="gsk_secret_value", GEMINI_API_KEY="AIza_secret_value", AI_PROVIDER="auto")
    def test_health_names_the_active_providers_but_never_a_key(self):
        from rest_framework.test import APIClient

        r = APIClient().get("/api/health")
        body = r.json()
        self.assertTrue(body["ai_configured"])
        self.assertEqual((body["ai_text_provider"], body["ai_vision_provider"]), ("groq", "gemini"))
        raw = r.content.decode()
        self.assertNotIn("gsk_secret_value", raw)
        self.assertNotIn("AIza_secret_value", raw)

    @override_settings(ANTHROPIC_API_KEY="", GROQ_API_KEY="", GEMINI_API_KEY="")
    def test_health_without_any_key(self):
        from rest_framework.test import APIClient

        body = APIClient().get("/api/health").json()
        self.assertFalse(body["ai_configured"])
        self.assertIsNone(body["ai_text_provider"])
        self.assertIsNone(body["ai_vision_provider"])

    def test_seeded_categories_exist(self):
        from inventory.models import Category

        self.assertEqual(Category.objects.count(), 10)  # nine originals + Cooked food
        self.assertTrue(Category.objects.filter(category_name="Cooked food").exists())

    def test_daily_cap_applies(self):
        from ai.throttles import AIDailyThrottle

        c = self.login("alice")
        with mock.patch.object(AIDailyThrottle, "get_rate", return_value="2/day"):
            codes = [c.post("/api/ai/predictions", {"events": []}, format="json").status_code for _ in range(3)]
        self.assertEqual(codes, [422, 422, 429])
