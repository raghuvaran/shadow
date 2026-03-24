#!/bin/bash
# ha-metrics.sh - Publish Shadow (OpenClaw) metrics to Home Assistant via MQTT
#
# Publishes:
#   - Shadow status: container running, gateway healthy, slack connected
#   - Server stats: CPU, memory, temperature, uptime, disk usage
#   - Container stats: memory usage (MB), CPU percent
#
# Usage: ./ha-metrics.sh
# Cron:  * * * * * root /home/pi/shadow/scripts/ha-metrics.sh >/dev/null 2>&1
#
# Requires: mosquitto-clients (sudo apt install mosquitto-clients)
#
# Configuration:
#   Create /etc/shadow-metrics.conf with:
#     HA_HOST=your-ha-ip
#     MQTT_USER=your-mqtt-user
#     MQTT_PASS=your-mqtt-password
#
#   Then: sudo chmod 600 /etc/shadow-metrics.conf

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

# =============================================================================
# Constants
# =============================================================================
CONFIG_SENT="/tmp/.shadow-metrics-configured"
GATEWAY_URL="http://127.0.0.1:38745"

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

send_discovery_configs() {
    [[ -f "$CONFIG_SENT" ]] && return 0

    # Container status
    mqtt_pub_retained -t "homeassistant/binary_sensor/shadow_container/config" \
        -m '{"name":"Shadow Container","state_topic":"shadow/container/running","payload_on":"ON","payload_off":"OFF","unique_id":"shadow_container","icon":"mdi:docker","device_class":"running"}' || return 1

    # Gateway health
    mqtt_pub_retained -t "homeassistant/binary_sensor/shadow_gateway/config" \
        -m '{"name":"Shadow Gateway","state_topic":"shadow/gateway/healthy","payload_on":"ON","payload_off":"OFF","unique_id":"shadow_gateway","icon":"mdi:robot","device_class":"connectivity"}' || return 1

    # Gateway ready (all channels connected)
    mqtt_pub_retained -t "homeassistant/binary_sensor/shadow_ready/config" \
        -m '{"name":"Shadow Ready","state_topic":"shadow/gateway/ready","payload_on":"ON","payload_off":"OFF","unique_id":"shadow_ready","icon":"mdi:check-circle","device_class":"connectivity"}' || return 1

    # Gateway uptime
    mqtt_pub_retained -t "homeassistant/sensor/shadow_uptime/config" \
        -m '{"name":"Shadow Uptime","state_topic":"shadow/gateway/uptime_hours","unit_of_measurement":"h","unique_id":"shadow_uptime","icon":"mdi:clock-check"}' || return 1

    # Container memory
    mqtt_pub_retained -t "homeassistant/sensor/shadow_container_memory/config" \
        -m '{"name":"Shadow Memory","state_topic":"shadow/container/mem_mb","unit_of_measurement":"MB","unique_id":"shadow_container_memory","icon":"mdi:memory"}' || return 1

    # Container CPU
    mqtt_pub_retained -t "homeassistant/sensor/shadow_container_cpu/config" \
        -m '{"name":"Shadow CPU","state_topic":"shadow/container/cpu_percent","unit_of_measurement":"%","unique_id":"shadow_container_cpu","icon":"mdi:cpu-64-bit"}' || return 1

    # Server stats
    mqtt_pub_retained -t "homeassistant/sensor/shadow_server_cpu/config" \
        -m '{"name":"Shadow Server CPU","state_topic":"shadow/server/cpu_percent","unit_of_measurement":"%","unique_id":"shadow_server_cpu","icon":"mdi:cpu-64-bit"}' || return 1

    mqtt_pub_retained -t "homeassistant/sensor/shadow_server_memory/config" \
        -m '{"name":"Shadow Server Memory","state_topic":"shadow/server/mem_percent","unit_of_measurement":"%","unique_id":"shadow_server_memory","icon":"mdi:memory"}' || return 1

    mqtt_pub_retained -t "homeassistant/sensor/shadow_server_temp/config" \
        -m '{"name":"Shadow Server Temperature","state_topic":"shadow/server/temp_celsius","unit_of_measurement":"°C","unique_id":"shadow_server_temp","icon":"mdi:thermometer","device_class":"temperature"}' || return 1

    mqtt_pub_retained -t "homeassistant/sensor/shadow_server_uptime/config" \
        -m '{"name":"Shadow Server Uptime","state_topic":"shadow/server/uptime_hours","unit_of_measurement":"h","unique_id":"shadow_server_uptime","icon":"mdi:clock-check"}' || return 1

    mqtt_pub_retained -t "homeassistant/sensor/shadow_server_disk/config" \
        -m '{"name":"Shadow Server Disk Used","state_topic":"shadow/server/disk_percent","unit_of_measurement":"%","unique_id":"shadow_server_disk","icon":"mdi:harddisk"}' || return 1

    touch "$CONFIG_SENT"
    return 0
}

# =============================================================================
# Shadow Metrics
# =============================================================================

publish_shadow_metrics() {
    # Container status
    if docker inspect -f '{{.State.Running}}' shadow 2>/dev/null | grep -q true; then
        mqtt_pub -t "shadow/container/running" -m "ON"
    else
        mqtt_pub -t "shadow/container/running" -m "OFF"
        mqtt_pub -t "shadow/gateway/healthy" -m "OFF"
        mqtt_pub -t "shadow/gateway/ready" -m "OFF"
        return 0
    fi

    # Gateway health
    if curl -sf --max-time 5 "${GATEWAY_URL}/healthz" > /dev/null 2>&1; then
        mqtt_pub -t "shadow/gateway/healthy" -m "ON"
    else
        mqtt_pub -t "shadow/gateway/healthy" -m "OFF"
    fi

    # Gateway readiness (all channels connected)
    local readyz
    readyz=$(curl -s --max-time 5 "${GATEWAY_URL}/readyz" 2>/dev/null || echo '{}')
    if echo "$readyz" | grep -q '"ready":true'; then
        mqtt_pub -t "shadow/gateway/ready" -m "ON"
    else
        mqtt_pub -t "shadow/gateway/ready" -m "OFF"
    fi

    # Gateway uptime (from readyz response)
    local uptime_ms
    uptime_ms=$(echo "$readyz" | grep -o '"uptimeMs":[0-9]*' | cut -d: -f2)
    if [[ -n "$uptime_ms" ]]; then
        local uptime_hours
        uptime_hours=$(awk -v ms="$uptime_ms" 'BEGIN {printf "%.1f", ms / 3600000}')
        mqtt_pub -t "shadow/gateway/uptime_hours" -m "$uptime_hours"
    fi

    # Container stats (from docker stats)
    local stats
    stats=$(docker stats shadow --no-stream --format '{{.MemUsage}} {{.CPUPerc}}' 2>/dev/null || echo "")
    if [[ -n "$stats" ]]; then
        # Memory: extract MiB value (e.g., "850MiB / 3.7GiB" -> 850)
        local mem_mb
        mem_mb=$(echo "$stats" | awk '{gsub(/[A-Za-z]/,"",$1); printf "%.0f", $1}')
        mqtt_pub -t "shadow/container/mem_mb" -m "$mem_mb"

        # CPU: extract percentage (e.g., "2.50%" -> 2.50)
        local cpu_pct
        cpu_pct=$(echo "$stats" | awk '{gsub(/%/,"",$NF); print $NF}')
        mqtt_pub -t "shadow/container/cpu_percent" -m "$cpu_pct"
    fi
}

# =============================================================================
# Server Stats
# =============================================================================

publish_server_stats() {
    # CPU
    local cores
    cores=$(nproc)
    local load
    load=$(awk '{print $1}' /proc/loadavg)
    local cpu_percent
    cpu_percent=$(awk -v load="$load" -v cores="$cores" 'BEGIN {printf "%.0f", (load / cores) * 100}')

    # Memory
    local mem_percent
    mem_percent=$(free | awk '/^Mem:/ {printf "%.0f", ($3/$2) * 100}')

    # Temperature
    local temp_raw
    temp_raw=$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || echo "0")
    local temp_celsius
    temp_celsius=$(awk -v t="$temp_raw" 'BEGIN {printf "%.1f", t / 1000}')

    # Uptime
    local uptime_sec
    uptime_sec=$(awk '{print $1}' /proc/uptime)
    local uptime_hours
    uptime_hours=$(awk -v s="$uptime_sec" 'BEGIN {printf "%.1f", s / 3600}')

    # Disk
    local disk_percent
    disk_percent=$(df / --output=pcent | tail -1 | tr -d ' %')

    mqtt_pub -t "shadow/server/cpu_percent" -m "$cpu_percent"
    mqtt_pub -t "shadow/server/mem_percent" -m "$mem_percent"
    mqtt_pub -t "shadow/server/temp_celsius" -m "$temp_celsius"
    mqtt_pub -t "shadow/server/uptime_hours" -m "$uptime_hours"
    mqtt_pub -t "shadow/server/disk_percent" -m "$disk_percent"
}

# =============================================================================
# Main
# =============================================================================

main() {
    if ! command -v mosquitto_pub &>/dev/null; then
        echo "ERROR: mosquitto_pub not found. Install: sudo apt install mosquitto-clients" >&2
        exit 1
    fi

    send_discovery_configs
    publish_shadow_metrics
    publish_server_stats
}

main "$@"
