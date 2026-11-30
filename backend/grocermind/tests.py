import os
import subprocess
import sys

from django.conf import settings
from django.test import SimpleTestCase


class ProductionSecretKeyTests(SimpleTestCase):
    """With DJANGO_DEBUG off the server must refuse to start on a weak secret key."""

    def load_settings(self, key):
        env = {
            **os.environ,
            "DJANGO_DEBUG": "0",
            "DJANGO_SECRET_KEY": key,
            "DJANGO_SETTINGS_MODULE": "grocermind.settings",
        }
        # Keep the child independent of the developer's shell and real keys.
        for name in ("DJANGO_TESTING", "DATABASE_URL", "POSTGRES_DB", "RAILWAY_PUBLIC_DOMAIN"):
            env.pop(name, None)
        env.update(ANTHROPIC_API_KEY="", GROQ_API_KEY="", GEMINI_API_KEY="")
        return subprocess.run(
            [sys.executable, "-c", "import grocermind.settings"],
            env=env,
            cwd=settings.BASE_DIR,
            capture_output=True,
            text=True,
            timeout=60,
        )

    def test_placeholder_and_short_keys_are_refused(self):
        for key in ("", "change-me", "dev-only-insecure-key", "short-key"):
            result = self.load_settings(key)
            self.assertNotEqual(result.returncode, 0, key)
            self.assertIn("ImproperlyConfigured", result.stderr)
            self.assertIn("DJANGO_SECRET_KEY", result.stderr)  # refused for this reason, not another

    def test_a_long_random_key_is_accepted(self):
        result = self.load_settings("k" * 50)
        self.assertEqual(result.returncode, 0, result.stderr)
