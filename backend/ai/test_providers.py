import json
from types import SimpleNamespace
from unittest import mock

from django.test import SimpleTestCase, override_settings

from ai import service

SCHEMA = {"type": "object", "properties": {"x": {"type": "number"}}}
KEYS_OFF = dict(ANTHROPIC_API_KEY="", GROQ_API_KEY="", GEMINI_API_KEY="", AI_PROVIDER="auto")


class Reply:
    def __init__(self, body, status=200, text=None):
        self._body, self.status_code = body, status
        self.text = text if text is not None else json.dumps(body)

    def json(self):
        if isinstance(self._body, Exception):
            raise self._body
        return self._body


def groq_reply(text):
    return Reply({"choices": [{"message": {"content": text}}]})


def gemini_reply(text):
    return Reply({"candidates": [{"content": {"parts": [{"text": text}]}}]})


def call(content="hi"):
    return service.call_tool(system="SYS", content=content, tool_name="t", description="Do it.", schema=SCHEMA)


IMAGE = [
    {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": "QUJD"}},
    {"type": "text", "text": "read it"},
]


class ProviderChoiceTests(SimpleTestCase):
    @override_settings(**KEYS_OFF)
    def test_nothing_configured(self):
        self.assertIsNone(service.pick_provider())
        self.assertFalse(service.is_configured())
        with self.assertRaises(service.AINotConfigured):
            call()

    @override_settings(**{**KEYS_OFF, "GROQ_API_KEY": "g", "GEMINI_API_KEY": "m"})
    def test_free_text_prefers_groq_photos_prefer_gemini(self):
        self.assertEqual(service.pick_provider(), "groq")
        self.assertEqual(service.pick_provider(image=True), "gemini")

    @override_settings(**{**KEYS_OFF, "GROQ_API_KEY": "g", "GROQ_VISION_MODEL": "some-vision-model"})
    def test_photos_fall_back_to_groq_vision(self):
        self.assertEqual(service.pick_provider(image=True), "groq")

    @override_settings(**{**KEYS_OFF, "GROQ_API_KEY": "g", "GROQ_VISION_MODEL": ""})
    def test_groq_alone_without_a_vision_model_cannot_read_photos(self):
        self.assertIsNone(service.pick_provider(image=True))
        self.assertEqual(service.pick_provider(), "groq")  # text still works
        self.assertTrue(service.is_configured())

    @override_settings(**{**KEYS_OFF, "GEMINI_API_KEY": "m"})
    def test_gemini_alone_does_text_too(self):
        self.assertEqual(service.pick_provider(), "gemini")

    @override_settings(**{**KEYS_OFF, "ANTHROPIC_API_KEY": "a", "GROQ_API_KEY": "g"})
    def test_auto_prefers_claude(self):
        self.assertEqual(service.pick_provider(), "claude")
        self.assertEqual(service.pick_provider(image=True), "claude")

    @override_settings(**{**KEYS_OFF, "ANTHROPIC_API_KEY": "a", "GROQ_API_KEY": "g", "AI_PROVIDER": "free"})
    def test_free_forces_free_models(self):
        self.assertEqual(service.pick_provider(), "groq")

    @override_settings(**{**KEYS_OFF, "GROQ_API_KEY": "g", "AI_PROVIDER": "claude"})
    def test_claude_forced_but_no_key(self):
        self.assertIsNone(service.pick_provider())


@override_settings(
    **{
        **KEYS_OFF,
        "GROQ_API_KEY": "gsk_secret",
        "GEMINI_API_KEY": "AIza_secret",
        # Pinned so a GROQ_MODEL / GEMINI_MODEL in a developer's .env cannot change the result.
        "GROQ_MODEL": "openai/gpt-oss-120b",
        "GROQ_VISION_MODEL": "meta-llama/llama-4-scout-17b-16e-instruct",
        "GEMINI_MODEL": "gemini-3.8-flash",
        "GEMINI_FALLBACK_MODEL": "gemini-3.1-flash-lite, gemini-2.5-flash",
        "GEMINI_TIMEOUT": 25,
    }
)
class FreeModelTests(SimpleTestCase):
    def test_groq_text_request_and_answer(self):
        with mock.patch("ai.service.requests.post", return_value=groq_reply('{"x": 3}')) as post:
            self.assertEqual(call("plan please"), {"x": 3})
        url = post.call_args.args[0]
        body = post.call_args.kwargs["json"]
        self.assertEqual(url, service.GROQ_URL)
        self.assertEqual(post.call_args.kwargs["headers"]["Authorization"], "Bearer gsk_secret")
        self.assertEqual(body["response_format"], {"type": "json_object"})
        self.assertEqual(body["model"], "openai/gpt-oss-120b")
        self.assertIn("SYS", body["messages"][0]["content"])
        self.assertIn('"properties"', body["messages"][0]["content"])  # schema is in the prompt
        self.assertEqual(body["messages"][1]["content"], "plan please")
        self.assertNotIn("gsk_secret", json.dumps(body))
        self.assertNotIn("gsk_secret", url)

    def test_json_wrapped_in_fences_or_chatter_is_accepted(self):
        for text in ('```json\n{"x": 1}\n```', 'Sure! Here you go:\n{"x": 1}\nHope that helps.'):
            with mock.patch("ai.service.requests.post", return_value=groq_reply(text)):
                self.assertEqual(call(), {"x": 1})

    def test_garbage_answers_become_502(self):
        for text in ("no json here", "{broken", "[1, 2]", ""):
            with mock.patch("ai.service.requests.post", return_value=groq_reply(text)):
                with self.assertRaises(service.AIError):
                    call()
        with mock.patch("ai.service.requests.post", return_value=Reply({"unexpected": 1})):
            with self.assertRaises(service.AIError):
                call()

    def test_http_errors_become_502_without_leaking_the_key(self):
        # The provider quotes the key it rejected: neither the answer nor the log may show it.
        quoting = {"error": {"message": "Invalid API key gsk_secret"}}
        for status in (401, 404, 429, 500):
            with mock.patch("ai.service.requests.post", return_value=Reply(quoting, status, "quota")):
                with self.assertLogs("ai.service", level="ERROR") as logs:
                    with self.assertRaises(service.AIError) as cm:
                        call()
                self.assertEqual(cm.exception.status_code, 502)
                self.assertNotIn("gsk_secret", str(cm.exception.detail))
                text = "\n".join(logs.output)
                self.assertIn(str(status), text)
                self.assertNotIn("gsk_secret", text)
                self.assertIn("[key]", text)

    def test_error_body_that_is_not_an_object_still_gives_502(self):
        # Gemini sometimes answers errors as a JSON list.
        reply = Reply([{"error": {"message": "x"}}], 400, "[...]")
        with mock.patch("ai.service.requests.post", return_value=reply):
            with self.assertLogs("ai.service", level="ERROR") as logs:
                with self.assertRaises(service.AIError):
                    call(IMAGE)
        self.assertIn("no error message", "\n".join(logs.output))

    def test_gemini_blocked_prompt_logs_the_reason_not_the_content(self):
        data = {"promptFeedback": {"blockReason": "SAFETY"}}
        with mock.patch("ai.service.requests.post", return_value=Reply(data)):
            with self.assertLogs("ai.service", level="WARNING") as logs:
                with self.assertRaises(service.AIError):
                    call(IMAGE)
        self.assertIn("SAFETY", "\n".join(logs.output))

    def test_gemini_answer_that_is_not_an_object_is_502(self):
        with mock.patch("ai.service.requests.post", return_value=Reply([1, 2])):
            with self.assertRaises(service.AIError):
                call(IMAGE)

    def test_busy_gemini_model_falls_back_to_the_next_model(self):
        replies = [Reply({}, 503, "busy"), gemini_reply('{"x": 4}')]
        with mock.patch("ai.service.requests.post", side_effect=replies) as post:
            with self.assertLogs("ai.service", level="WARNING"):
                self.assertEqual(call(IMAGE), {"x": 4})
        urls = [c.args[0] for c in post.call_args_list]
        self.assertEqual(len(urls), 2)
        self.assertIn("gemini-3.8-flash", urls[0])
        self.assertIn("gemini-3.1-flash-lite", urls[1])

    def test_gemini_timeout_on_the_first_model_also_falls_back(self):
        import requests

        replies = [requests.ReadTimeout("slow"), gemini_reply('{"x": 6}')]
        with mock.patch("ai.service.requests.post", side_effect=replies) as post:
            self.assertEqual(call(IMAGE), {"x": 6})
        self.assertEqual(post.call_count, 2)

    def test_third_model_is_used_when_the_first_two_are_busy(self):
        replies = [Reply({}, 503, "busy"), Reply({}, 503, "busy"), gemini_reply('{"x": 9}')]
        with mock.patch("ai.service.requests.post", side_effect=replies) as post:
            self.assertEqual(call(IMAGE), {"x": 9})
        urls = [c.args[0] for c in post.call_args_list]
        self.assertEqual(len(urls), 3)
        self.assertIn("gemini-2.5-flash", urls[2])

    def test_every_gemini_model_busy_is_502_after_exactly_three_tries(self):
        with mock.patch("ai.service.requests.post", return_value=Reply({}, 503, "busy")) as post:
            with self.assertRaises(service.AIError) as cm:
                call(IMAGE)
        self.assertEqual(cm.exception.status_code, 502)
        self.assertEqual(post.call_count, 3)  # worst case 3 x 25 s, inside the app's 90 s wait

    @override_settings(GEMINI_FALLBACK_MODEL="gemini-3.8-flash, ,gemini-2.5-flash")
    def test_duplicates_and_blanks_in_the_fallback_list_are_ignored(self):
        with mock.patch("ai.service.requests.post", return_value=Reply({}, 503, "busy")) as post:
            with self.assertRaises(service.AIError):
                call(IMAGE)
        self.assertEqual(post.call_count, 2)

    def test_each_gemini_attempt_is_capped_so_two_fit_inside_the_apps_wait(self):
        with mock.patch("ai.service.requests.post", return_value=gemini_reply('{"x": 1}')) as post:
            call(IMAGE)  # call_tool's own default timeout is 60 s
        self.assertEqual(post.call_args.kwargs["timeout"], 25)

    @override_settings(GEMINI_FALLBACK_MODEL="")
    def test_no_fallback_model_means_a_single_try(self):
        with mock.patch("ai.service.requests.post", return_value=Reply({}, 503, "busy")) as post:
            with self.assertRaises(service.AIError):
                call(IMAGE)
        self.assertEqual(post.call_count, 1)

    @override_settings(GEMINI_FALLBACK_MODEL=None)
    def test_unset_fallback_setting_means_a_single_try(self):
        with mock.patch("ai.service.requests.post", return_value=Reply({}, 503, "busy")) as post:
            with self.assertRaises(service.AIError):
                call(IMAGE)
        self.assertEqual(post.call_count, 1)

    def test_rejected_key_or_request_is_not_retried_on_other_models(self):
        for status in (400, 401, 403):
            with mock.patch("ai.service.requests.post", return_value=Reply({}, status, "no")) as post:
                with self.assertRaises(service.AIError) as cm:
                    call(IMAGE)
            self.assertEqual(post.call_count, 1, status)  # a retry would only burn quota
            self.assertEqual(cm.exception.upstream_status, status)
            self.assertEqual(cm.exception.status_code, 502)

    def test_quota_missing_model_or_server_error_still_tries_the_next_model(self):
        for status in (404, 429, 500, 503):
            replies = [Reply({}, status, "x"), gemini_reply('{"x": 2}')]
            with mock.patch("ai.service.requests.post", side_effect=replies) as post:
                self.assertEqual(call(IMAGE), {"x": 2}, status)
            self.assertEqual(post.call_count, 2, status)

    def test_unreadable_answer_on_the_last_model_is_a_plain_502(self):
        replies = [Reply({}, 503, "busy"), gemini_reply("not json"), gemini_reply("still not json")]
        with mock.patch("ai.service.requests.post", side_effect=replies) as post:
            with self.assertRaises(service.AIError) as cm:
                call(IMAGE)
        self.assertEqual(post.call_count, 3)
        self.assertEqual(cm.exception.status_code, 502)
        self.assertIsNone(cm.exception.upstream_status)  # the model answered 200 with junk

    def test_every_attempt_uses_the_cap_not_just_the_last(self):
        replies = [Reply({}, 503, "busy"), gemini_reply('{"x": 1}')]
        with mock.patch("ai.service.requests.post", side_effect=replies) as post:
            call(IMAGE)
        self.assertEqual([c.kwargs["timeout"] for c in post.call_args_list], [25, 25])

    def test_a_callers_shorter_timeout_wins_over_the_cap(self):
        with mock.patch("ai.service.requests.post", return_value=gemini_reply('{"x": 1}')) as post:
            service.call_tool(
                system="SYS", content=IMAGE, tool_name="t", description="Do it.", schema=SCHEMA, timeout=10
            )
        self.assertEqual(post.call_args.kwargs["timeout"], 10)

    def test_network_failure_becomes_502(self):
        import requests

        with mock.patch("ai.service.requests.post", side_effect=requests.ConnectionError("down")):
            with self.assertRaises(service.AIError):
                call()

    def test_receipt_photo_goes_to_gemini_as_inline_data(self):
        with mock.patch("ai.service.requests.post", return_value=gemini_reply('{"x": 2}')) as post:
            self.assertEqual(call(IMAGE), {"x": 2})
        url, kwargs = post.call_args.args[0], post.call_args.kwargs
        self.assertIn("generativelanguage.googleapis.com", url)
        self.assertIn("gemini-3.8-flash", url)
        self.assertNotIn("AIza_secret", url)  # key travels in a header, not the address
        self.assertEqual(kwargs["headers"]["x-goog-api-key"], "AIza_secret")
        parts = kwargs["json"]["contents"][0]["parts"]
        self.assertEqual(parts[0], {"inline_data": {"mime_type": "image/jpeg", "data": "QUJD"}})
        self.assertEqual(parts[1], {"text": "read it"})
        self.assertEqual(kwargs["json"]["generationConfig"]["responseMimeType"], "application/json")

    @override_settings(GEMINI_API_KEY="")
    def test_photo_without_gemini_uses_groq_vision(self):
        with mock.patch("ai.service.requests.post", return_value=groq_reply('{"x": 5}')) as post:
            self.assertEqual(call(IMAGE), {"x": 5})
        body = post.call_args.kwargs["json"]
        self.assertEqual(body["model"], "meta-llama/llama-4-scout-17b-16e-instruct")
        self.assertEqual(body["messages"][1]["content"][0]["image_url"]["url"], "data:image/jpeg;base64,QUJD")

    def test_gemini_empty_candidates_is_502(self):
        with mock.patch("ai.service.requests.post", return_value=Reply({"candidates": []})):
            with self.assertRaises(service.AIError):
                call(IMAGE)

    def test_error_log_has_status_and_message_but_not_the_raw_body(self):
        body = {"error": {"message": "quota exceeded"}}
        reply = Reply(body, 429, "RAW BODY ECHOING THE HOUSEHOLD PROMPT")
        with mock.patch("ai.service.requests.post", return_value=reply):
            with self.assertLogs("ai.service", level="ERROR") as logs:
                with self.assertRaises(service.AIError):
                    call()
        text = "\n".join(logs.output)
        self.assertIn("429", text)
        self.assertIn("quota exceeded", text)
        self.assertNotIn("HOUSEHOLD PROMPT", text)

    def test_gemini_cut_off_answer_is_logged(self):
        data = {"candidates": [{"finishReason": "MAX_TOKENS", "content": {"parts": [{"text": '{"x": 1}'}]}}]}
        with mock.patch("ai.service.requests.post", return_value=Reply(data)):
            with self.assertLogs("ai.service", level="WARNING") as logs:
                self.assertEqual(call(IMAGE), {"x": 1})
        self.assertIn("MAX_TOKENS", "\n".join(logs.output))


class ClaudePathTests(SimpleTestCase):
    """Claude stays the default: forced tool use, model from CLAUDE_MODEL."""

    @staticmethod
    def client_returning(*blocks):
        client = mock.MagicMock()
        client.messages.create.return_value = SimpleNamespace(content=list(blocks))
        return client

    @override_settings(**{**KEYS_OFF, "ANTHROPIC_API_KEY": "a", "CLAUDE_MODEL": "claude-test"})
    def test_forced_tool_use_and_configured_model(self):
        client = self.client_returning(SimpleNamespace(type="tool_use", name="t", input={"x": 7}))
        with mock.patch("anthropic.Anthropic", return_value=client) as ctor:
            self.assertEqual(call(), {"x": 7})
        sent = client.messages.create.call_args.kwargs
        self.assertEqual(sent["model"], "claude-test")
        self.assertEqual(sent["tool_choice"], {"type": "tool", "name": "t"})
        self.assertEqual(sent["tools"][0]["name"], "t")
        self.assertEqual(sent["tools"][0]["input_schema"], SCHEMA)
        self.assertEqual(ctor.call_args.kwargs["api_key"], "a")

    @override_settings(**{**KEYS_OFF, "ANTHROPIC_API_KEY": "a", "GROQ_API_KEY": "g"})
    def test_claude_is_used_even_when_free_keys_exist(self):
        client = self.client_returning(SimpleNamespace(type="tool_use", name="t", input={"x": 1}))
        with mock.patch("anthropic.Anthropic", return_value=client), mock.patch("ai.service.requests.post") as post:
            self.assertEqual(call(), {"x": 1})
        post.assert_not_called()

    @override_settings(**{**KEYS_OFF, "ANTHROPIC_API_KEY": "a"})
    def test_claude_failure_becomes_502_and_logs_no_message(self):
        client = mock.MagicMock()
        client.messages.create.side_effect = RuntimeError("QUOTED PROMPT TEXT")
        # `_claude` imports anthropic inside the function, so patching the attribute works.
        # If that import moves to module level, patch `ai.service.anthropic` instead.
        with mock.patch("anthropic.Anthropic", return_value=client):
            with self.assertLogs("ai.service", level="ERROR") as logs:
                with self.assertRaises(service.AIError) as cm:
                    call()
        self.assertEqual(cm.exception.status_code, 502)
        text = "\n".join(logs.output)
        self.assertIn("RuntimeError", text)
        self.assertNotIn("QUOTED PROMPT TEXT", text)

    @override_settings(**{**KEYS_OFF, "ANTHROPIC_API_KEY": "a"})
    def test_answer_without_the_tool_block_is_502(self):
        client = self.client_returning(SimpleNamespace(type="text", text="hello"))
        with mock.patch("anthropic.Anthropic", return_value=client):
            with self.assertRaises(service.AIError):
                call()

    @override_settings(**{**KEYS_OFF, "GROQ_API_KEY": "g", "AI_PROVIDER": "claude"})
    def test_forced_claude_without_key_is_503_not_a_free_model(self):
        with mock.patch("ai.service.requests.post") as post:
            with self.assertRaises(service.AINotConfigured) as cm:
                call()
        self.assertEqual(cm.exception.status_code, 503)
        post.assert_not_called()


class ProviderSettingValueTests(SimpleTestCase):
    @override_settings(**{**KEYS_OFF, "ANTHROPIC_API_KEY": "a", "GROQ_API_KEY": "g", "AI_PROVIDER": " Free "})
    def test_value_is_trimmed_and_case_insensitive(self):
        self.assertEqual(service.pick_provider(), "groq")

    @override_settings(**{**KEYS_OFF, "ANTHROPIC_API_KEY": "a", "AI_PROVIDER": "frree"})
    def test_unknown_value_warns_once_and_means_auto(self):
        with mock.patch.object(service, "_warned_choices", set()):
            with self.assertLogs("ai.service", level="WARNING") as logs:
                self.assertEqual(service.pick_provider(), "claude")
                self.assertEqual(service.pick_provider(), "claude")
        self.assertEqual(len(logs.output), 1)
        self.assertIn("frree", logs.output[0])
