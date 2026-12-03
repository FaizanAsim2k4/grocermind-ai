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
# No default vision model: llama-4-scout returns 404 on our key, so photos use Gemini only.
GROQ_VISION_MODEL = os.environ.get("GROQ_VISION_MODEL", "")
GEMINI_API_KEY = os.environ.get("GEMINI_API_KEY", "")
GEMINI_MODEL = os.environ.get("GEMINI_MODEL", "gemini-3.8-flash")
# Tried in order when GEMINI_MODEL is busy (503 / stalls), comma separated. Both verified
# live on a receipt photo (about 4 s each); model availability changes minute to minute.
GEMINI_FALLBACK_MODEL = os.environ.get("GEMINI_FALLBACK_MODEL", "gemini-3.1-flash-lite,gemini-2.5-flash")
try:  # seconds per Gemini attempt; an empty or bad value must not stop the server starting
    GEMINI_TIMEOUT = max(1, int(os.environ.get("GEMINI_TIMEOUT") or 25))
except ValueError:
    GEMINI_TIMEOUT = 25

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
    "django.middleware.security.SecurityMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
]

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
    },
    "EXCEPTION_HANDLER": "grocermind.errors.api_exception_handler",
}

DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"
LANGUAGE_CODE = "en-us"
TIME_ZONE = "UTC"
USE_TZ = True

# Errors and Claude failures go to the console, where the host collects them.
LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "formatters": {"plain": {"format": "%(asctime)s %(levelname)s %(name)s: %(message)s"}},
    "handlers": {"console": {"class": "logging.StreamHandler", "formatter": "plain"}},
    "root": {"handlers": ["console"], "level": os.environ.get("LOG_LEVEL", "INFO")},
}
