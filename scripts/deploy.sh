#!/usr/bin/env bash
# Quasar deploy script. Runs ON the test or prod server as the 'deploy' user.
# The pipeline streams this file over SSH, so the version in the repo is always the one used:
#   ssh deploy@<server> "bash -s -- <image:tag>" < scripts/deploy.sh
#
# What it does: pull the new image -> replace the running container -> check /health.
# If the check fails, it puts the previous image back and exits with an error (the pipeline goes red).
set -euo pipefail

NEW_IMAGE="${1:?usage: deploy.sh <image:tag>}"
NAME="quasar"
STATE_DIR="/opt/quasar"     # holds .env (app secrets) and current_image (what is live)
HOST_PORT=80                # port users hit on the server
APP_PORT=5000               # port gunicorn listens on inside the container

ENV_ARGS=()
if [[ -f "$STATE_DIR/.env" ]]; then
  ENV_ARGS=(--env-file "$STATE_DIR/.env")
fi

PREV_IMAGE="$(cat "$STATE_DIR/current_image" 2>/dev/null || true)"

start() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker run -d --name "$NAME" --restart unless-stopped \
    -p "$HOST_PORT:$APP_PORT" "${ENV_ARGS[@]}" "$1" >/dev/null
}

healthy() {
  for _ in $(seq 1 20); do                       # up to ~60 seconds
    if curl -fsS "http://localhost:$HOST_PORT/health" >/dev/null 2>&1; then
      return 0
    fi
    sleep 3
  done
  return 1
}

echo "Host: $(hostname) | new: $NEW_IMAGE | previous: ${PREV_IMAGE:-none}"
docker pull "$NEW_IMAGE"
start "$NEW_IMAGE"

if healthy; then
  echo "$NEW_IMAGE" > "$STATE_DIR/current_image"
  # Remove unused images older than 7 days so the disk doesn't fill.
  # (A rollback still works: docker run re-pulls an image that is no longer on disk.)
  docker image prune -af --filter "until=168h" >/dev/null || true
  echo "OK: $NEW_IMAGE is live on $(hostname)"
  exit 0
fi

echo "FAILED: $NEW_IMAGE did not pass /health. Last 50 log lines:" >&2
docker logs --tail 50 "$NAME" >&2 || true

if [[ -n "$PREV_IMAGE" && "$PREV_IMAGE" != "$NEW_IMAGE" ]]; then
  echo "Rolling back to $PREV_IMAGE" >&2
  start "$PREV_IMAGE"
  if healthy; then
    echo "Rollback OK: $PREV_IMAGE is live again" >&2
  else
    echo "Rollback ALSO failed: check the server by hand" >&2
  fi
fi
exit 1