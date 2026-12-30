FROM python:3.12-slim

ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
# Debug off in the container. Set DJANGO_SECRET_KEY on the host or the server refuses to start.
ENV DJANGO_DEBUG=0
WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . .

# The host sets PORT. Migrations run on every start (safe to repeat).
# gthread: a request waiting on an AI service (up to ~75 s) must not block the health check or
# the other users, so each of the 2 workers serves 4 requests at once. --timeout 120 is longer
# than the longest AI call (AI_TOTAL_BUDGET 75 s, Groq 60 s, Claude 60 s without retries);
# --graceful-timeout 30 lets a worker finish its request when Railway stops the old deploy.
CMD ["sh", "-c", "python manage.py migrate --noinput && gunicorn grocermind.wsgi --bind 0.0.0.0:${PORT:-8000} --worker-class gthread --workers 2 --threads 4 --timeout 120 --graceful-timeout 30 --keep-alive 5"]
