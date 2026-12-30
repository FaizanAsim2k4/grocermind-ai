import ast
import os
import subprocess
import sys

from django.conf import settings
from django.http.request import validate_host
from django.test import SimpleTestCase, TestCase, override_settings

from grocermind.hosts import RAILWAY_HEALTHCHECK, RAILWAY_SUFFIX, allowed_hosts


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


class AiNumberSettingsTests(SimpleTestCase):
    """The retry, budget and token settings are typed into a host dashboard: bad values are safe."""

    def value_of(self, name, value):
        env = {**os.environ, "DJANGO_DEBUG": "1", name: value, "DJANGO_SETTINGS_MODULE": "grocermind.settings"}
        env.pop("DJANGO_TESTING", None)
        result = subprocess.run(
            [sys.executable, "-c", f"import grocermind.settings as s; print(repr(s.{name}))"],
            env=env,
            cwd=settings.BASE_DIR,
            capture_output=True,
            text=True,
            timeout=60,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return ast.literal_eval(result.stdout.strip())  # a number or bool printed by our own child process

    def test_defaults_for_empty_and_bad_values(self):
        for name, default in (
            ("GEMINI_ATTEMPTS", 2),
            ("GEMINI_RETRY_DELAY", 1.5),
            ("AI_TOTAL_BUDGET", 75),
            ("GROQ_VISION_MAX_TOKENS", 800),
        ):
            self.assertEqual(self.value_of(name, ""), default, name)
            self.assertEqual(self.value_of(name, "abc"), default, name)

    def test_valid_values_are_used_and_floors_apply(self):
        self.assertEqual(self.value_of("GEMINI_ATTEMPTS", "3"), 3)
        self.assertEqual(self.value_of("GEMINI_ATTEMPTS", "0"), 1)  # at least one try
        self.assertEqual(self.value_of("GEMINI_RETRY_DELAY", "2"), 2.0)
        self.assertEqual(self.value_of("GEMINI_RETRY_DELAY", "-5"), 0)  # never negative
        self.assertEqual(self.value_of("AI_TOTAL_BUDGET", "1"), 10)  # leave room for one attempt
        self.assertEqual(self.value_of("GROQ_VISION_MAX_TOKENS", "500"), 500)

    def test_the_groq_fallback_switch_accepts_the_usual_spellings(self):
        for off in ("0", "false", "No", "OFF", " 0 "):
            self.assertIs(self.value_of("GEMINI_FALLBACK_TO_GROQ", off), False, off)
        for on in ("1", "", "yes", "true"):
            self.assertIs(self.value_of("GEMINI_FALLBACK_TO_GROQ", on), True, on)


LIVE_DOMAIN = "grocermind-ai-production.up.railway.app"


class AllowedHostsTests(SimpleTestCase):
    """A wrong host list makes every request a bare 400 ("Bad Request"), as happened on Railway."""

    def accepts(self, env, host):
        return validate_host(host, allowed_hosts(env))

    def test_local_defaults_when_nothing_is_set(self):
        hosts = allowed_hosts({})
        self.assertEqual(hosts, ["127.0.0.1", "localhost", "10.0.2.2"])
        self.assertTrue(self.accepts({}, "10.0.2.2"))  # the emulator
        self.assertFalse(self.accepts({}, LIVE_DOMAIN))  # not on Railway: nothing extra
        self.assertFalse(self.accepts({}, RAILWAY_HEALTHCHECK))

    def test_empty_setting_means_the_defaults_not_nothing(self):
        self.assertEqual(allowed_hosts({"DJANGO_ALLOWED_HOSTS": ""}), ["127.0.0.1", "localhost", "10.0.2.2"])
        self.assertEqual(allowed_hosts({"DJANGO_ALLOWED_HOSTS": " , "}), ["127.0.0.1", "localhost", "10.0.2.2"])

    def test_railway_with_its_public_domain_variable(self):
        env = {"RAILWAY_ENVIRONMENT": "production", "RAILWAY_PUBLIC_DOMAIN": LIVE_DOMAIN}
        self.assertTrue(self.accepts(env, LIVE_DOMAIN))
        self.assertTrue(self.accepts(env, RAILWAY_HEALTHCHECK))  # Railway's health check
        self.assertIn(LIVE_DOMAIN, allowed_hosts(env))

    def test_railway_without_the_public_domain_variable_is_the_live_bug(self):
        # RAILWAY_PUBLIC_DOMAIN never reached the app: the old code answered 400 here.
        env = {"RAILWAY_ENVIRONMENT": "production"}
        self.assertTrue(self.accepts(env, LIVE_DOMAIN))
        self.assertTrue(self.accepts(env, RAILWAY_HEALTHCHECK))
        self.assertIn(RAILWAY_SUFFIX, allowed_hosts(env))

    def test_any_railway_variable_counts_as_running_on_railway(self):
        for name in ("RAILWAY_ENVIRONMENT_NAME", "RAILWAY_PROJECT_ID", "RAILWAY_SERVICE_ID", "RAILWAY_DEPLOYMENT_ID"):
            self.assertTrue(self.accepts({name: "x"}, LIVE_DOMAIN), name)

    def test_an_empty_railway_variable_or_a_lookalike_name_does_not_count(self):
        self.assertFalse(self.accepts({"RAILWAY_ENVIRONMENT": ""}, LIVE_DOMAIN))
        self.assertFalse(self.accepts({"NOT_RAILWAY_X": "1", "MY_RAILWAY_VAR": "1"}, LIVE_DOMAIN))

    def test_strangers_are_still_refused_on_railway(self):
        env = {"RAILWAY_ENVIRONMENT": "production", "RAILWAY_PUBLIC_DOMAIN": LIVE_DOMAIN}
        # Django's leading-dot pattern also matches the bare "up.railway.app". That name is
        # Railway's and cannot be routed to this server, so it is not checked here.
        for host in ("evil.example.com", "railway.app", "railway.app.evil.com", f"{LIVE_DOMAIN}.evil.com"):
            self.assertFalse(self.accepts(env, host), host)

    def test_custom_domain_goes_in_the_setting_and_adds_to_railway_hosts(self):
        env = {"RAILWAY_ENVIRONMENT": "production", "DJANGO_ALLOWED_HOSTS": "api.myshop.example, localhost"}
        self.assertTrue(self.accepts(env, "api.myshop.example"))
        self.assertTrue(self.accepts(env, "localhost"))
        self.assertTrue(self.accepts(env, LIVE_DOMAIN))
        self.assertFalse(self.accepts(env, "10.0.2.2"))  # an explicit setting replaces the local defaults

    def test_static_url_with_scheme_and_path_is_reduced_to_the_host(self):
        env = {"RAILWAY_STATIC_URL": "https://Shop.Example.COM:8443/some/path"}
        self.assertIn("shop.example.com", allowed_hosts(env))

    def test_no_duplicates(self):
        env = {"RAILWAY_PUBLIC_DOMAIN": LIVE_DOMAIN, "DJANGO_ALLOWED_HOSTS": f"{LIVE_DOMAIN},{RAILWAY_HEALTHCHECK}"}
        hosts = allowed_hosts(env)
        self.assertEqual(len(hosts), len(set(hosts)))

    def test_wildcard_setting_is_kept(self):
        self.assertTrue(self.accepts({"DJANGO_ALLOWED_HOSTS": "*"}, "anything.example"))

    def test_pasted_values_are_cleaned_up(self):
        env = {"DJANGO_ALLOWED_HOSTS": "https://api.shop.example/v1, host.example:8000 , .example.org, [::1]"}
        hosts = allowed_hosts(env)
        self.assertEqual(hosts, ["api.shop.example", "host.example", ".example.org", "[::1]"])
        self.assertTrue(self.accepts(env, "api.shop.example"))
        self.assertTrue(self.accepts(env, "deep.sub.example.org"))  # leading dot kept as a wildcard


class HealthOnRailwayHostTests(TestCase):
    """End to end: the live URL's Host header reaches /api/health instead of a 400."""

    def get(self, hosts, host):
        with override_settings(ALLOWED_HOSTS=hosts):
            return self.client.get("/api/health", HTTP_HOST=host)

    def test_railway_domain_gets_the_health_answer(self):
        hosts = allowed_hosts({"RAILWAY_ENVIRONMENT": "production"})
        for host in (LIVE_DOMAIN, RAILWAY_HEALTHCHECK):
            response = self.get(hosts, host)
            self.assertEqual(response.status_code, 200, host)
            self.assertEqual(response.json()["status"], "ok")

    def test_unknown_host_still_gets_400(self):
        hosts = allowed_hosts({"RAILWAY_ENVIRONMENT": "production"})
        self.assertEqual(self.get(hosts, "evil.example.com").status_code, 400)
