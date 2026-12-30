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

Photos: Gemini tries `GEMINI_MODEL` (default `gemini-flash-lite-latest`), then each model in `GEMINI_FALLBACK_MODEL`
(comma separated, default `gemini-3.5-flash-lite,gemini-3.5-flash`). Free capacity changes by the hour, so a model that
works today can answer 503 tomorrow: test a few reads before relying on one, and remember that a variable set in Railway or
`.env` overrides these defaults.
- A 503 (overloaded) or 429 (rate limited) is tried again on the same model after `GEMINI_RETRY_DELAY` seconds (default 1.5),
  `GEMINI_ATTEMPTS` tries in all (default 2). A timeout is not retried on the same model; a rejected key or request
  (400/401/403) is not retried at all. Each attempt waits at most `GEMINI_TIMEOUT` (default 25 s).
- If Gemini still fails on a photo, Groq's vision model (`GROQ_VISION_MODEL`, default `qwen/qwen3.8-27b`, the only Groq model
  on our key that accepts images) reads it before the server answers 502, with at most `GROQ_VISION_MAX_TOKENS` (default 800)
  because Groq limits that model to about 1000 output tokens a minute (so under heavy use the fallback can itself answer 429,
  and the server then answers 502 and the app reads the photo on the phone). Groq still refuses non-receipts
  (`is_receipt` false). Set `GROQ_VISION_MODEL` empty, or `GEMINI_FALLBACK_TO_GROQ=0` (also `false`, `no`, `off`), to switch
  this off.
- Everything aims to finish inside `AI_TOTAL_BUDGET` seconds (default 75, 10 of them kept for Groq), because the app waits
  90 s. The figure is approximate: `requests` limits each connect and read separately. A retry pause is never longer than
  10 s, and no retry starts if the pause plus an attempt would not fit. Empty or bad values for these numbers fall back to
  the defaults.
- The same Gemini failover applies to text calls (predictions, meal plan) when Gemini is the only provider configured.

**Privacy:** with the free providers, household snapshots and receipt photos are sent to Groq and Google (Gemini). A receipt
photo goes to Gemini first and is sent to Groq's vision model as well whenever Gemini fails, so Groq is a recipient of receipt
photos too (switch that off with `GEMINI_FALLBACK_TO_GROQ=0`). Free tiers may keep or use inputs to improve their models.
Claude is the default for that reason; mention Groq and Google as recipients in the project report.

## Production
The Docker image sets `DJANGO_DEBUG=0`. On the host set `DJANGO_SECRET_KEY` (at least 32 random characters, for example from
`python -c "import secrets; print(secrets.token_urlsafe(50))"`; the server refuses to start without it),
`DJANGO_ALLOWED_HOSTS` if needed, and the AI key(s). Keys go only in the host's variables, never in git.
Allowed hosts: on Railway the generated `*.up.railway.app` domains and Railway's health-check host are accepted
automatically. Add a custom domain (comma separated) to `DJANGO_ALLOWED_HOSTS`; setting it replaces the local defaults
(`127.0.0.1,localhost,10.0.2.2`). If every request answers a bare "Bad Request (400)", the host is not allowed: the Railway
log line `Invalid HTTP_HOST header: '...'` names it.
`DJANGO_TESTING=1` only matters for local test runners other than `manage.py test` and is ignored when `DJANGO_DEBUG` is off.

## Deploy safety and rollback

`railway.json` tells Railway to call `GET /api/health` (it runs one `SELECT 1`, needs no login, and answers 503 if the
database is down) and to wait up to 120 s for it (migrations run before the server starts). Railway keeps the **old
deployment running until the new one passes the health check** (checked while deploying, not continuously), so a bad deploy (crash on start, missing variable,
failed migration, database down) never replaces the working one. If the process of a running deploy exits with an error, Railway restarts it
at most 3 times (`ON_FAILURE`); that does not cover a hung process.

Manual rollback, if a deploy is healthy but wrong:
1. Railway dashboard -> your service -> **Deployments**.
2. Find the last deployment that worked (it shows as successful, not failed or crashed).
3. Open its menu (three dots) -> **Redeploy**. Railway runs that exact build again and swaps traffic when it is healthy.
4. Check `GET <server>/api/health`. Then fix the problem on a branch; do not redeploy the bad commit.

Note: a redeploy restores the code and the build, not the database. Migrations that already ran stay applied, so avoid
migrations that delete columns in the same release as code that needs them.

## Latency report (p95)

Every request writes one JSON line to the log (method, path without the query string, status, duration in ms; no tokens,
headers, bodies, names or emails; a path that matches no route is logged as `<unmatched>`) and the response carries `Server-Timing: app;dur=<ms>`. Switch the log off with `REQUEST_LOG=0`.

```
{"kind":"req","method":"POST","path":"/api/ai/receipt","status":200,"ms":4312.7}
```

Get the numbers (any Python 3, no packages):

```
railway logs > railway.log          # Railway CLI (`--json` output also works), or Deployments -> View logs -> copy the lines to a file
python scripts/p95.py railway.log
python scripts/p95.py --min-count 5 railway.log
```

It prints count, average, p50, p95, p99 and the number of 5xx answers for each endpoint (ids in the path become `{id}`),
slowest p95 first. AI endpoints are slow on purpose (they wait for Gemini/Groq); `/api/health` should be a few ms.

## Production hardening (settings read from the environment)

| Variable | Default | Purpose |
|---|---|---|
| `DJANGO_SSL_REDIRECT` | `1` | Redirect http to https (`/api/health` is exempt). Set `0` to switch off. |
| `DJANGO_HSTS_SECONDS` | `3600` | HSTS lifetime. Keep small until https is proven. |
| `DJANGO_NUM_PROXIES` | `1` | Proxies in front of Django (Railway's edge). Used for the per-IP limit. |
| `AI_RATE_LIMIT` / `AI_DAILY_LIMIT` | `40/hour` / `150/day` | Per user, AI endpoints. |
| `AI_IP_RATE_LIMIT` | `600/hour` | Per client address, AI endpoints (second layer). |
| `MAX_JSON_REQUEST_BYTES` / `MAX_UPLOAD_REQUEST_BYTES` | 2 MB / 8 MB | Larger requests get 413. A receipt photo is also capped at 6 MB and 20 megapixels. |

Rate-limit counters live in a file cache shared by the Gunicorn workers; they reset on every deploy.
List endpoints for inventory accept `?limit=` (default 200, max 500) and `?offset=`; the total is in the `X-Total-Count` header.
