# Small official Python image; "slim" keeps the image small and leaves out tools an attacker could use.
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app

# Dependencies first, so Docker reuses this layer when only the code changes (faster builds).
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . .

# Run as an ordinary user, not root, inside the container.
RUN useradd --create-home --uid 10001 app
USER app

EXPOSE 5000

# The pipeline passes in the commit SHA, so /health can report exactly which build is live.
# (Kept near the end: it changes every build, and everything above it stays cached.)
ARG APP_VERSION=dev
ENV APP_VERSION=$APP_VERSION

# gunicorn is a production web server; Flask's built-in server is for development only.
# "app:app" = <file name without .py>:<Flask object name>. Change it if yours differ.
CMD ["gunicorn", "--workers", "2", "--bind", "0.0.0.0:5000", "--access-logfile", "-", "app:app"]