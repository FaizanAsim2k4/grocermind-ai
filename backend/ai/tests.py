from django.test import SimpleTestCase, override_settings
from rest_framework.exceptions import APIException

from ai import service


class ServiceTests(SimpleTestCase):
    @override_settings(ANTHROPIC_API_KEY="")
    def test_no_key_raises_503_without_calling_anything(self):
        with self.assertRaises(APIException) as cm:
            service.call_tool(system="s", content="c", tool_name="t", description="d", schema={})
        self.assertEqual(cm.exception.status_code, 503)
