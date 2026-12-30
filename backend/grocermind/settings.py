import os
import sys
from pathlib import Path

try:
    from dotenv import load_dotenv
except ImportError:  # python-dotenv is optional
    load_dotenv = None

BASE_DIR = Path(__file__).resolve().parent.parent
if load_dotenv:
    load_dotenv(BASE_DIR / ".env")

from django.core.exceptions import ImproperlyConfigured

DEBUG = os.environ.get("DJANGO_DEBUG", "1") == "1"
SECRET_KEY = os.environ.get("DJANGO_SECRET_KEY", "dev-only-insecure-key")
if not DEBUG and (SECRET_KEY in ("", "dev-only-insecure-key", "change-me") or len(SECRET_KEY) < 32):
    # Length rule also rejects the short placeholder from .env.example.
    raise ImproperlyConfigured("Set DJANGO_SECRET_KEY (at least 32 characters) when DJANGO_DEBUG is off.")

# DJANGO_ALLOWED_HOSTS for custom domains; Railway's own domains are added automatically
# (see hosts.py). A wrong list makes every request a bare "Bad Request (400)"; the host log
# line "Invalid HTTP_HOST header: ..." names the host to add.
from grocermind.hosts import allowed_hosts  # noqa: E402

ALLOWED_HOSTS = allowed_hosts(os.environ)

# Behind the host's HTTPS proxy the real scheme arrives in this header.
SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")

# The Flutter app signs in with Firebase; the API checks those ID tokens.
FIREBASE_PROJECT_ID = os.environ.get("FIREBASE_PROJECT_ID", "grocermind-ai")

# Claude API. Without a key the AI endpoints answer 503 and the app falls back
# to its on-device logic. The key lives only in .env on the server.
ANTHROPIC_API_KEY = os.environ.get("ANTHROPIC_API_KEY", "")
CLAUDE_MODEL = os.environ.get("CLAUDE_MODEL", "claude-sonnet-5-5")

# Free alternatives (open models). AI_PROVIDER: auto (Claude if its key is set,
# else the free ones), claude, or free.
AI_PROVIDER = os.environ.get("AI_PROVIDER", "auto")
GROQ_API_KEY = os.environ.get("GROQ_API_KEY", "")
GROQ_MODEL = os.environ.get("GROQ_MODEL", "openai/gpt-oss-120b")


def _number(name, default, cast, minimum):
    """A number from the environment. An empty or bad value (easy to type into a host
    dashboard) must not stop the server starting, so it falls back to the default."""
    try:
        return max(minimum, cast(os.environ.get(name) or default))
    except ValueError:
        return default


# The only Groq model on our key that accepts images (its input_modalities include "image").
# It reads receipts in ~1.5 s and is the fallback when Gemini is down. Set the variable to an
# empty value to switch the fallback off.
GROQ_VISION_MODEL = os.environ.get("GROQ_VISION_MODEL", "qwen/qwen3.8-27b")
# Groq limits that model to ~1000 output tokens a minute, so a larger request is refused.
GROQ_VISION_MAX_TOKENS = _number("GROQ_VISION_MAX_TOKENS", 800, int, 100)
GEMINI_API_KEY = os.environ.get("GEMINI_API_KEY", "")
# gemini-flash-lite-latest was the most reliable model on a receipt photo (5 of 6 reads, ~5 s);
# gemini-3.8-flash answered 503 (overloaded) or 429 (no quota) 6 of 6 times. Free capacity changes
# by the hour, so re-check with a few reads before relying on a model.
GEMINI_MODEL = os.environ.get("GEMINI_MODEL", "gemini-flash-lite-latest")
# Tried in order when GEMINI_MODEL keeps failing (comma separated). gemini-2.5-* now answers 404.
GEMINI_FALLBACK_MODEL = os.environ.get("GEMINI_FALLBACK_MODEL", "gemini-3.5-flash-lite,gemini-3.5-flash")
GEMINI_TIMEOUT = _number("GEMINI_TIMEOUT", 25, int, 1)  # seconds per Gemini attempt
# A busy model answers 503 (overloaded) or 429 (rate limited): try the same model again after a
# short pause before moving on. Timeouts are not retried (that would double the wait).
GEMINI_ATTEMPTS = _number("GEMINI_ATTEMPTS", 2, int, 1)
GEMINI_RETRY_DELAY = _number("GEMINI_RETRY_DELAY", 1.5, float, 0)  # seconds between attempts
# When Gemini still fails on a photo, try the Groq vision model before answering 502.
GEMINI_FALLBACK_TO_GROQ = os.environ.get("GEMINI_FALLBACK_TO_GROQ", "1").strip().lower() not in ("0", "false", "no", "off")
# The app waits 90 s for the server, so retries and fallbacks aim to finish inside this many
# seconds (10 of them kept back for Groq). Approximate: `requests` limits each connect and
# each read separately, so a pathological connection can run a little over.
AI_TOTAL_BUDGET = _number("AI_TOTAL_BUDGET", 75, int, 10)

if "test" in sys.argv or (DEBUG and os.environ.get("DJANGO_TESTING") == "1"):
    # Tests must never use real keys or call a real AI service. Set DJANGO_TESTING=1
    # when running tests with a runner other than `manage.py test`. It is ignored
    # when DJANGO_DEBUG is off, so it can never switch the AI off on a host.
    ANTHROPIC_API_KEY = GROQ_API_KEY = GEMINI_API_KEY = ""

INSTALLED_APPS = [
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "rest_framework",
    "accounts",
    "families",
    "inventory",
    "notifications",
    "analytics",
    "predictions",
    "meals",
    "ocr",
]

MIDDLEWARE = [
    "grocermind.request_log.RequestLogMiddleware",  # first, so it times everything below it
    "django.middleware.security.SecurityMiddleware",
    "django.middleware.gzip.GZipMiddleware",  # JSON compresses well; the app sends Accept-Encoding
    "grocermind.middleware.BodyLimitMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
]

# Request size limits (see grocermind/middleware.py). A receipt photo is capped at 6 MB in
# ocr/receipt.py; the rest of a multipart request is small. JSON snapshots from the app are
# well under 1 MB (500 items, 5000 usage events).
MAX_UPLOAD_REQUEST_BYTES = _number("MAX_UPLOAD_REQUEST_BYTES", 8 * 1024 * 1024, int, 1024)
MAX_JSON_REQUEST_BYTES = _number("MAX_JSON_REQUEST_BYTES", 2 * 1024 * 1024, int, 1024)
DATA_UPLOAD_MAX_MEMORY_SIZE = MAX_JSON_REQUEST_BYTES
X_FRAME_OPTIONS = "DENY"
SECURE_CONTENT_TYPE_NOSNIFF = True

ROOT_URLCONF = "grocermind.urls"
WSGI_APPLICATION = "grocermind.wsgi.application"
TEMPLATES = []

AUTH_USER_MODEL = "accounts.User"

if os.environ.get("DATABASE_URL"):  # hosted database (Railway, Render, ...)
    import dj_database_url

    DATABASES = {"default": dj_database_url.parse(os.environ["DATABASE_URL"], conn_max_age=60)}
elif os.environ.get("POSTGRES_DB"):
    DATABASES = {
        "default": {
            "ENGINE": "django.db.backends.postgresql",
            "NAME": os.environ["POSTGRES_DB"],
            "USER": os.environ.get("POSTGRES_USER", "postgres"),
            "PASSWORD": os.environ.get("POSTGRES_PASSWORD", ""),
            "HOST": os.environ.get("POSTGRES_HOST", "127.0.0.1"),
            "PORT": os.environ.get("POSTGRES_PORT", "5432"),
        }
    }
else:
    DATABASES = {
        "default": {
            "ENGINE": "django.db.backends.sqlite3",
            "NAME": BASE_DIR / "db.sqlite3",
        }
    }

REST_FRAMEWORK = {
    "DEFAULT_AUTHENTICATION_CLASSES": ["accounts.authentication.FirebaseAuthentication"],
    "DEFAULT_PERMISSION_CLASSES": ["rest_framework.permissions.IsAuthenticated"],
    "DEFAULT_RENDERER_CLASSES": ["rest_framework.renderers.JSONRenderer"],
    "DEFAULT_PARSER_CLASSES": [
        "rest_framework.parsers.JSONParser",
        "rest_framework.parsers.MultiPartParser",
    ],
    "DEFAULT_THROTTLE_RATES": {
        "ai": os.environ.get("AI_RATE_LIMIT", "40/hour"),
        "ai_day": os.environ.get("AI_DAILY_LIMIT", "150/day"),
        # Per client address, on top of the per-user limits (40/hour, 150/day), which are the real protection. This is generous
        # on purpose: if the proxy hop count is ever wrong, everyone shares one address: one phone or script that signs in
        # with many accounts still cannot drain the free Gemini / Groq quota.
        "ai_ip": os.environ.get("AI_IP_RATE_LIMIT", "600/hour"),
    },
    "EXCEPTION_HANDLER": "grocermind.errors.api_exception_handler",
}

DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"
LANGUAGE_CODE = "en-us"
TIME_ZONE = "UTC"
USE_TZ = True

# REQUEST_LOG=0 switches the one-line-per-request log off.
REQUEST_LOG = os.environ.get("REQUEST_LOG", "1").strip().lower() not in ("0", "false", "no", "off")

# Errors and Claude failures go to the console, where the host collects them.
LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "formatters": {
        "plain": {"format": "%(asctime)s %(levelname)s %(name)s: %(message)s"},
        "bare": {"format": "%(message)s"},
    },
    "handlers": {
        "console": {"class": "logging.StreamHandler", "formatter": "plain"},
        # stdout, so the host does not label every request line as an error (stderr)
        "request": {"class": "logging.StreamHandler", "formatter": "bare", "stream": "ext://sys.stdout"},
    },
    "root": {"handlers": ["console"], "level": os.environ.get("LOG_LEVEL", "INFO")},
    # One bare JSON line per request (no timestamp prefix: the host adds its own).
    "loggers": {"grocermind.request": {"handlers": ["request"], "level": "INFO", "propagate": False}},
}

# ---------------------------------------------------------------- production only
# Local development (DJANGO_DEBUG=1, plain http) is not affected by anything below.
if not DEBUG:
    # The app sends a Firebase token header, not cookies, so these are belt and braces.
    SESSION_COOKIE_SECURE = True
    CSRF_COOKIE_SECURE = True
    # Railway ends HTTPS at its proxy (SECURE_PROXY_SSL_HEADER above). Its health check calls
    # the container over plain http, so /api/health must not be redirected or the deploy fails.
    # DJANGO_SSL_REDIRECT=0 switches the redirect off if it ever causes trouble.
    SECURE_SSL_REDIRECT = os.environ.get("DJANGO_SSL_REDIRECT", "1").strip() != "0"
    SECURE_REDIRECT_EXEMPT = [r"^api/health$"]
    # Small on purpose: one hour. Raise it only once HTTPS is known to work everywhere.
    SECURE_HSTS_SECONDS = _number("DJANGO_HSTS_SECONDS", 3600, int, 0)
    # One proxy (Railway's edge) sits in front: DRF then takes the client address from the
    # right end of X-Forwarded-For (the part the proxy added), so a client cannot dodge the
    # per-IP limit by sending a fake header. DRF reads this from REST_FRAMEWORK, not from the
    # top level. If Railway ever puts a second proxy in front, set DJANGO_NUM_PROXIES=2.
    REST_FRAMEWORK["NUM_PROXIES"] = _number("DJANGO_NUM_PROXIES", 1, int, 0)
    # Rate-limit counters must be shared by the Gunicorn workers (the default in-memory cache is
    # per process, which would double every limit). A file cache needs no extra service. It is
    # reset on every deploy, which is acceptable for limits that last an hour or a day.
    CACHES = {
        "default": {
            "BACKEND": "django.core.cache.backends.filebased.FileBasedCache",
            "LOCATION": os.environ.get("DJANGO_CACHE_DIR", "/tmp/grocermind_cache"),
            # The default (300 files) deletes a third of the counters, other users' included, when
            # it is exceeded.
            "OPTIONS": {"MAX_ENTRIES": 20000},
        }
    }
