FROM python:3.12-slim

ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
# Debug off in the container. Set DJANGO_SECRET_KEY on the host or the server refuses to start.
ENV DJANGO_DEBUG=0
WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . .

# The host sets PORT. Migrations run on every start (safe to repeat).
CMD ["sh", "-c", "python manage.py migrate --noinput && gunicorn grocermind.wsgi --bind 0.0.0.0:${PORT:-8000} --workers 2 --timeout 120"]
