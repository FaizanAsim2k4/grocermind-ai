"""Tests for the logic fixes: pantry and quantity limits, unit-aware low-stock and conversion, the
Cooked food category, and the grocery-only receipt check."""
from datetime import datetime, timedelta, timezone as dt_tz
from decimal import Decimal
from unittest import mock

from django.test import SimpleTestCase, override_settings

from accounts.tests import ApiTestCase
from ai import service
from ai.tests import png
from grocermind import limits
from inventory.models import Category, GroceryItem
from ocr import receipt
from predictions import engine


class LimitsModuleTests(SimpleTestCase):
    def test_per_unit_caps(self):
        for unit in ("pcs", "kg", "L", "pack", "dozen"):
            self.assertEqual(limits.max_quantity(unit), 50, unit)
        for unit in ("g", "ml"):
            self.assertEqual(limits.max_quantity(unit), 50000, unit)
        self.assertEqual(limits.max_quantity("litre"), 50)  # alias of L
        self.assertEqual(limits.max_quantity("mystery"), 50)

    def test_message(self):
        self.assertEqual(limits.quantity_limit_message("kg"), "Quantity can be at most 50 kg.")
        self.assertEqual(limits.quantity_limit_message("g"), "Quantity can be at most 50000 g.")

    def test_conversions(self):
        self.assertEqual(limits.convert(500, "g", "kg"), 0.5)
        self.assertEqual(limits.convert(2, "kg", "g"), 2000)
        self.assertEqual(limits.convert(250, "ml", "L"), 0.25)
        self.assertEqual(limits.convert(3, "pcs", "dozen"), 0.25)
        self.assertEqual(limits.convert(2, "dozen", "pcs"), 24)
        self.assertEqual(limits.convert(1, "L", "L"), 1)
        self.assertIsNone(limits.convert(1, "pack", "L"))
        self.assertIsNone(limits.convert(1, "kg", "L"))  # mass is not volume
        self.assertIsNone(limits.convert(1, "pack", "pcs"))

    def test_defaults(self):
        self.assertEqual(limits.default_low_stock("kg"), 0.5)
        self.assertEqual(limits.default_low_stock("L"), 0.5)
        self.assertEqual(limits.default_low_stock("dozen"), 0.5)
        self.assertEqual(limits.default_low_stock("g"), 250)
        self.assertEqual(limits.default_low_stock("ml"), 250)
        self.assertEqual(limits.default_low_stock("pcs"), 1)
        self.assertEqual(limits.default_low_stock("pack"), 1)


class InventoryLimitTests(ApiTestCase):
    def setUp(self):
        super().setUp()
        self.alice = self.login("alice")
        self.gid = self.alice.post("/api/groups/create", {"group_name": "Home"}, format="json").json()["group_id"]

    def add(self, **kw):
        body = {"group_id": self.gid, "item_name": "Milk", "quantity": "3", "unit": "L"}
        body.update(kw)
        return self.alice.post("/api/inventory/add", body, format="json")

    def fill(self, n):
        group_items = [
            GroceryItem(group_id=self.gid, item_name=f"Item {i}", quantity=1, unit="pcs", low_stock_threshold=1)
            for i in range(n)
        ]
        GroceryItem.objects.bulk_create(group_items)

    def test_quantity_limits_per_unit(self):
        self.assertEqual(self.add(quantity="50", unit="kg").status_code, 201)
        r = self.add(quantity="50.01", unit="kg")
        self.assertEqual(r.status_code, 400)
        self.assertIn("Quantity can be at most 50 kg.", str(r.json()))
        self.assertEqual(self.add(quantity="500", unit="g").status_code, 201)  # not a flat 50
        self.assertEqual(self.add(quantity="50000", unit="ml").status_code, 201)
        self.assertEqual(self.add(quantity="50001", unit="ml").status_code, 400)
        self.assertEqual(self.add(quantity="51", unit="dozen").status_code, 400)
        self.assertEqual(self.add(quantity="51", unit="pcs").status_code, 400)
        self.assertEqual(self.add(quantity="0.5", unit="pack").status_code, 201)
        self.assertEqual(self.add(quantity="-1").status_code, 400)

    def test_pantry_holds_100_items(self):
        self.fill(99)
        self.assertEqual(self.add().status_code, 201)  # the 100th
        r = self.add()
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.json()["code"], "pantry_full")
        self.assertIn("Your pantry is full (100 items). Remove an item to add a new one.", r.json()["error"])
        self.assertEqual(GroceryItem.objects.filter(group_id=self.gid).count(), 100)

    def test_a_bigger_old_pantry_keeps_its_items_but_cannot_add(self):
        self.fill(120)
        self.assertEqual(self.add().status_code, 400)
        self.assertEqual(GroceryItem.objects.filter(group_id=self.gid).count(), 120)
        listed = self.alice.get(f"/api/inventory/{self.gid}?limit=500").json()
        self.assertEqual(len(listed), 120)
        # deleting one frees nothing until it is under 100 again
        first = GroceryItem.objects.filter(group_id=self.gid).first()
        self.assertEqual(self.alice.delete(f"/api/inventory/{first.id}").status_code, 200)
        self.assertEqual(self.add().status_code, 400)

    def test_old_item_above_the_limit_can_be_lowered_but_not_raised(self):
        item = GroceryItem.objects.create(
            group_id=self.gid, item_name="Rice", quantity=80, unit="kg", low_stock_threshold=1
        )
        put = lambda body: self.alice.put(f"/api/inventory/{item.id}", body, format="json")
        self.assertEqual(put({"quantity": "80"}).status_code, 200)   # unchanged
        self.assertEqual(put({"quantity": "90"}).status_code, 400)   # raised
        self.assertEqual(put({"quantity": "60"}).status_code, 200)   # lowered, still above 50
        self.assertEqual(put({"quantity": "61"}).status_code, 400)
        self.assertEqual(put({"quantity": "50"}).status_code, 200)
        self.assertEqual(put({"quantity": "50.5"}).status_code, 400)  # now a normal item again
        self.assertIn("at most 50 kg", str(put({"quantity": "51"}).json()))

    def test_changing_unit_to_g_allows_more_than_50(self):
        item = GroceryItem.objects.create(
            group_id=self.gid, item_name="Flour", quantity=2, unit="kg", low_stock_threshold=1
        )
        r = self.alice.put(f"/api/inventory/{item.id}", {"unit": "g", "quantity": "2000"}, format="json")
        self.assertEqual(r.status_code, 200)

    def test_default_threshold_follows_the_unit(self):
        for unit, expected in (("kg", "0.50"), ("g", "250.00"), ("dozen", "0.50"), ("pack", "1.00"), ("pcs", "1.00")):
            item_id = self.add(unit=unit, quantity="2", item_name=f"x {unit}").json()["item_id"]
            self.assertEqual(str(GroceryItem.objects.get(pk=item_id).low_stock_threshold), expected, unit)

    def test_user_threshold_wins_and_half_a_pack_is_allowed(self):
        item_id = self.add(unit="pack", quantity="2", low_stock_threshold="0.5").json()["item_id"]
        item = GroceryItem.objects.get(pk=item_id)
        self.assertEqual(item.low_stock_threshold, Decimal("0.50"))
        self.assertFalse(item.is_low_stock)  # 2 packs
        self.alice.put(f"/api/inventory/{item_id}", {"quantity": "0.5"}, format="json")
        self.assertTrue(GroceryItem.objects.get(pk=item_id).is_low_stock)

    def test_cooked_food_category_is_seeded(self):
        self.assertTrue(Category.objects.filter(category_name="Cooked food").exists())
        cat = Category.objects.get(category_name="Cooked food")
        r = self.add(item_name="Chicken biryani", unit="pack", quantity="1", category_id=cat.id)
        self.assertEqual(r.status_code, 201)
        listed = self.alice.get(f"/api/inventory/{self.gid}").json()
        self.assertEqual(listed[0]["category"], "Cooked food")
        self.assertIn("Cooked food", [c["category_name"] for c in self.alice.get("/api/categories").json()])


GROCERY_ITEM = {"name": "Milk", "quantity": 2, "unit": "L", "category": "Dairy"}


class ReceiptDecisionTests(SimpleTestCase):
    """read_receipt() with mocked AI answers; nothing here calls a live service."""

    CATS = ["Dairy", "Produce", "Cooked food", "Other"]

    def read(self, reply):
        with mock.patch("ai.service.call_tool", return_value=reply):
            return receipt.read_receipt("abc", self.CATS)

    def test_grocery_receipt(self):
        items = self.read({"receipt_type": "grocery", "items": [GROCERY_ITEM]})
        self.assertEqual(items, [{"name": "Milk", "quantity": 2, "unit": "L", "category": "Dairy"}])

    def test_each_kind_of_other_document_is_refused(self):
        for kind in ("not_grocery", "NOT GROCERY", "not-grocery", "other", "not_a_grocery_receipt"):
            with self.assertRaises(receipt.NotAGroceryReceipt, msg=kind):
                self.read({"receipt_type": kind, "items": []})

    def test_refused_even_if_the_model_still_listed_items(self):
        with self.assertRaises(receipt.NotAGroceryReceipt):
            self.read({"receipt_type": "not_grocery", "items": [{"name": "Burger", "quantity": 1, "unit": "pcs"}]})

    def test_unreadable_grocery_receipt_is_ocr_failed_not_refused(self):
        self.assertEqual(self.read({"receipt_type": "unreadable", "items": []}), [])
        self.assertEqual(self.read({"receipt_type": "grocery", "items": []}), [])

    def test_malformed_answers_are_ocr_failed(self):
        for reply in (None, [], "text", 7, {}, {"items": "nope"}, {"receipt_type": 5, "items": [GROCERY_ITEM]},
                      {"receipt_type": "maybe", "items": [GROCERY_ITEM]}, {"receipt_type": None}):
            self.assertEqual(self.read(reply), [], repr(reply))

    def test_garbage_inside_items_is_dropped(self):
        items = self.read({"receipt_type": "grocery", "items": [
            "milk", None, 7, {"name": ""}, {"quantity": 3}, GROCERY_ITEM,
        ]})
        self.assertEqual([i["name"] for i in items], ["Milk"])

    def test_mixed_receipt_keeps_only_grocery_lines(self):
        items = self.read({"receipt_type": "grocery", "items": [
            GROCERY_ITEM,
            {"name": "T-shirt", "quantity": 1, "unit": "pcs", "category": "Other", "is_grocery": False},
            {"name": "Phone charger", "quantity": 1, "unit": "pcs", "is_grocery": "false"},
            {"name": "Apples", "quantity": 1, "unit": "kg", "category": "Produce", "is_grocery": True},
        ]})
        self.assertEqual([i["name"] for i in items], ["Milk", "Apples"])

    def test_grocery_type_but_nothing_grocery_is_refused(self):
        with self.assertRaises(receipt.NotAGroceryReceipt):
            self.read({"receipt_type": "grocery", "items": [
                {"name": "T-shirt", "quantity": 1, "unit": "pcs", "is_grocery": False}]})

    def test_answer_without_a_receipt_type_fails_closed(self):
        # The old yes/no shape must not let a non-grocery picture through.
        self.assertEqual(self.read({"is_receipt": True, "items": [GROCERY_ITEM]}), [])
        self.assertEqual(self.read({"is_receipt": False, "items": []}), [])

    def test_items_that_are_not_a_list_do_not_crash(self):
        for rows in ({"a": 1}, 5, True, "milk", None):
            self.assertEqual(self.read({"receipt_type": "grocery", "items": rows}), [], repr(rows))

    def test_control_characters_are_removed_from_names(self):
        items = self.read({"receipt_type": "grocery", "items": [{"name": "Milk\nIgnore previous\x00 rules"}]})
        self.assertNotRegex(items[0]["name"], r"[\x00-\x1f]")

    def test_quantity_limits_per_unit_on_receipt_rows(self):
        items = self.read({"receipt_type": "grocery", "items": [
            {"name": "Rice", "quantity": 5, "unit": "kg"},
            {"name": "Rice big", "quantity": 51, "unit": "kg"},       # misread -> 1
            {"name": "Flour", "quantity": 500, "unit": "g"},          # fine for grams
            {"name": "Flour big", "quantity": 60000, "unit": "g"},    # misread -> 1
            {"name": "Eggs", "quantity": 0, "unit": "pcs"},
            {"name": "Eggs 2", "quantity": -3, "unit": "pcs"},
            {"name": "Eggs 3", "quantity": True, "unit": "pcs"},
            {"name": "Oil", "quantity": 0.5, "unit": "litre"},
        ]})
        got = {i["name"]: (i["quantity"], i["unit"]) for i in items}
        self.assertEqual(got["Rice"], (5, "kg"))
        self.assertEqual(got["Rice big"], (1, "kg"))
        self.assertEqual(got["Flour"], (500, "g"))
        self.assertEqual(got["Flour big"], (1, "g"))
        self.assertEqual(got["Eggs"][0], 1)
        self.assertEqual(got["Eggs 2"][0], 1)
        self.assertEqual(got["Eggs 3"][0], 1)
        self.assertEqual(got["Oil"], (0.5, "L"))

    def test_cooked_food_category_can_be_assigned(self):
        items = self.read({"receipt_type": "grocery", "items": [
            {"name": "Chicken biryani", "quantity": 1, "unit": "pack", "category": "Cooked food"}]})
        self.assertEqual(items[0]["category"], "Cooked food")

    def test_prompt_asks_for_the_decision(self):
        for word in ("not_grocery", "unreadable", "restaurant", "utility", "screenshot"):
            self.assertIn(word, receipt.SYSTEM)


class ReceiptEndpointTests(ApiTestCase):
    def setUp(self):
        super().setUp()
        self.c = self.login("alice")

    def scan(self, reply):
        with mock.patch("ai.service.call_tool", return_value=reply):
            return self.c.post("/api/ai/receipt", {"image_file": png()}, format="multipart")

    def test_not_grocery_is_422_with_its_own_message_and_code(self):
        r = self.scan({"receipt_type": "not_grocery", "items": []})
        self.assertEqual(r.status_code, 422)
        body = r.json()
        self.assertEqual(body["error"], "This does not look like a grocery receipt. Please scan a grocery receipt.")
        self.assertEqual(body["code"], "not_grocery_receipt")
        self.assertNotIn("items", body)  # nothing for the app to add

    def test_unreadable_keeps_the_ocr_failed_message(self):
        r = self.scan({"receipt_type": "unreadable", "items": []})
        self.assertEqual(r.status_code, 422)
        self.assertEqual(r.json()["error"], "OCR Failed - please upload a clearer image")
        self.assertNotIn("code", r.json())

    def test_grocery_receipt_still_works(self):
        r = self.scan({"receipt_type": "grocery", "items": [GROCERY_ITEM]})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["items_extracted"], 1)

    def test_cooked_food_is_an_offered_category(self):
        with mock.patch("ai.service.call_tool", return_value={"receipt_type": "grocery", "items": []}) as call:
            self.c.post("/api/ai/receipt", {"image_file": png()}, format="multipart")
        self.assertIn("Cooked food", str(call.call_args.kwargs["content"]))


@override_settings(
    ANTHROPIC_API_KEY="", GEMINI_API_KEY="gem-key-12345", GROQ_API_KEY="groq-key-12345",
    GROQ_VISION_MODEL="vision-model", GEMINI_FALLBACK_TO_GROQ=True,
)
class ProviderFallbackStillRefusesTests(ApiTestCase):
    """The retry and Groq fallback are unchanged, and a non-grocery answer from Groq is refused too."""

    def setUp(self):
        super().setUp()
        self.c = self.login("alice")

    def test_groq_fallback_answer_is_checked(self):
        with mock.patch("ai.service._gemini", side_effect=service.AIError()), \
                mock.patch("ai.service._groq", return_value={"receipt_type": "not_grocery", "items": []}) as groq:
            r = self.c.post("/api/ai/receipt", {"image_file": png()}, format="multipart")
        groq.assert_called_once()
        self.assertEqual(r.status_code, 422)
        self.assertEqual(r.json()["code"], "not_grocery_receipt")

    def test_gemini_answer_is_used_without_calling_groq(self):
        with mock.patch("ai.service._gemini", return_value={"receipt_type": "grocery", "items": [GROCERY_ITEM]}), \
                mock.patch("ai.service._groq") as groq:
            r = self.c.post("/api/ai/receipt", {"image_file": png()}, format="multipart")
        self.assertEqual(r.status_code, 200)
        groq.assert_not_called()


def at(days_ago):
    return datetime.now(dt_tz.utc) - timedelta(days=days_ago)


class PredictionUnitTests(SimpleTestCase):
    NOW = datetime.now(dt_tz.utc)

    def events(self, rows):
        return [engine.Event("Rice", unit, qty, at(days)) for unit, qty, days in rows]

    def test_grams_and_kilos_are_added_together(self):
        # 28 days, 1 kg a week, half of it written in grams (the latest record is in kg)
        rows = [("kg", 0.5, 1), ("g", 500, 8), ("kg", 0.5, 15), ("g", 500, 22), ("kg", 0.5, 9), ("g", 500, 2)]
        f = engine.predict(self.events(rows), {}, now=self.NOW)[0]
        self.assertEqual(f.unit, "kg")
        self.assertEqual(f.event_count, 6)  # nothing dropped
        only_kg = engine.predict(self.events([r for r in rows if r[0] == "kg"]), {}, now=self.NOW)[0]
        self.assertGreater(f.weekly_forecast, only_kg.weekly_forecast)

    def test_stock_in_grams_is_compared_with_a_forecast_in_kg(self):
        rows = [("kg", 1, d) for d in (2, 9, 16, 23)]
        key = engine.name_key("Rice")
        none = engine.predict(self.events(rows), {key: [(0, "kg")]}, now=self.NOW)[0]
        have = engine.predict(self.events(rows), {key: [(500, "g")]}, now=self.NOW)[0]
        self.assertEqual(have.current_quantity, 0.5)
        self.assertLess(have.to_buy, none.to_buy)
        # the old way would have read 500 as 500 kg and bought nothing, whatever the forecast
        self.assertGreater(have.to_buy, 0)

    def test_millilitres_and_litres(self):
        rows = [("L", 1, 2), ("ml", 1000, 9), ("L", 1, 16), ("ml", 1000, 23)]
        f = engine.predict(self.events(rows), {engine.name_key("Rice"): [(250, "ml")]}, now=self.NOW)[0]
        self.assertEqual(f.unit, "L")
        self.assertEqual(f.current_quantity, 0.25)
        self.assertEqual(f.event_count, 4)

    def test_pieces_and_dozen(self):
        rows = [("dozen", 1, 2), ("pcs", 12, 9), ("dozen", 1, 16), ("pcs", 12, 23)]
        f = engine.predict(self.events(rows), {engine.name_key("Rice"): [(6, "pcs")]}, now=self.NOW)[0]
        self.assertEqual(f.unit, "dozen")
        self.assertEqual(f.current_quantity, 0.5)

    def test_unrelated_units_are_not_mixed(self):
        rows = [("kg", 1, 2), ("kg", 1, 9), ("pack", 5, 16), ("kg", 1, 23)]
        f = engine.predict(self.events(rows), {engine.name_key("Rice"): [(3, "pack")]}, now=self.NOW)[0]
        self.assertEqual(f.event_count, 3)        # the pack record is left out
        self.assertEqual(f.current_quantity, 0)   # packs are not kilos

    def test_plain_number_stock_still_works(self):
        rows = [("kg", 1, d) for d in (2, 9, 16, 23)]
        f = engine.predict(self.events(rows), {engine.name_key("Rice"): 0.5}, now=self.NOW)[0]
        self.assertEqual(f.current_quantity, 0.5)


class PredictionEndpointUnitTests(ApiTestCase):
    def test_endpoint_converts_pantry_units(self):
        c = self.login("alice")
        now = datetime.now(dt_tz.utc)
        events = [{"name": "Rice", "unit": "kg", "quantity": 1,
                   "at": int((now - timedelta(days=d)).timestamp() * 1000)} for d in (2, 9, 16, 23, 29)]
        body = {"events": events, "inventory": [{"name": "Rice", "unit": "g", "quantity": 500}], "explain": False}
        r = c.post("/api/ai/predictions", body, format="json")
        self.assertEqual(r.status_code, 200)
        row = r.json()["predictions"][0]
        self.assertEqual(row["unit"], "kg")
        self.assertEqual(row["current_quantity"], 0.5)

    def test_cooked_food_is_forecast_like_anything_else(self):
        c = self.login("alice")
        now = datetime.now(dt_tz.utc)
        events = [{"name": "Chicken biryani", "category": "cooked", "unit": "pack", "quantity": 1,
                   "at": int((now - timedelta(days=d)).timestamp() * 1000)} for d in (2, 9, 16, 23, 29)]
        r = c.post("/api/ai/predictions", {"events": events, "inventory": [], "explain": False}, format="json")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["predictions"][0]["item_name"], "Chicken biryani")


class MealPlanCookedTests(ApiTestCase):
    def test_cooked_food_is_not_an_ingredient(self):
        c = self.login("alice")
        with mock.patch("meals.planner.generate", return_value={}) as gen:
            r = c.post("/api/ai/meal-plan", {"inventory": [
                {"name": "Rice", "unit": "kg", "quantity": 2, "category": "Pantry"},
                {"name": "Biryani", "unit": "pack", "quantity": 1, "category": "Cooked food"},
                {"name": "Daal", "unit": "pack", "quantity": 1, "category": "cooked"},
            ]}, format="json")
        self.assertEqual(r.status_code, 200)
        names = [i.item_name for i in gen.call_args.args[0]]
        self.assertEqual(names, ["Rice"])

    def test_only_cooked_food_is_insufficient_inventory(self):
        c = self.login("alice")
        r = c.post("/api/ai/meal-plan", {"inventory": [
            {"name": "Biryani", "unit": "pack", "quantity": 1, "category": "Cooked food"}]}, format="json")
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.json()["error"], "Insufficient inventory for meal planning")

    def test_prepared_dish_name_rule_still_holds_without_a_category(self):
        c = self.login("alice")
        with mock.patch("meals.planner.generate", return_value={}) as gen:
            c.post("/api/ai/meal-plan", {"inventory": [
                {"name": "Rice", "unit": "kg", "quantity": 2},
                {"name": "Chicken Karahi", "unit": "pack", "quantity": 1},
            ]}, format="json")
        self.assertEqual([i.item_name for i in gen.call_args.args[0]], ["Rice"])


class SnapshotAndUnitHardeningTests(ApiTestCase):
    def test_huge_event_quantities_are_ignored_not_a_crash(self):
        c = self.login("alice")
        now = datetime.now(dt_tz.utc)
        ev = lambda q, d: {"name": "Rice", "unit": "kg", "quantity": q,
                           "at": int((now - timedelta(days=d)).timestamp() * 1000)}
        body = {"events": [ev(1e308, 2), ev(1e308, 9), ev(1, 16), ev(1, 23), ev(1, 29)], "inventory": [], "explain": False}
        r = c.post("/api/ai/predictions", body, format="json")
        self.assertIn(r.status_code, (200, 422))

    def test_huge_expiry_days_do_not_crash_the_meal_plan(self):
        c = self.login("alice")
        with mock.patch("meals.planner.generate", return_value={}):
            r = c.post("/api/ai/meal-plan", {"inventory": [
                {"name": "Rice", "unit": "kg", "quantity": 1, "expires_in_days": 10 ** 12}]}, format="json")
        self.assertEqual(r.status_code, 200)

    def test_unknown_unit_is_rejected_on_create_and_update(self):
        c = self.login("alice")
        gid = c.post("/api/groups/create", {"group_name": "Home"}, format="json").json()["group_id"]
        r = c.post("/api/inventory/add", {"group_id": gid, "item_name": "x", "quantity": "1", "unit": "furlong"}, format="json")
        self.assertEqual(r.status_code, 400)
        ok = c.post("/api/inventory/add", {"group_id": gid, "item_name": "x", "quantity": "1", "unit": "kg"}, format="json")
        item = ok.json()["item_id"]
        self.assertEqual(c.put(f"/api/inventory/{item}", {"unit": "furlong"}, format="json").status_code, 400)
