# GrocerMind AI - project guide for Claude Code

Final-year project (FYP): a household grocery app. Flutter (Android only) + Firebase on the phone,
Django REST + PostgreSQL on the server, Claude API for the smart features.
Owner: Faizan Asim (GitHub FaizanAsim2k4). Teammate: Abubakar Saeed (GitHub Abubakar-Saeed0137).
Repo: https://github.com/FaizanAsim2k4/grocermind-ai   (Windows 11, VS Code, PowerShell 5.1)

## Architecture (decisions already made - do not redesign)
- Live app data (inventory, usage history, households, notifications) lives in **Firestore**
  (`users/{uid}` and `groups/{gid}`). Security rules: `firestore.rules` in the repo (referenced by `firebase.json`) is the intended version, but it is only live once the owner runs `firebase deploy --only firestore:rules`, which REPLACES whatever rules are in the console. Never deploy without asking; compare with the console rules first.
- The Django backend keeps its own PostgreSQL tables for the REST API (groups, inventory, analytics...)
  but the app does NOT sync into them.
- The app calls three **stateless** endpoints and sends a snapshot of its own data each time; the server stores nothing:
  `POST /api/ai/predictions`, `POST /api/ai/meal-plan`, `POST /api/ai/receipt`.
- Every remote call has an **on-phone fallback** (rule-based engines) used when the server is offline,
  rate limited (429), has no API key (503) or fails (5xx). 400/422 are real answers shown to the user
  (TC-13 "OCR Failed", TC-15 not enough data, TC-17 insufficient inventory).
- Voice commands stay on the phone (rule-based parser). Not sent to Claude.
- Auth: Firebase email/password. The app sends the Firebase ID token as `Authorization: Bearer ...`;
  Django verifies it (`FIREBASE_PROJECT_ID=grocermind-ai`).
- AI is only called from the server (`backend/ai/service.py`). **Claude is the default** (forced tool use = structured JSON,
  model from `CLAUDE_MODEL`, default `claude-sonnet-5-5`). Groq (text) and Gemini (receipt photos) are an optional free
  fallback chosen by `AI_PROVIDER` (`auto` = Claude if its key is set, `claude`, `free`). Free mode sends household data to
  third parties: say so in the report. API keys exist ONLY in server environment variables.
  Test status: Claude is the default design but has only been tested with mocked tests (no live call: it costs money and
  `ANTHROPIC_API_KEY` is empty). The free providers were live-tested (Groq `openai/gpt-oss-120b`, Gemini `gemini-3.8-flash`;
  `llama-3.3-70b-versatile` returns 404 on our Groq key). Receipt photos use Gemini, whose free capacity changes by the
  hour: on 3 Dec `gemini-3.8-flash` answered 503/429 on 6 of 6 reads, `gemini-2.5-*` answers 404, and
  `gemini-flash-lite-latest` was the most reliable (5 of 6, about 5 s). Default chain: `GEMINI_MODEL=gemini-flash-lite-latest`,
  then `gemini-3.5-flash-lite`, `gemini-3.5-flash`. A 503 or 429 is retried once on the same model (1.5 s apart); if Gemini
  still fails, Groq `qwen/qwen3.8-27b` (the only Groq model on our key that accepts images) reads the photo before the
  server answers 502. All inside a 75 s budget (the app waits 90 s). Variables set in Railway or `.env` override these
  defaults, so check `GEMINI_MODEL` there.

## Layout
- `lib/` Flutter app: `core/services/` (api_client.dart, remote_ai.dart, inventory/household/notification services),
  `features/<name>/` (auth, home, inventory, ocr, predictions, meals, analytics, household, notifications, voice, profile),
  `models/`. Tests in `test/`.
- `backend/` Django project `grocermind`, apps: accounts, families, inventory, notifications, analytics,
  predictions, meals, ocr, ai. Tests in each app's `tests.py`. `Dockerfile`, `railway.json`, `.env.example`.
- Server address in the app: `--dart-define=API_URL=...` (default `http://10.0.2.2:8000` = emulator -> PC).

## Commands (PowerShell 5.1: no `&&`, use `;` or separate lines)
App:      `flutter pub get` / `flutter analyze` / `flutter test` / `flutter run`
Backend:  `cd backend; .venv\Scripts\Activate.ps1; python manage.py test; python manage.py runserver`
Release:  `flutter build apk --release --dart-define=API_URL=https://<railway-domain>`
Emulator: `emulator -avd Pixel_8 -dns-server 8.8.8.8,8.8.4.4`. Without it the emulator may fail to resolve Google hosts, so
          Firebase cannot refresh the sign-in token and the app silently uses the on-phone fallback (no request reaches the server).
          Use `flutter run -d emulator-5554` (x86_64 only); a plain `flutter build apk --debug` also downloads ARM engines.
Health:   `GET <server>/api/health` -> `{"status":"ok","database":"ok","ai_configured":true,"ai_text_provider":"claude","ai_vision_provider":"claude"}`
          (provider fields are `claude`, `groq`, `gemini` or null; never a key)

## Rules (important)
1. **Secrets**: never print, log, commit or ask for API keys, DB passwords, secret keys, keystores or `.env`.
   They go only in `backend/.env` (gitignored) or the host's dashboard variables. If you need a value, tell the user where to put it.
2. **Git**: never push to `main` or `dev` directly. One feature branch per task (`feature/<name>`), PR **base = `dev`**
   (GitHub defaults to `main` - always check). Show the user the exact commands/PR text. Do not change global git config.
   Commit identity: follow what the user says in the session. Earlier backend commits used a one-off
   `git -c user.name="<name>" -c user.email="<email>" commit ...` (teammate's identity) with the supervisor's approval;
   ask the user which identity to use before the first commit of the session. The approver of a PR must be the account that did not open it.
3. **Tests**: run `flutter analyze` + `flutter test` (app) and `python manage.py test` (backend) before every commit.
   Do not delete or weaken tests to make them pass. Add tests for new behaviour.
4. **Keep the fallback**: the app must keep working with the server off. Never remove the on-phone engines.
5. **Ask before** anything that costs money, deletes data/branches, rotates secrets, or deploys.
6. Keep changes small and in the existing style. Do not add packages without saying why.
7. Dev server runs over plain http only in debug builds (`android/app/src/debug/AndroidManifest.xml`); release uses https.

## State (update this section as work completes)
DONE: Flutter Sprints 1-8 (auth, inventory, voice, receipt OCR, predictions, meal planner, analytics, households,
notifications, guest mode); backend M1 (REST + Firebase auth), M2 (Claude predictions/meals/OCR), M3 (stateless app
endpoints + app wiring with fallback), M4 (health check, daily AI cap, production settings, Docker, railway.json).
All merged into `dev`, including M4 (PR #17, merge commit a423e1e). `main` is behind `dev`.
TODO: see the task list the user gives you; typical order: verify Claude live -> deploy to Railway -> point app at it ->
release APK -> full test pass TC-01..TC-22 -> docs/report -> merge dev into main and tag.

## Test cases the project is graded on
TC-12 clear receipt scans; TC-13 blurry/non-receipt -> "OCR Failed - please upload a clearer image";
TC-14 prediction from 28 days of data close to real weekly use; TC-15 too little data -> clear message;
TC-16 meal plan = 7 days x 3 meals; TC-17 empty pantry -> "Insufficient inventory for meal planning".
(Low-stock alert = TC-09, notifications read/clear TC-18/19, join household TC-21/22.)
