from datetime import datetime, timedelta, timezone as tz
from decimal import Decimal
from unittest import mock

from django.test import SimpleTestCase, override_settings
from django.utils import timezone

from accounts.tests import ApiTestCase
from inventory.models import ConsumptionLog, GroceryItem
from notifications.models import Notification
from predictions import engine
from predictions.models import Prediction

NOW = datetime(2026, 11, 5, 12, tzinfo=tz.utc)


def use(name, qty, days_ago, unit="L"):
    return engine.Event(name, unit, qty, NOW - timedelta(minutes=round(days_ago * 1440)))


def daily_milk():
    return [use("Milk", 1, k + 0.5) for k in range(28)]


class EngineTests(SimpleTestCase):
    def test_tc14_forecast_close_to_weekly_use(self):
        f = engine.predict(daily_milk(), {"milk": 2.0}, now=NOW)[0]
        self.assertAlmostEqual(f.weekly_forecast, 7, delta=1.0)
        self.assertEqual(f.unit, "L")
        self.assertGreater(f.confidence, 0.7)
        self.assertGreater(f.to_buy, 0)

    def test_well_stocked_means_nothing_to_buy(self):
        f = engine.predict(daily_milk(), {"milk": 50.0}, now=NOW)[0]
        self.assertEqual(f.to_buy, 0)
        self.assertGreater(f.days_left, 30)

    def test_tc15_too_few_records(self):
        with self.assertRaises(engine.InsufficientData):
            engine.predict([use("Milk", 1, 1), use("Milk", 1, 2)], {}, now=NOW)

    def test_needs_a_week_of_history(self):
        ev = [use("Milk", 1, d) for d in (0.5, 1.5, 2.5, 3.5)]
        with self.assertRaises(engine.InsufficientData):
            engine.predict(ev, {}, now=NOW)

    def test_guests_scale_the_forecast(self):
        base = engine.predict(daily_milk(), {}, now=NOW)[0]
        more = engine.predict(daily_milk(), {}, now=NOW, guests=2, household_size=4)[0]
        self.assertAlmostEqual(more.weekly_forecast, base.weekly_forecast * 1.5, delta=0.02)

    def test_guest_factor_edges(self):
        self.assertEqual(engine.guest_factor(0, 4), 1.0)
        self.assertEqual(engine.guest_factor(-3, 4), 1.0)
        self.assertEqual(engine.guest_factor(2, 0), 3.0)

    def test_plural_names_are_one_item(self):
        ev = [use("Egg", 1, k + 0.5, "pcs") for k in range(0, 28, 2)]
        ev += [use("Eggs", 1, k + 1.5, "pcs") for k in range(0, 28, 2)]
        out = engine.predict(ev, {"egg": 1.0}, now=NOW)
        self.assertEqual(len(out), 1)

    def test_rising_use_forecasts_more_than_falling_use(self):
        rising = [use("Rice", w + 1, 28 - w * 7 - 1, "kg") for w in range(4)]
        falling = [use("Rice", 4 - w, 28 - w * 7 - 1, "kg") for w in range(4)]
        r = engine.predict(rising + [use("Rice", 1, 0.2, "kg")], {}, now=NOW)[0]
        f = engine.predict(falling + [use("Rice", 1, 0.2, "kg")], {}, now=NOW)[0]
        self.assertGreater(r.weekly_forecast, f.weekly_forecast)

    def test_units_round_sensibly(self):
        self.assertEqual(engine._round_up("pcs", 2.2), 3.0)
        self.assertEqual(engine._round_up("g", 120), 150.0)
        self.assertEqual(engine._round_up("kg", 1.2), 1.5)
        self.assertEqual(engine._round_up("kg", -1), 0.0)


@override_settings(ANTHROPIC_API_KEY="", GROQ_API_KEY="", GEMINI_API_KEY="")
class PredictionApiTests(ApiTestCase):
    def setUp(self):
        super().setUp()
        self.alice = self.login("alice")
        self.gid = self.alice.post("/api/groups/create", {"group_name": "Home"}, format="json").json()["group_id"]
        from families.models import FamilyGroup
        from accounts.models import User

        self.group = FamilyGroup.objects.get(pk=self.gid)
        self.user = User.objects.get(firebase_uid="alice")
        GroceryItem.objects.create(group=self.group, item_name="Milk", quantity=Decimal("2"), unit="L")

    def seed(self, days=28):
        now = timezone.now()
        for k in range(days):
            log = ConsumptionLog.objects.create(
                group=self.group, user=self.user, item_name="Milk", unit="L",
                action_type="consumed", quantity_changed=Decimal("1"))
            ConsumptionLog.objects.filter(pk=log.pk).update(created_at=now - timedelta(days=k, hours=2))

    def test_generate_stores_and_returns_predictions(self):
        self.seed()
        r = self.alice.post(f"/api/predictions/generate/{self.gid}", {}, format="json")
        self.assertEqual(r.status_code, 200)
        body = r.json()
        self.assertEqual(body["message"], "Predictions generated")
        self.assertEqual(body["count"], 1)
        p = body["predictions"][0]
        self.assertEqual(p["item_name"], "Milk")
        self.assertIn("a week", p["explanation"])  # template when AI is off
        self.assertEqual(Prediction.objects.count(), 1)

    def test_generate_twice_replaces_not_duplicates(self):
        self.seed()
        for _ in range(2):
            self.alice.post(f"/api/predictions/generate/{self.gid}", {}, format="json")
        self.assertEqual(Prediction.objects.count(), 1)

    def test_tc15_no_history_is_422(self):
        r = self.alice.post(f"/api/predictions/generate/{self.gid}", {}, format="json")
        self.assertEqual(r.status_code, 422)
        self.assertEqual(r.json()["error"], "Not enough data to generate predictions")

    def test_guests_raise_the_forecast(self):
        self.seed()
        a = self.alice.post(f"/api/predictions/generate/{self.gid}", {}, format="json").json()
        b = self.alice.post(f"/api/predictions/generate/{self.gid}", {"guests": 3}, format="json").json()
        self.assertGreater(float(b["predictions"][0]["predicted_quantity"]),
                           float(a["predictions"][0]["predicted_quantity"]))

    def test_bad_guests(self):
        for bad in (-1, 99, "x"):
            r = self.alice.post(f"/api/predictions/generate/{self.gid}", {"guests": bad}, format="json")
            self.assertEqual(r.status_code, 400)

    def test_claude_explanation_is_used_when_available(self):
        self.seed()
        reply = {"explanations": [{"item_name": "Milk", "text": "You drink about a litre a day."}]}
        with mock.patch("ai.service.call_tool", return_value=reply):
            r = self.alice.post(f"/api/predictions/generate/{self.gid}", {}, format="json")
        self.assertEqual(r.json()["predictions"][0]["explanation"], "You drink about a litre a day.")

    def test_claude_failure_falls_back_to_template(self):
        self.seed()
        with mock.patch("ai.service.call_tool", side_effect=RuntimeError("boom")):
            r = self.alice.post(f"/api/predictions/generate/{self.gid}", {}, format="json")
        self.assertEqual(r.status_code, 200)
        self.assertIn("a week", r.json()["predictions"][0]["explanation"])

    def test_claude_cannot_add_unknown_items(self):
        self.seed()
        reply = {"explanations": [{"item_name": "Gold bars", "text": "Buy gold."}]}
        with mock.patch("ai.service.call_tool", return_value=reply):
            r = self.alice.post(f"/api/predictions/generate/{self.gid}", {}, format="json")
        self.assertEqual(r.json()["count"], 1)
        self.assertNotIn("gold", r.json()["predictions"][0]["explanation"].lower())

    def test_get_returns_latest_and_notifies(self):
        self.assertEqual(self.alice.get(f"/api/predictions/{self.gid}").json(), [])
        self.seed()
        self.alice.post(f"/api/predictions/generate/{self.gid}", {}, format="json")
        self.assertEqual(len(self.alice.get(f"/api/predictions/{self.gid}").json()), 1)
        self.assertTrue(Notification.objects.filter(type="prediction_ready").exists())

    def test_outsider_blocked(self):
        eve = self.login("eve")
        self.assertEqual(eve.post(f"/api/predictions/generate/{self.gid}", {}, format="json").status_code, 403)
        self.assertEqual(eve.get(f"/api/predictions/{self.gid}").status_code, 403)
