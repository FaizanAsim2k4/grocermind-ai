"""The only place that talks to the Claude API.

Everything else calls call_tool(), which forces Claude to answer through a tool
with a JSON schema, so replies are structured data and not free text. Tests
replace call_tool, and nothing here runs without an API key."""
import logging

from django.conf import settings
from rest_framework.exceptions import APIException

logger = logging.getLogger(__name__)


class AINotConfigured(APIException):
    status_code = 503
    default_detail = "AI service is not configured"
    default_code = "ai_not_configured"


class AIError(APIException):
    status_code = 502
    default_detail = "AI service error, please try again"
    default_code = "ai_error"


def call_tool(*, system, content, tool_name, description, schema, max_tokens=3000, timeout=60):
    """Asks Claude and returns the tool input (a dict). `content` is a string or
    a list of content blocks (for images)."""
    if not settings.ANTHROPIC_API_KEY:
        raise AINotConfigured()
    try:
        import anthropic

        client = anthropic.Anthropic(api_key=settings.ANTHROPIC_API_KEY, timeout=timeout)
        resp = client.messages.create(
            model=settings.CLAUDE_MODEL,
            max_tokens=max_tokens,
            system=system,
            tools=[{"name": tool_name, "description": description, "input_schema": schema}],
            tool_choice={"type": "tool", "name": tool_name},
            messages=[{"role": "user", "content": content}],
        )
    except Exception as exc:  # network, quota, bad key...
        logger.exception("Claude API call failed")
        raise AIError() from exc
    for block in resp.content:
        if getattr(block, "type", "") == "tool_use" and block.name == tool_name:
            return dict(block.input)
    raise AIError("AI returned no structured answer")
