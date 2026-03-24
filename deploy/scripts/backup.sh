#!/usr/bin/env bash
# Shadow - Daily backup script
# Backs up config directory with SQLite hot-backup.

set -euo pipefail

SHADOW_DIR="/home/pi/shadow"
BACKUP_DIR="${SHADOW_DIR}/backups"
DATE=$(date +%Y%m%d)
BACKUP_FILE="${BACKUP_DIR}/shadow-${DATE}.tar.gz"
KEEP_DAYS=7

log() { echo "[shadow-backup] $(date '+%H:%M:%S') $*"; }

# Hot-backup SQLite databases (if any exist in config/db/)
DB_DIR="${SHADOW_DIR}/config/db"
if [[ -d "$DB_DIR" ]]; then
    for db in "${DB_DIR}"/*.db "${DB_DIR}"/*.sqlite; do
        [[ -f "$db" ]] || continue
        backup_dst="${db}.backup"
        if command -v sqlite3 &>/dev/null; then
            sqlite3 "$db" ".backup '${backup_dst}'"
            log "Hot-backup: $(basename "$db")"
        else
            # Fallback: copy (less safe if writes are in-flight)
            cp "$db" "$backup_dst"
            log "Copied (no sqlite3): $(basename "$db")"
        fi
    done
fi

# Create tarball of config directory
mkdir -p "$BACKUP_DIR"
tar -czf "$BACKUP_FILE" -C "$SHADOW_DIR" config/
log "Backup created: ${BACKUP_FILE}"

# Clean up SQLite hot-backup files
find "$DB_DIR" -name '*.backup' -delete 2>/dev/null || true

# Prune old backups
find "$BACKUP_DIR" -name 'shadow-*.tar.gz' -mtime +"$KEEP_DAYS" -delete
log "Pruned backups older than ${KEEP_DAYS} days."
