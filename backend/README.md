# GrocerMind AI backend (Django REST + PostgreSQL)

Milestone 1: auth, groups, inventory, consumption logs, notifications, analytics.

## Run it (Windows PowerShell)
    cd backend
    python -m venv .venv
    .venv\Scripts\Activate.ps1
    pip install -r requirements.txt
    copy .env.example .env      # then edit .env (Postgres password)
    python manage.py migrate
    python manage.py runserver 0.0.0.0:8000

Android emulator reaches it at http://10.0.2.2:8000/api/

## Test
    python manage.py test

## Auth
Every endpoint except GET /api/categories needs `Authorization: Bearer <Firebase ID token>`.
The app calls POST /api/auth/session once after sign-in to create/read its profile.

## Endpoints (Phase 2 table)
POST /api/auth/session | GET,PATCH /api/auth/session
POST /api/groups/create | POST /api/groups/join | GET /api/groups/{id} | GET /api/groups/{id}/members
GET /api/inventory/{group_id} | POST /api/inventory/add | PUT,DELETE /api/inventory/{item_id} | GET /api/inventory/{group_id}/low-stock
GET /api/notifications/{user_id} | PATCH /api/notifications/{id}/read | DELETE /api/notifications/clear/{user_id}
GET /api/analytics/{group_id}/summary?month=YYYY-MM | GET /api/analytics/{group_id}/logs
GET /api/categories | POST /api/categories/add

## Milestone 2 – Claude features

Needs `ANTHROPIC_API_KEY` in `.env` (server only, never in the app or git). Without it the AI endpoints answer 503 `AINotConfigured`; predictions still work with template explanations.

| Endpoint | What it does |
|---|---|
| POST `/api/predictions/generate/{group_id}` | scikit-learn weekly forecast + Claude explanations (`{"guests": n}` optional) |
| GET `/api/predictions/{group_id}` | latest predictions |
| POST `/api/meals/generate` | 7-day plan from stock (`group_id`, `start_date`, `guests`, `preferences`) |
| GET `/api/meals/{group_id}` | latest meal plan |
| POST `/api/ocr/scan` | multipart `group_id` + `image_file`, Claude vision reads the receipt |
| GET `/api/ocr/history/{group_id}` | past scans |

AI calls are limited per user (`AI_RATE_LIMIT`, default 40/hour).

### Endpoints the mobile app uses (stateless)

The app keeps live data in Firestore, so it sends a snapshot with each request and nothing is stored.

| Endpoint | Body | Returns |
|---|---|---|
| POST `/api/ai/predictions` | `events`, `inventory`, `guests`, `household_size` | forecast + explanations (422 if not enough data) |
| POST `/api/ai/meal-plan` | `inventory`, `start_date`, `household_size`, `guests`, `preferences` | 7-day plan (400 if no stock) |
| POST `/api/ai/receipt` | multipart `image_file` | items to review (422 "OCR Failed") |

Real phone on Wi-Fi: add the PC's address to `DJANGO_ALLOWED_HOSTS` in `.env` and run `python manage.py runserver 0.0.0.0:8000`.

## Free AI providers (optional)
Set `GROQ_API_KEY` and/or `GEMINI_API_KEY` in `.env`. With `AI_PROVIDER=auto` (default) Claude is used when
`ANTHROPIC_API_KEY` is set, otherwise Groq answers text (meal plan, prediction explanation) and Gemini reads receipt photos.
`AI_PROVIDER=free` forces the free ones, `AI_PROVIDER=claude` forces Claude (503 if its key is missing). An unknown value logs a
warning and means `auto`. `/api/health` shows which provider is active (`ai_text_provider`, `ai_vision_provider`), never a key.

Photos: Gemini tries `GEMINI_MODEL`, then each model in `GEMINI_FALLBACK_MODEL` (comma separated, default
`gemini-3.1-flash-lite,gemini-2.5-flash`), each attempt waiting at most `GEMINI_TIMEOUT` (default 25 s, minimum 1; an empty or bad value means 25), because models are often busy.
A rejected key or request (400/401/403) is not retried on another model. The same failover applies to text calls
(predictions, meal plan) when Gemini is the only provider configured. Groq reads photos only if `GROQ_VISION_MODEL` is set (empty by default: none on our key).

**Privacy:** with the free providers, household snapshots and receipt photos are sent to Groq and Google (Gemini). Free tiers
may keep or use inputs to improve their models. Claude is the default for that reason; mention this in the project report.

## Production
The Docker image sets `DJANGO_DEBUG=0`. On the host set `DJANGO_SECRET_KEY` (at least 32 random characters, for example from
`python -c "import secrets; print(secrets.token_urlsafe(50))"`; the server refuses to start without it),
`DJANGO_ALLOWED_HOSTS` if needed, and the AI key(s). Keys go only in the host's variables, never in git.
Allowed hosts: on Railway the generated `*.up.railway.app` domains and Railway's health-check host are accepted
automatically. Add a custom domain (comma separated) to `DJANGO_ALLOWED_HOSTS`; setting it replaces the local defaults
(`127.0.0.1,localhost,10.0.2.2`). If every request answers a bare "Bad Request (400)", the host is not allowed: the Railway
log line `Invalid HTTP_HOST header: '...'` names it.
`DJANGO_TESTING=1` only matters for local test runners other than `manage.py test` and is ignored when `DJANGO_DEBUG` is off.
