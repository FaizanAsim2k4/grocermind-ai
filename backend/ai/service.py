"""The only place that talks to an AI service.

Everything else calls call_tool() and gets back a dict. Which service answers
depends on the keys in the server environment:

  claude  - Anthropic API, forced tool use (structured JSON)      ANTHROPIC_API_KEY
  groq    - open Llama models through Groq's free API, JSON mode  GROQ_API_KEY
  gemini  - Google Gemini, JSON mode, reads receipt photos        GEMINI_API_KEY

AI_PROVIDER=auto (default) uses Claude when its key is set, otherwise the free
services. AI_PROVIDER=claude or AI_PROVIDER=free forces one family. For photos
the free family prefers Gemini, then Groq's vision model.

Every failure becomes AIError (502) and a missing key becomes AINotConfigured
(503); the app then falls back to its on-phone logic. Tests replace call_tool,
and nothing here runs without a key."""
import json
import logging
import re
import time

import requests
from django.conf import settings
from rest_framework.exceptions import APIException

logger = logging.getLogger(__name__)

GROQ_URL = "https://api.groq.com/openai/v1/chat/completions"
GEMINI_URL = "https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
# Bad request / bad key / forbidden: another Gemini model would answer the same way.
NOT_WORTH_RETRYING = (400, 401, 403)
# Overloaded / rate limited: the same model often answers a second later.
RETRY_STATUSES = (503, 429)
# Below this many seconds left in the budget a new attempt is not started.
MIN_SECONDS_FOR_ATTEMPT = 3
# Seconds of the budget kept back for Groq's vision model: it matters most exactly when
# Gemini hangs, which is when the time would otherwise all be used up.
GROQ_RESERVE = 10
# No retry pause is ever longer than this, whatever GEMINI_RETRY_DELAY says.
MAX_RETRY_DELAY = 10.0


class AINotConfigured(APIException):
    status_code = 503
    default_detail = "AI service is not configured"
    default_code = "ai_not_configured"


class AIError(APIException):
    status_code = 502
    default_detail = "AI service error, please try again"
    default_code = "ai_error"
    upstream_status = None  # HTTP status the AI service answered with, when there was one


# ------------------------------------------------------------ provider choice

PROVIDER_CHOICES = ("auto", "claude", "free")
_warned_choices = set()


def _has(name):
    return bool(getattr(settings, name, ""))


def pick_provider(*, image=False):
    """'claude', 'groq', 'gemini' or None."""
    choice = (getattr(settings, "AI_PROVIDER", "auto") or "auto").strip().lower()
    if choice not in PROVIDER_CHOICES:
        if choice not in _warned_choices:
            _warned_choices.add(choice)
            logger.warning("Unknown AI_PROVIDER %r (use auto, claude or free); using auto", choice)
        choice = "auto"
    if choice in ("auto", "claude") and _has("ANTHROPIC_API_KEY"):
        return "claude"
    if choice == "claude":
        return None
    if image:
        if _has("GEMINI_API_KEY"):
            return "gemini"
        # Groq reads photos only when a vision model is configured (none on our key today).
        return "groq" if _has("GROQ_API_KEY") and _has("GROQ_VISION_MODEL") else None
    if _has("GROQ_API_KEY"):
        return "groq"
    return "gemini" if _has("GEMINI_API_KEY") else None


def is_configured():
    return pick_provider() is not None or pick_provider(image=True) is not None


def _has_image(content):
    return isinstance(content, list) and any(isinstance(b, dict) and b.get("type") == "image" for b in content)


# ------------------------------------------------------------------- entry

def call_tool(*, system, content, tool_name, description, schema, max_tokens=3000, timeout=60):
    """Asks the AI and returns its answer as a dict. `content` is a string or a
    list of blocks (text, and image for receipts). The caller validates the
    dict, because open models do not follow a schema as strictly as Claude."""
    image = _has_image(content)
    provider = pick_provider(image=image)
    if provider is None:
        raise AINotConfigured()
    if provider == "claude":
        return _claude(system, content, tool_name, description, schema, max_tokens, timeout)
    if provider == "groq":
        return _groq(system, content, description, schema, max_tokens, timeout, image)
    deadline = time.monotonic() + getattr(settings, "AI_TOTAL_BUDGET", 75)
    can_fall_back = image and _groq_vision_available()
    gemini_deadline = deadline - GROQ_RESERVE if can_fall_back else deadline
    try:
        return _gemini(system, content, description, schema, max_tokens, timeout, gemini_deadline)
    except AIError as exc:
        if not can_fall_back:
            raise
        # Gemini is down or refusing: Groq's vision model reads receipts too (about 1.5 s). This
        # includes a Gemini 400 (which Gemini also uses for a bad API key): the server still
        # refuses a non-grocery picture, because read_receipt needs receipt_type to be grocery.
        logger.warning("Gemini failed (%s), trying the Groq vision model", exc.upstream_status or "no status")
        left = _remaining(deadline)
        if left < MIN_SECONDS_FOR_ATTEMPT:
            raise
        cap = getattr(settings, "GROQ_VISION_MAX_TOKENS", 800)
        return _groq(system, content, description, schema, min(max_tokens, cap), min(timeout, left), True)


def _remaining(deadline):
    return deadline - time.monotonic()


def _groq_vision_available():
    return (
        bool(getattr(settings, "GEMINI_FALLBACK_TO_GROQ", True))
        and _has("GROQ_API_KEY")
        and _has("GROQ_VISION_MODEL")
    )


# ------------------------------------------------------------------ claude

def _claude(system, content, tool_name, description, schema, max_tokens, timeout):
    try:
        import anthropic

        # max_retries=0: the SDK would otherwise retry up to twice, tripling the wait past Gunicorn's
        # timeout. The app has an on-phone fallback, so a quick failure is better.
        client = anthropic.Anthropic(api_key=settings.ANTHROPIC_API_KEY, timeout=timeout, max_retries=0)
        resp = client.messages.create(
            model=settings.CLAUDE_MODEL,
            max_tokens=max_tokens,
            system=system,
            tools=[{"name": tool_name, "description": description, "input_schema": schema}],
            tool_choice={"type": "tool", "name": tool_name},
            messages=[{"role": "user", "content": content}],
        )
    except Exception as exc:  # network, quota, bad key...
        # Class and status only: the SDK message can quote parts of the request.
        logger.error("Claude API call failed: %s (status %s)", type(exc).__name__, getattr(exc, "status_code", "n/a"))
        raise AIError() from exc
    for block in resp.content:
        if getattr(block, "type", "") == "tool_use" and block.name == tool_name:
            return dict(block.input)
    raise AIError("AI returned no structured answer")


# -------------------------------------------------------------- free models

def _instructions(description, schema):
    return (
        f"{description}\nReply with ONE JSON object only: no markdown, no commentary. "
        f"It must match this JSON schema:\n{json.dumps(schema)}"
    )


def _parse_json(text, who):
    """Open models sometimes wrap JSON in ```fences``` or add a sentence."""
    text = (text or "").strip()
    text = re.sub(r"^```(?:json)?\s*|\s*```$", "", text, flags=re.IGNORECASE)
    start, end = text.find("{"), text.rfind("}")
    if start == -1 or end <= start:
        logger.error("%s returned no JSON object", who)
        raise AIError("AI returned no structured answer")
    try:
        data = json.loads(text[start : end + 1])
    except ValueError as exc:
        logger.error("%s returned invalid JSON", who)
        raise AIError("AI returned no structured answer") from exc
    if not isinstance(data, dict):
        raise AIError("AI returned no structured answer")
    return data


def _error_summary(resp):
    """The provider's own error message, never the raw body: a body can echo the
    prompt (household data, receipt text) back to us."""
    try:
        err = resp.json().get("error")
    except (ValueError, AttributeError):
        err = None
    if isinstance(err, dict):
        detail = err.get("message") or err.get("status") or err.get("code")
    else:
        detail = err if isinstance(err, str) else None
    if not detail:
        return "no error message"
    text = str(detail)
    for name in ("ANTHROPIC_API_KEY", "GROQ_API_KEY", "GEMINI_API_KEY"):
        key = getattr(settings, name, "")
        # A provider may quote the key it rejected. Only configured keys of 8+ characters
        # are redacted (shorter ones would mangle ordinary words); the 200-character cap is the backstop.
        if len(key) >= 8:
            text = text.replace(key, "[key]")
    return text[:200]


def _post(who, url, headers, body, timeout):
    try:
        resp = requests.post(url, headers=headers, json=body, timeout=timeout)
    except requests.RequestException as exc:
        logger.error("%s request failed: %s", who, type(exc).__name__)
        raise AIError() from exc
    if resp.status_code != 200:
        # The error message explains quota / bad key / unknown model.
        logger.error("%s answered %s: %s", who, resp.status_code, _error_summary(resp))
        error = AIError()
        error.upstream_status = resp.status_code
        raise error
    try:
        return resp.json()
    except ValueError as exc:
        raise AIError() from exc


def _groq(system, content, description, schema, max_tokens, timeout, image):
    if isinstance(content, str):
        user = content
    else:
        user = []
        for block in content:
            if block.get("type") == "image":
                src = block["source"]
                url = f"data:{src['media_type']};base64,{src['data']}"
                user.append({"type": "image_url", "image_url": {"url": url}})
            else:
                user.append({"type": "text", "text": block.get("text", "")})
    body = {
        "model": settings.GROQ_VISION_MODEL if image else settings.GROQ_MODEL,
        "messages": [
            {"role": "system", "content": f"{system}\n\n{_instructions(description, schema)}"},
            {"role": "user", "content": user},
        ],
        "response_format": {"type": "json_object"},
        "temperature": 0.3,
        "max_completion_tokens": max_tokens,
    }
    headers = {"Authorization": f"Bearer {settings.GROQ_API_KEY}", "Content-Type": "application/json"}
    data = _post("Groq", GROQ_URL, headers, body, timeout)
    try:
        text = data["choices"][0]["message"]["content"]
    except (KeyError, IndexError, TypeError) as exc:
        raise AIError("AI returned no structured answer") from exc
    return _parse_json(text, "Groq")


def _gemini(system, content, description, schema, max_tokens, timeout, deadline=None):
    """Tries GEMINI_MODEL, then each model in GEMINI_FALLBACK_MODEL (comma separated).

    A busy model answers 503 or 429, so the same model is tried again after
    GEMINI_RETRY_DELAY seconds (GEMINI_ATTEMPTS tries in all) before moving on. A timeout is
    not retried on the same model: that would double the wait. A rejected key or request
    (400/401/403) is not retried at all: the next model would answer the same way and only use
    up quota. Each attempt waits at most GEMINI_TIMEOUT seconds, and no attempt starts once
    the overall `deadline` is nearly reached. Applies to text calls too when Gemini is the
    only provider."""
    models = []
    fallbacks = str(getattr(settings, "GEMINI_FALLBACK_MODEL", "") or "").split(",")
    for name in [settings.GEMINI_MODEL, *fallbacks]:
        name = name.strip()
        if name and name not in models:
            models.append(name)
    per_try = min(timeout, getattr(settings, "GEMINI_TIMEOUT", 25))
    attempts = max(1, min(int(getattr(settings, "GEMINI_ATTEMPTS", 2)), 4))
    delay = min(max(0.0, float(getattr(settings, "GEMINI_RETRY_DELAY", 1.5))), MAX_RETRY_DELAY)
    error = AIError()
    for i, model in enumerate(models):
        for attempt in range(attempts):
            left = _remaining(deadline) if deadline is not None else None
            if left is not None and left < MIN_SECONDS_FOR_ATTEMPT:
                logger.warning("Gemini: out of time (%.0f s left), giving up", left)
                raise error
            try:
                return _gemini_once(
                    model, system, content, description, schema, max_tokens,
                    per_try if left is None else min(per_try, left),
                )
            except AIError as exc:
                error = exc
                if exc.upstream_status in NOT_WORTH_RETRYING:
                    raise error
                # Retry only if the pause plus a real attempt still fits in the budget.
                fits = deadline is None or _remaining(deadline) - delay >= MIN_SECONDS_FOR_ATTEMPT
                if exc.upstream_status in RETRY_STATUSES and attempt + 1 < attempts and fits:
                    logger.warning(
                        "Gemini model %s answered %s, trying it again in %.1f s", model, exc.upstream_status, delay
                    )
                    time.sleep(delay)
                    continue
                break  # a timeout or an unreadable answer: go to the next model
        if i + 1 < len(models):
            logger.warning("Gemini model %s failed, trying %s", model, models[i + 1])
    raise error


def _gemini_once(model, system, content, description, schema, max_tokens, timeout):
    if isinstance(content, str):
        parts = [{"text": content}]
    else:
        parts = []
        for block in content:
            if block.get("type") == "image":
                src = block["source"]
                parts.append({"inline_data": {"mime_type": src["media_type"], "data": src["data"]}})
            else:
                parts.append({"text": block.get("text", "")})
    body = {
        "systemInstruction": {"parts": [{"text": f"{system}\n\n{_instructions(description, schema)}"}]},
        "contents": [{"role": "user", "parts": parts}],
        "generationConfig": {
            "responseMimeType": "application/json",
            "temperature": 0.2,
            "maxOutputTokens": max_tokens,
        },
    }
    headers = {"x-goog-api-key": settings.GEMINI_API_KEY, "Content-Type": "application/json"}
    url = GEMINI_URL.format(model=model)
    data = _post("Gemini", url, headers, body, timeout)
    if not isinstance(data, dict):
        raise AIError("AI returned no structured answer")
    if not data.get("candidates"):  # e.g. the prompt was blocked
        feedback = data.get("promptFeedback")
        reason = feedback.get("blockReason", "none") if isinstance(feedback, dict) else "none"
        logger.warning("Gemini returned no answer (block reason: %s)", reason)
        raise AIError("AI returned no structured answer")
    try:
        candidate = data["candidates"][0]
        text = "".join(p.get("text", "") for p in candidate["content"]["parts"])
    except (KeyError, IndexError, TypeError) as exc:
        raise AIError("AI returned no structured answer") from exc
    reason = candidate.get("finishReason")
    if reason not in (None, "STOP"):  # e.g. MAX_TOKENS: the JSON may be cut off
        logger.warning("Gemini finished with %s", reason)
    return _parse_json(text, "Gemini")
