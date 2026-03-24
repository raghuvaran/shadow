#!/bin/bash
# ha-token-metrics.sh - Publish Shadow (OpenClaw) token usage metrics to Home Assistant via MQTT
#
# Publishes:
#   - Token counts: input, output, cache read, cache write (today)
#   - Cost: total estimated USD (today)
#   - Session stats: active sessions, total responses today
#   - Last response: tokens in/out, cost
#
# Usage: ./ha-token-metrics.sh
# Cron:  */5 * * * * root /home/pi/shadow/scripts/ha-token-metrics.sh >/dev/null 2>&1
#
# Requires: mosquitto-clients, jq
#
# Configuration:
#   Uses the same /etc/shadow-metrics.conf as ha-metrics.sh:
#     HA_HOST=your-ha-ip
#     MQTT_USER=your-mqtt-user
#     MQTT_PASS=your-mqtt-password
#
# Data source:
#   Parses OpenClaw session JSONL transcripts for usage data.
#   Default session dir: /home/node/.openclaw/agents/main/sessions/
#   Override with OPENCLAW_SESSION_DIR env var or in the config file.

set -euo pipefail

# =============================================================================
# Configuration
# =============================================================================
METRICS_CONFIG="/etc/shadow-metrics.conf"

if [[ -f "$METRICS_CONFIG" ]]; then
    # shellcheck source=/dev/null
    source "$METRICS_CONFIG"
fi

HA_HOST="${HA_HOST:-}"
MQTT_USER="${MQTT_USER:-}"
MQTT_PASS="${MQTT_PASS:-}"

if [[ -z "$HA_HOST" || -z "$MQTT_USER" || -z "$MQTT_PASS" ]]; then
    echo "ERROR: Missing configuration. Create ${METRICS_CONFIG} with HA_HOST, MQTT_USER, MQTT_PASS" >&2
    exit 1
fi

# Session transcript directory (inside the Docker container)
# The cron runs on the host, so we read from the Docker volume mount
OPENCLAW_SESSION_DIR="${OPENCLAW_SESSION_DIR:-/home/pi/shadow/data/agents/main/sessions}"

# State file for tracking what we've already counted
STATE_FILE="/tmp/.shadow-token-metrics-state"

# =============================================================================
# Constants
# =============================================================================
TOKEN_CONFIG_SENT="/tmp/.shadow-token-metrics-configured"
TODAY=$(date -u +%Y-%m-%d)

# =============================================================================
# Helpers
# =============================================================================

mqtt_pub() {
    mosquitto_pub -h "$HA_HOST" -u "$MQTT_USER" -P "$MQTT_PASS" "$@"
}

mqtt_pub_retained() {
    mqtt_pub -r "$@"
}

# =============================================================================
# MQTT Discovery (once per boot)
# =============================================================================

send_token_discovery_configs() {
    [[ -f "$TOKEN_CONFIG_SENT" ]] && return 0

    # Today's token totals
    mqtt_pub_retained -t "homeassistant/sensor/shadow_tokens_input/config" \
        -m '{"name":"Shadow Tokens In","state_topic":"shadow/tokens/input_total","unit_of_measurement":"tokens","unique_id":"shadow_tokens_input","icon":"mdi:arrow-down-bold"}' || return 1

    mqtt_pub_retained -t "homeassistant/sensor/shadow_tokens_output/config" \
        -m '{"name":"Shadow Tokens Out","state_topic":"shadow/tokens/output_total","unit_of_measurement":"tokens","unique_id":"shadow_tokens_output","icon":"mdi:arrow-up-bold"}' || return 1

    mqtt_pub_retained -t "homeassistant/sensor/shadow_tokens_cache_read/config" \
        -m '{"name":"Shadow Cache Reads","state_topic":"shadow/tokens/cache_read_total","unit_of_measurement":"tokens","unique_id":"shadow_tokens_cache_read","icon":"mdi:cached"}' || return 1

    mqtt_pub_retained -t "homeassistant/sensor/shadow_tokens_cache_write/config" \
        -m '{"name":"Shadow Cache Writes","state_topic":"shadow/tokens/cache_write_total","unit_of_measurement":"tokens","unique_id":"shadow_tokens_cache_write","icon":"mdi:database-plus"}' || return 1

    # Cost
    mqtt_pub_retained -t "homeassistant/sensor/shadow_cost_today/config" \
        -m '{"name":"Shadow Cost Today","state_topic":"shadow/cost/total_usd","unit_of_measurement":"USD","unique_id":"shadow_cost_today","icon":"mdi:currency-usd","device_class":"monetary"}' || return 1

    # Response count
    mqtt_pub_retained -t "homeassistant/sensor/shadow_responses_today/config" \
        -m '{"name":"Shadow Responses Today","state_topic":"shadow/tokens/response_count","unit_of_measurement":"responses","unique_id":"shadow_responses_today","icon":"mdi:message-reply"}' || return 1

    # Active sessions
    mqtt_pub_retained -t "homeassistant/sensor/shadow_active_sessions/config" \
        -m '{"name":"Shadow Active Sessions","state_topic":"shadow/sessions/active_count","unique_id":"shadow_active_sessions","icon":"mdi:forum"}' || return 1

    # Last response metrics
    mqtt_pub_retained -t "homeassistant/sensor/shadow_last_tokens_in/config" \
        -m '{"name":"Shadow Last Response In","state_topic":"shadow/tokens/last_input","unit_of_measurement":"tokens","unique_id":"shadow_last_tokens_in","icon":"mdi:arrow-down"}' || return 1

    mqtt_pub_retained -t "homeassistant/sensor/shadow_last_tokens_out/config" \
        -m '{"name":"Shadow Last Response Out","state_topic":"shadow/tokens/last_output","unit_of_measurement":"tokens","unique_id":"shadow_last_tokens_out","icon":"mdi:arrow-up"}' || return 1

    mqtt_pub_retained -t "homeassistant/sensor/shadow_last_cost/config" \
        -m '{"name":"Shadow Last Response Cost","state_topic":"shadow/cost/last_usd","unit_of_measurement":"USD","unique_id":"shadow_last_cost","icon":"mdi:cash"}' || return 1

    touch "$TOKEN_CONFIG_SENT"
    return 0
}

# =============================================================================
# Token Usage Extraction
# =============================================================================

extract_and_publish_usage() {
    if [[ ! -d "$OPENCLAW_SESSION_DIR" ]]; then
        echo "WARN: Session dir not found: $OPENCLAW_SESSION_DIR" >&2
        return 0
    fi

    # Reset daily totals if day changed
    local last_date=""
    if [[ -f "$STATE_FILE" ]]; then
        last_date=$(jq -r '.date // ""' "$STATE_FILE" 2>/dev/null || echo "")
    fi

    if [[ "$last_date" != "$TODAY" ]]; then
        echo '{}' > "$STATE_FILE"
    fi

    # Parse all JSONL files for today's usage
    # Usage lines contain "usage":{"input":N,"output":N,...,"cost":{...}}
    local totals
    totals=$(find "$OPENCLAW_SESSION_DIR" -name '*.jsonl' -newer /tmp/.shadow-token-day-marker 2>/dev/null \
        | xargs grep -h '"usage":{' 2>/dev/null \
        | grep -o '"usage":{[^}]*"cost":{[^}]*}' \
        | awk -F'"' '
        BEGIN { inp=0; out=0; cr=0; cw=0; cost=0; n=0 }
        {
            # Extract values using field splitting
            for (i=1; i<=NF; i++) {
                if ($i == "input" && $(i+1) ~ /^:/) { gsub(/[^0-9]/,"",$(i+2)); inp += $(i+2) }
                if ($i == "output" && $(i+1) ~ /^:/) { gsub(/[^0-9]/,"",$(i+2)); out += $(i+2) }
                if ($i == "cacheRead" && $(i+1) ~ /^:/) { gsub(/[^0-9]/,"",$(i+2)); cr += $(i+2) }
                if ($i == "cacheWrite" && $(i+1) ~ /^:/) { gsub(/[^0-9]/,"",$(i+2)); cw += $(i+2) }
            }
            n++
        }
        END { printf "%d %d %d %d %d", inp, out, cr, cw, n }
    ' 2>/dev/null || echo "0 0 0 0 0")

    # Use jq for more reliable parsing if available
    if command -v jq &>/dev/null; then
        totals=$(find "$OPENCLAW_SESSION_DIR" -name '*.jsonl' 2>/dev/null \
            | while read -r f; do
                grep "\"usage\":" "$f" 2>/dev/null || true
            done \
            | while IFS= read -r line; do
                echo "$line" | jq -r '
                    select(.usage != null)
                    | select(.timestamp != null and (.timestamp | startswith("'"$TODAY"'")))
                    | .usage
                    | [.input // 0, .output // 0, .cacheRead // 0, .cacheWrite // 0, .cost.total // 0]
                    | @tsv
                ' 2>/dev/null || true
            done \
            | awk '
                BEGIN { inp=0; out=0; cr=0; cw=0; cost=0; n=0 }
                { inp+=$1; out+=$2; cr+=$3; cw+=$4; cost+=$5; n++ }
                END { printf "%d %d %d %d %.6f %d", inp, out, cr, cw, cost, n }
            ' 2>/dev/null || echo "0 0 0 0 0.000000 0")
    fi

    # Parse totals
    local input_total output_total cache_read_total cache_write_total cost_total response_count
    read -r input_total output_total cache_read_total cache_write_total cost_total response_count <<< "$totals"

    # Default missing values
    input_total="${input_total:-0}"
    output_total="${output_total:-0}"
    cache_read_total="${cache_read_total:-0}"
    cache_write_total="${cache_write_total:-0}"
    cost_total="${cost_total:-0.000000}"
    response_count="${response_count:-0}"

    # Get last response metrics
    local last_usage
    last_usage=$(find "$OPENCLAW_SESSION_DIR" -name '*.jsonl' 2>/dev/null \
        | xargs grep -h '"usage":{' 2>/dev/null \
        | tail -1 \
        | jq -r '.usage | [.input // 0, .output // 0, .cost.total // 0] | @tsv' 2>/dev/null \
        || echo "0 0 0")

    local last_input last_output last_cost
    read -r last_input last_output last_cost <<< "$last_usage"
    last_input="${last_input:-0}"
    last_output="${last_output:-0}"
    last_cost="${last_cost:-0}"

    # Count active sessions (JSONL files modified in last hour)
    local active_sessions
    active_sessions=$(find "$OPENCLAW_SESSION_DIR" -name '*.jsonl' -mmin -60 2>/dev/null | wc -l)

    # Publish
    mqtt_pub -t "shadow/tokens/input_total" -m "$input_total"
    mqtt_pub -t "shadow/tokens/output_total" -m "$output_total"
    mqtt_pub -t "shadow/tokens/cache_read_total" -m "$cache_read_total"
    mqtt_pub -t "shadow/tokens/cache_write_total" -m "$cache_write_total"
    mqtt_pub -t "shadow/cost/total_usd" -m "$cost_total"
    mqtt_pub -t "shadow/tokens/response_count" -m "$response_count"
    mqtt_pub -t "shadow/sessions/active_count" -m "$active_sessions"
    mqtt_pub -t "shadow/tokens/last_input" -m "$last_input"
    mqtt_pub -t "shadow/tokens/last_output" -m "$last_output"
    mqtt_pub -t "shadow/cost/last_usd" -m "$last_cost"

    # Save state
    jq -n --arg date "$TODAY" --arg count "$response_count" \
        '{"date":$date,"responses":($count|tonumber)}' > "$STATE_FILE"
}

# Create day marker file at midnight for efficient file filtering
ensure_day_marker() {
    local marker="/tmp/.shadow-token-day-marker"
    local marker_date=""
    if [[ -f "$marker" ]]; then
        marker_date=$(date -u -r "$marker" +%Y-%m-%d 2>/dev/null || echo "")
    fi
    if [[ "$marker_date" != "$TODAY" ]]; then
        touch -t "$(date -u +%Y%m%d)0000" "$marker"
    fi
}

# =============================================================================
# Main
# =============================================================================

main() {
    if ! command -v mosquitto_pub &>/dev/null; then
        echo "ERROR: mosquitto_pub not found. Install: sudo apt install mosquitto-clients" >&2
        exit 1
    fi

    if ! command -v jq &>/dev/null; then
        echo "ERROR: jq not found. Install: sudo apt install jq" >&2
        exit 1
    fi

    ensure_day_marker
    send_token_discovery_configs
    extract_and_publish_usage
}

main "$@"
