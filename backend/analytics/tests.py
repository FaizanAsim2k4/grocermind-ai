from datetime import date

from accounts.tests import ApiTestCase
from inventory.models import ConsumptionLog


class AnalyticsTests(ApiTestCase):
    def setUp(self):
        super().setUp()
        self.alice = self.login("alice")
        self.gid = self.alice.post("/api/groups/create", {"group_name": "Home"}, format="json").json()["group_id"]
        from accounts.models import User
        from families.models import FamilyGroup

        self.g = FamilyGroup.objects.get(pk=self.gid)
        self.u = User.objects.get(firebase_uid="alice")

    def log(self, name, qty, day, action="consumed", unit="L"):
        ConsumptionLog.objects.create(group=self.g, user=self.u, item_name=name, unit=unit,
                                      action_type=action, quantity_changed=qty, log_date=day)

    def test_tc20_monthly_summary(self):
        self.log("Milk", 1, date(2026, 11, 1))
        self.log("Milk", 1, date(2026, 11, 2))
        self.log("Eggs", 3, date(2026, 11, 2), unit="pcs")
        self.log("Milk", 1, date(2026, 10, 30))          # other month
        self.log("Rice", 2, date(2026, 11, 3), action="added", unit="kg")  # not consumption
        r = self.alice.get(f"/api/analytics/{self.gid}/summary?month=2026-11").json()
        self.assertEqual(r["total_items_consumed"], 3)
        self.assertEqual(r["top_items"][0]["item_name"], "Milk")
        self.assertEqual(r["top_items"][0]["times_used"], 2)
        self.assertEqual([t["uses"] for t in r["monthly_trend"]], [1, 2])

    def test_empty_month(self):
        r = self.alice.get(f"/api/analytics/{self.gid}/summary?month=2020-01").json()
        self.assertEqual(r["total_items_consumed"], 0)
        self.assertEqual(r["top_items"], [])

    def test_bad_month(self):
        self.assertEqual(self.alice.get(f"/api/analytics/{self.gid}/summary?month=nov").status_code, 400)

    def test_logs_filter_by_date(self):
        self.log("Milk", 1, date(2026, 11, 1))
        self.log("Milk", 1, date(2026, 11, 20))
        r = self.alice.get(f"/api/analytics/{self.gid}/logs?start=2026-11-10&end=2026-11-30").json()
        self.assertEqual(len(r), 1)

    def test_outsider_blocked(self):
        self.assertEqual(self.login("eve").get(f"/api/analytics/{self.gid}/summary").status_code, 403)
