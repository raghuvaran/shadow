#!/usr/bin/env bash
# Shadow - Health check script
# Checks container, gateway, CPU temp, memory, and disk.

set -euo pipefail

ISSUES=()

log() { echo "[shadow-health] $(date '+%H:%M:%S') $*"; }

# 1. Container running?
if docker inspect -f '{{.State.Running}}' shadow 2>/dev/null | grep -q true; then
    log "Container: running"
else
    ISSUES+=("Container is not running")
    log "Container: NOT RUNNING"
fi

# 2. Gateway health endpoint
if curl -sf --max-time 5 http://127.0.0.1:38745/healthz > /dev/null 2>&1; then
    log "Gateway: healthy"
else
    ISSUES+=("Gateway health check failed")
    log "Gateway: UNHEALTHY"
fi

# 3. CPU temperature
if [[ -f /sys/class/thermal/thermal_zone0/temp ]]; then
    TEMP_RAW=$(cat /sys/class/thermal/thermal_zone0/temp)
    TEMP_C=$((TEMP_RAW / 1000))
    log "CPU temp: ${TEMP_C}°C"
    if ((TEMP_C > 75)); then
        ISSUES+=("CPU temperature high: ${TEMP_C}°C")
    fi
fi

# 4. Memory usage
MEM_TOTAL=$(awk '/MemTotal/ {print $2}' /proc/meminfo)
MEM_AVAIL=$(awk '/MemAvailable/ {print $2}' /proc/meminfo)
MEM_USED_PCT=$(( (MEM_TOTAL - MEM_AVAIL) * 100 / MEM_TOTAL ))
log "Memory: ${MEM_USED_PCT}% used"
if ((MEM_USED_PCT > 80)); then
    ISSUES+=("Memory usage high: ${MEM_USED_PCT}%")
fi

# 5. Disk space
DISK_AVAIL_KB=$(df / --output=avail | tail -1 | tr -d ' ')
DISK_AVAIL_GB=$((DISK_AVAIL_KB / 1024 / 1024))
log "Disk free: ${DISK_AVAIL_GB}GB"
if ((DISK_AVAIL_GB < 2)); then
    ISSUES+=("Disk space low: ${DISK_AVAIL_GB}GB free")
fi

# Summary
echo ""
if [[ ${#ISSUES[@]} -eq 0 ]]; then
    log "Status: ALL OK"
    exit 0
else
    log "Status: ${#ISSUES[@]} issue(s) found:"
    for issue in "${ISSUES[@]}"; do
        log "  - ${issue}"
    done
    exit 1
fi
