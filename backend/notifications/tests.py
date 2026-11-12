from accounts.tests import ApiTestCase
from notifications.models import Notification


class NotificationTests(ApiTestCase):
    def setUp(self):
        super().setUp()
        self.alice = self.login("alice")
        self.bob = self.login("bob")
        from accounts.models import User

        self.a = User.objects.get(firebase_uid="alice")
        self.b = User.objects.get(firebase_uid="bob")
        for i in range(3):
            Notification.objects.create(user=self.a, type="low_stock", message=f"m{i}")
        Notification.objects.create(user=self.b, type="low_stock", message="bobs")

    def test_list_own(self):
        r = self.alice.get(f"/api/notifications/{self.a.id}")
        self.assertEqual(len(r.json()), 3)
        self.assertFalse(r.json()[0]["is_read"])

    def test_cannot_list_someone_elses(self):
        self.assertEqual(self.alice.get(f"/api/notifications/{self.b.id}").status_code, 403)

    def test_tc18_mark_read(self):
        n = Notification.objects.filter(user=self.a).first()
        r = self.alice.patch(f"/api/notifications/{n.id}/read")
        self.assertEqual(r.status_code, 200)
        n.refresh_from_db()
        self.assertTrue(n.is_read)

    def test_cannot_mark_someone_elses_read(self):
        n = Notification.objects.filter(user=self.b).first()
        self.assertEqual(self.alice.patch(f"/api/notifications/{n.id}/read").status_code, 404)

    def test_tc19_clear_all_only_mine(self):
        r = self.alice.delete(f"/api/notifications/clear/{self.a.id}")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(Notification.objects.filter(user=self.a).count(), 0)
        self.assertEqual(Notification.objects.filter(user=self.b).count(), 1)
