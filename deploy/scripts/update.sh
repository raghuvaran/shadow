#!/usr/bin/env bash
# Shadow - Update script
# Pulls latest image and restarts if changed.

set -euo pipefail

SHADOW_DIR="/home/pi/shadow"
cd "$SHADOW_DIR"

log() { echo "[shadow-update] $(date '+%H:%M:%S') $*"; }

# Get current image digest
OLD_DIGEST=$(docker inspect --format='{{index .RepoDigests 0}}' ghcr.io/openclaw/openclaw:latest 2>/dev/null || echo "none")

# Pull latest
log "Pulling latest image..."
docker compose pull

# Get new digest
NEW_DIGEST=$(docker inspect --format='{{index .RepoDigests 0}}' ghcr.io/openclaw/openclaw:latest 2>/dev/null || echo "none")

if [[ "$OLD_DIGEST" == "$NEW_DIGEST" ]]; then
    log "Image unchanged (${NEW_DIGEST:0:40}...). No restart needed."
    exit 0
fi

log "New image detected. Restarting Shadow..."
docker compose up -d

# Wait for health check
sleep 10

if curl -sf http://127.0.0.1:38745/healthz > /dev/null 2>&1; then
    log "Update successful. Shadow is healthy."
else
    log "WARNING: Health check failed after update. Check logs:"
    log "  docker compose logs --tail=50 shadow"
fi
