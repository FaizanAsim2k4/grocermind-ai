from accounts.tests import ApiTestCase
from inventory.models import Category, ConsumptionLog
from notifications.models import Notification


class InventoryTests(ApiTestCase):
    def setUp(self):
        super().setUp()
        self.alice = self.login("alice")
        self.gid = self.alice.post("/api/groups/create", {"group_name": "Home"}, format="json").json()["group_id"]
        self.dairy = Category.objects.get_or_create(category_name="Dairy")[0]

    def add(self, c=None, **kw):
        body = {"group_id": self.gid, "item_name": "Milk", "quantity": "3", "unit": "L",
                "category_id": self.dairy.id, "low_stock_threshold": "1"}
        body.update(kw)
        return (c or self.alice).post("/api/inventory/add", body, format="json")

    def test_tc06_add_item_and_list(self):
        r = self.add()
        self.assertEqual(r.status_code, 201)
        items = self.alice.get(f"/api/inventory/{self.gid}").json()
        self.assertEqual(len(items), 1)
        self.assertEqual(items[0]["item_name"], "Milk")
        self.assertEqual(items[0]["category"], "Dairy")

    def test_add_validates(self):
        self.assertEqual(self.add(item_name="").status_code, 400)
        self.assertEqual(self.add(quantity="-1").status_code, 400)
        self.assertEqual(self.add(category_id=999).status_code, 400)

    def test_tc07_update_quantity_logs_consumption(self):
        item = self.add().json()["item_id"]
        r = self.alice.put(f"/api/inventory/{item}", {"quantity": "2"}, format="json")
        self.assertEqual(r.status_code, 200)
        log = ConsumptionLog.objects.filter(action_type="consumed").get()
        self.assertEqual(str(log.quantity_changed), "1.00")

    def test_increase_logs_added(self):
        item = self.add().json()["item_id"]
        self.alice.put(f"/api/inventory/{item}", {"quantity": "5"}, format="json")
        self.assertEqual(ConsumptionLog.objects.filter(action_type="added").count(), 2)

    def test_tc08_delete(self):
        item = self.add().json()["item_id"]
        r = self.alice.delete(f"/api/inventory/{item}")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(self.alice.get(f"/api/inventory/{self.gid}").json(), [])
        self.assertTrue(ConsumptionLog.objects.filter(action_type="removed").exists())

    def test_update_unknown_item_is_404(self):
        self.assertEqual(self.alice.put("/api/inventory/999", {"quantity": "1"}, format="json").status_code, 404)

    def test_tc09_low_stock_notifies_every_member_once_a_day(self):
        bob = self.login("bob")
        code = self.alice.get(f"/api/groups/{self.gid}")  # alice is member
        from families.models import FamilyGroup
        bob.post("/api/groups/join", {"invite_code": FamilyGroup.objects.get().invite_code}, format="json")
        item = self.add().json()["item_id"]
        self.assertEqual(Notification.objects.count(), 0)
        self.alice.put(f"/api/inventory/{item}", {"quantity": "0.5"}, format="json")
        self.assertEqual(Notification.objects.filter(type="low_stock").count(), 2)
        self.alice.put(f"/api/inventory/{item}", {"quantity": "0.25"}, format="json")
        self.assertEqual(Notification.objects.filter(type="low_stock").count(), 2)

    def test_adding_an_already_low_item_alerts(self):
        self.add(quantity="0.5")
        self.assertEqual(Notification.objects.filter(type="low_stock").count(), 1)

    def test_low_stock_endpoint(self):
        self.add(item_name="Rice", quantity="5", unit="kg")
        self.add(item_name="Eggs", quantity="1", unit="pcs")
        low = self.alice.get(f"/api/inventory/{self.gid}/low-stock").json()
        self.assertEqual([i["item_name"] for i in low], ["Eggs"])

    def test_outsiders_are_blocked(self):
        item = self.add().json()["item_id"]
        eve = self.login("eve")
        self.assertEqual(eve.get(f"/api/inventory/{self.gid}").status_code, 403)
        self.assertEqual(eve.put(f"/api/inventory/{item}", {"quantity": "9"}, format="json").status_code, 403)
        self.assertEqual(eve.delete(f"/api/inventory/{item}").status_code, 403)
        self.assertEqual(self.add(c=eve).status_code, 403)

    def test_categories(self):
        self.assertEqual(self.client.get("/api/categories").status_code, 200)
        r = self.alice.post("/api/categories/add", {"category_name": "Spices"}, format="json")
        self.assertEqual(r.status_code, 201)
        r = self.alice.post("/api/categories/add", {"category_name": "Spices"}, format="json")
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.json()["error"], "Already exists")
