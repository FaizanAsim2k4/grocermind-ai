from datetime import timedelta

from django.utils import timezone

from accounts.tests import ApiTestCase
from families.models import FamilyGroup


class GroupTests(ApiTestCase):
    def make_group(self, c, name="Asim family"):
        r = c.post("/api/groups/create", {"group_name": name}, format="json")
        self.assertEqual(r.status_code, 201)
        return r.json()

    def test_create_returns_id_and_6_char_code(self):
        g = self.make_group(self.login("alice"))
        self.assertEqual(len(g["invite_code"]), 6)

    def test_create_needs_a_name(self):
        r = self.login("alice").post("/api/groups/create", {"group_name": " "}, format="json")
        self.assertEqual(r.status_code, 400)

    def test_tc21_member_joins_with_valid_code(self):
        g = self.make_group(self.login("alice"))
        bob = self.login("bob")
        r = bob.post("/api/groups/join", {"invite_code": g["invite_code"].lower()}, format="json")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["group_name"], "Asim family")
        members = bob.get(f"/api/groups/{g['group_id']}/members").json()
        self.assertEqual({m["role"] for m in members}, {"admin", "member"})

    def test_tc22_wrong_code(self):
        r = self.login("bob").post("/api/groups/join", {"invite_code": "ZZZZZZ"}, format="json")
        self.assertEqual(r.status_code, 404)
        self.assertEqual(r.json()["error"], "Invalid invite code")

    def test_tc22_expired_code_looks_the_same(self):
        g = self.make_group(self.login("alice"))
        FamilyGroup.objects.update(invite_expires_at=timezone.now() - timedelta(seconds=1))
        r = self.login("bob").post("/api/groups/join", {"invite_code": g["invite_code"]}, format="json")
        self.assertEqual(r.status_code, 404)
        self.assertEqual(r.json()["error"], "Invalid invite code")

    def test_joining_twice_does_not_duplicate(self):
        g = self.make_group(self.login("alice"))
        bob = self.login("bob")
        for _ in range(2):
            bob.post("/api/groups/join", {"invite_code": g["invite_code"]}, format="json")
        self.assertEqual(len(bob.get(f"/api/groups/{g['group_id']}/members").json()), 2)

    def test_outsider_cannot_see_group(self):
        g = self.make_group(self.login("alice"))
        r = self.login("eve").get(f"/api/groups/{g['group_id']}")
        self.assertEqual(r.status_code, 403)

    def test_missing_group_is_404(self):
        self.assertEqual(self.login("alice").get("/api/groups/999").status_code, 404)
