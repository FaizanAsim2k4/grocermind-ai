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


class GeminiTimeoutSettingTests(SimpleTestCase):
    """An empty or bad GEMINI_TIMEOUT (easy to do in a host dashboard) must not stop the server."""

    def timeout_for(self, value):
        env = {**os.environ, "DJANGO_DEBUG": "1", "GEMINI_TIMEOUT": value, "DJANGO_SETTINGS_MODULE": "grocermind.settings"}
        env.pop("DJANGO_TESTING", None)
        result = subprocess.run(
            [sys.executable, "-c", "import grocermind.settings as s; print(s.GEMINI_TIMEOUT)"],
            env=env,
            cwd=settings.BASE_DIR,
            capture_output=True,
            text=True,
            timeout=60,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return int(result.stdout.strip())

    def test_valid_empty_and_bad_values(self):
        self.assertEqual(self.timeout_for("40"), 40)
        self.assertEqual(self.timeout_for(""), 25)  # empty: default
        self.assertEqual(self.timeout_for("abc"), 25)  # not a number: default
        self.assertEqual(self.timeout_for("0"), 1)  # never below one second
