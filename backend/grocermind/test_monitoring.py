import importlib.util
import json
import logging
import os
from unittest import mock

from django.db import connection
from django.test import Client, SimpleTestCase, TestCase, override_settings
from django.test.utils import CaptureQueriesContext

from accounts.tests import ApiTestCase

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def load_p95():
    spec = importlib.util.spec_from_file_location("p95", os.path.join(ROOT, "scripts", "p95.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class HealthTests(TestCase):
    def test_health_is_one_cheap_query_and_needs_no_login(self):
        with CaptureQueriesContext(connection) as ctx:
            r = Client().get("/api/health")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["database"], "ok")
        self.assertEqual(len(ctx), 1)
        self.assertEqual(ctx.captured_queries[0]["sql"], "SELECT 1")

    def test_health_is_503_when_the_database_is_down(self):
        """A failing health check is what stops Railway from replacing the working deploy."""
        with mock.patch("grocermind.views.connection.cursor", side_effect=Exception("db down")):
            r = Client().get("/api/health")
        self.assertEqual(r.status_code, 503)
        self.assertEqual(r.json()["status"], "degraded")
        self.assertEqual(r.json()["database"], "down")

    def test_health_never_leaks_a_key(self):
        with override_settings(GROQ_API_KEY="gsk_secret_value_123456", GEMINI_API_KEY="AIza_secret_value_123456"):
            text = Client().get("/api/health").content.decode()
        self.assertNotIn("secret_value", text)

    def test_railway_json_matches_the_health_check(self):
        cfg = json.load(open(os.path.join(ROOT, "backend", "railway.json"), encoding="utf-8"))
        deploy = cfg["deploy"]
        self.assertEqual(deploy["healthcheckPath"], "/api/health")
        self.assertGreaterEqual(deploy["healthcheckTimeout"], 60)
        self.assertEqual(deploy["restartPolicyType"], "ON_FAILURE")
        self.assertTrue(1 <= deploy["restartPolicyMaxRetries"] <= 5)


class RequestLogTests(ApiTestCase):
    def lines(self, call):
        with self.assertLogs("grocermind.request", level="INFO") as cm:
            response = call()
        return response, [json.loads(r.getMessage()) for r in cm.records]

    def test_one_json_line_per_request_without_query_or_secrets(self):
        c = self.login("alice")
        c.credentials(HTTP_AUTHORIZATION="Bearer token-alice")
        response, records = self.lines(lambda: c.get("/api/auth/session?email=alice@example.com&name=Alice"))
        self.assertEqual(len(records), 1)
        rec = records[0]
        self.assertEqual(set(rec), {"kind", "method", "path", "status", "ms"})
        self.assertEqual((rec["method"], rec["path"], rec["status"]), ("GET", "/api/auth/session", 200))
        text = json.dumps(rec)
        for secret in ("alice", "token", "Bearer", "example.com"):
            self.assertNotIn(secret, text)
        self.assertIsInstance(rec["ms"], float)

    def test_server_timing_header(self):
        response = Client().get("/api/health")
        self.assertRegex(response["Server-Timing"], r"^app;dur=\d+(\.\d)?$")

    def test_errors_and_rejections_are_logged_with_their_status(self):
        _, records = self.lines(lambda: Client().post("/api/ai/predictions", {}))
        self.assertEqual(records[0]["status"], 401)

    def test_an_unhandled_exception_is_logged_as_500(self):
        with mock.patch("grocermind.views.service.is_configured", side_effect=RuntimeError("boom")):
            with self.assertLogs("grocermind.request", level="INFO") as cm:
                with self.assertRaises(RuntimeError):
                    Client().get("/api/health")
        self.assertEqual(len(cm.records), 1)  # once, not twice
        self.assertEqual(json.loads(cm.records[0].getMessage())["status"], 500)

    def test_junk_paths_are_logged_as_unmatched_without_query_or_headers(self):
        c = Client(HTTP_AUTHORIZATION="Bearer token-secret")
        _, records = self.lines(lambda: c.get('/wp-admin/"}{"kind":"req"?password=hunter2'))
        self.assertEqual(records[0]["path"], "<unmatched>")
        self.assertEqual(records[0]["status"], 404)
        self.assertNotIn("hunter2", json.dumps(records))

    def test_the_log_goes_to_stdout_as_a_bare_line(self):
        import sys

        handler = logging.getLogger("grocermind.request").handlers[0]
        self.assertIs(handler.stream, sys.stdout)
        record = logging.LogRecord("grocermind.request", logging.INFO, "f", 1, '{"kind":"req"}', None, None)
        self.assertEqual(handler.format(record), '{"kind":"req"}')

    def test_can_be_switched_off(self):
        with override_settings(REQUEST_LOG=False):
            with self.assertNoLogs("grocermind.request", level="INFO"):
                Client().get("/api/health")



class P95ScriptTests(SimpleTestCase):
    def setUp(self):
        self.p95 = load_p95()

    def record(self, path, ms, status=200, method="GET"):
        return json.dumps({"kind": "req", "method": method, "path": path, "status": status, "ms": ms}, separators=(",", ":"))

    def test_percentiles_use_nearest_rank(self):
        values = [float(i) for i in range(1, 101)]
        self.assertEqual(self.p95.percentile(values, 50), 50)
        self.assertEqual(self.p95.percentile(values, 95), 95)
        self.assertEqual(self.p95.percentile(values, 99), 99)
        self.assertEqual(self.p95.percentile([7.0], 99), 7.0)
        self.assertEqual(self.p95.percentile([], 95), 0.0)

    def test_summary_per_endpoint_with_ids_merged(self):
        lines = [self.record(f"/api/inventory/{i}", float(i)) for i in range(1, 101)]
        lines += [self.record("/api/ai/receipt", 4000.0, 502, "POST"), self.record("/api/ai/receipt", 2000.0, 200, "POST")]
        summary = self.p95.summarize(self.p95.parse(lines))
        inv = summary["GET /api/inventory/{id}"]
        self.assertEqual((inv["count"], inv["p50"], inv["p95"], inv["p99"]), (100, 50, 95, 99))
        self.assertAlmostEqual(inv["avg"], 50.5)
        rec = summary["POST /api/ai/receipt"]
        self.assertEqual((rec["count"], rec["errors"], rec["p95"]), (2, 1, 4000.0))

    def test_a_brace_in_the_path_does_not_lose_the_record(self):
        lines = [self.record("/api/x}", 5.0), self.record("/{id}", 7.0)]
        summary = self.p95.summarize(self.p95.parse(lines))
        self.assertEqual(sorted(summary), ["GET /api/x}", "GET /{id}"])

    def test_railway_json_output_with_escaped_quotes(self):
        inner = self.record("/api/health", 3.0)
        line = json.dumps({"message": inner, "severity": "info", "timestamp": "2026-12-30T10:00:00Z"})
        summary = self.p95.summarize(self.p95.parse([line]))
        self.assertEqual(list(summary), ["GET /api/health"])

    def test_host_prefixes_and_other_log_lines_are_ignored(self):
        lines = [
            "2026-12-30T10:00:00.000000000Z [inf] " + self.record("/api/health", 3.5),
            "2026-12-30 10:00:01 INFO ai.service: Gemini failed",
            "not json {\"kind\":\"req\", broken",
            "",
        ]
        summary = self.p95.summarize(self.p95.parse(lines))
        self.assertEqual(list(summary), ["GET /api/health"])

    def test_report_text(self):
        lines = [self.record("/api/health", 2.0), self.record("/api/ai/receipt", 3000.0, method="POST")]
        text = self.p95.render(self.p95.summarize(self.p95.parse(lines)))
        self.assertIn("POST /api/ai/receipt", text)
        self.assertLess(text.index("/api/ai/receipt"), text.index("/api/health"))  # slowest first
        self.assertEqual(self.p95.render({}), "No request records found.")

    def test_min_count_hides_rare_endpoints(self):
        summary = self.p95.summarize(self.p95.parse([self.record("/a", 1.0)]))
        self.assertEqual(self.p95.render(summary, min_count=2), "No request records found.")
