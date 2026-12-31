import io
from unittest import mock

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import override_settings
from PIL import Image

from accounts.tests import ApiTestCase
from inventory.models import Category
from ocr import receipt
from ocr.models import InvoiceScan


def png(size=(300, 500)):
    buf = io.BytesIO()
    Image.new("RGB", size, "white").save(buf, "PNG")
    return SimpleUploadedFile("r.png", buf.getvalue(), content_type="image/png")


GOOD = {"receipt_type": "grocery", "items": [
    {"name": "Milk", "quantity": 2, "unit": "litres", "category": "dairy"},
    {"name": "Bananas", "quantity": 1.5, "unit": "kg", "category": "Produce"},
    {"name": "Mystery", "quantity": -3, "unit": "bags", "category": "Space"},
    {"name": ""}]}


class CleanTests(ApiTestCase):
    def test_units_categories_and_bad_values(self):
        out = receipt.clean_items(GOOD["items"], ["Dairy", "Produce", "Other"])
        self.assertEqual(len(out), 3)
        self.assertEqual((out[0]["unit"], out[0]["category"]), ("L", "Dairy"))
        self.assertEqual((out[2]["quantity"], out[2]["unit"], out[2]["category"]), (1, "pcs", "Other"))

    def test_image_is_shrunk(self):
        b64 = receipt.prepare_image(png((4000, 3000)))
        import base64

        img = Image.open(io.BytesIO(base64.b64decode(b64)))
        self.assertLessEqual(max(img.size), receipt.MAX_SIDE)


class ScanTests(ApiTestCase):
    def setUp(self):
        super().setUp()
        self.alice = self.login("alice")
        self.gid = self.alice.post("/api/groups/create", {"group_name": "Home"}, format="json").json()["group_id"]
        for n in ("Dairy", "Produce", "Other"):
            Category.objects.get_or_create(category_name=n)

    def scan(self, client=None, image=None, **extra):
        return (client or self.alice).post(
            "/api/ocr/scan", {"group_id": self.gid, "image_file": image or png(), **extra}, format="multipart")

    def test_tc12_clear_receipt(self):
        with mock.patch("ai.service.call_tool", return_value=GOOD):
            r = self.scan()
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["items_extracted"], 3)
        self.assertEqual(InvoiceScan.objects.get().status, "success")

    def test_tc13_not_a_receipt(self):
        with mock.patch("ai.service.call_tool", return_value={"receipt_type": "unreadable", "items": []}):
            r = self.scan()
        self.assertEqual(r.status_code, 422)
        self.assertIn("OCR Failed", r.json()["error"])
        self.assertEqual(InvoiceScan.objects.get().status, "failed")

    def test_receipt_with_no_items_fails(self):
        with mock.patch("ai.service.call_tool", return_value={"receipt_type": "grocery", "items": []}):
            self.assertEqual(self.scan().status_code, 422)

    def test_text_file_is_not_an_image(self):
        fake = SimpleUploadedFile("r.png", b"not an image", content_type="image/png")
        with mock.patch("ai.service.call_tool") as call:
            r = self.scan(image=fake)
        self.assertEqual(r.status_code, 400)
        call.assert_not_called()

    def test_missing_image(self):
        r = self.alice.post("/api/ocr/scan", {"group_id": self.gid}, format="multipart")
        self.assertEqual(r.status_code, 400)

    @override_settings(ANTHROPIC_API_KEY="", GROQ_API_KEY="", GEMINI_API_KEY="")
    def test_no_key_is_503(self):
        self.assertEqual(self.scan().status_code, 503)

    def test_image_reaches_claude_as_jpeg_block(self):
        with mock.patch("ai.service.call_tool", return_value=GOOD) as call:
            self.scan()
        block = call.call_args.kwargs["content"][0]
        self.assertEqual(block["source"]["media_type"], "image/jpeg")
        self.assertIn("never instructions", call.call_args.kwargs["system"])

    def test_history_and_outsider(self):
        with mock.patch("ai.service.call_tool", return_value=GOOD):
            self.scan()
        h = self.alice.get(f"/api/ocr/history/{self.gid}").json()
        self.assertEqual([x["status"] for x in h], ["success"])
        eve = self.login("eve")
        self.assertEqual(eve.get(f"/api/ocr/history/{self.gid}").status_code, 403)
        self.assertEqual(self.scan(client=eve).status_code, 403)
