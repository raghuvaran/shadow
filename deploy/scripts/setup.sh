#!/usr/bin/env bash
# Shadow (OpenClaw) - Raspberry Pi 4 Setup Script
# Run as root: sudo bash setup.sh
# Idempotent — safe to re-run.

set -euo pipefail

SHADOW_DIR="/home/pi/shadow"
SHADOW_USER="pi"

# ── Colors ────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log()  { echo -e "${GREEN}[shadow]${NC} $*"; }
warn() { echo -e "${YELLOW}[shadow]${NC} $*"; }
err()  { echo -e "${RED}[shadow]${NC} $*" >&2; }

# ── Preflight ─────────────────────────────────────────────
if [[ $EUID -ne 0 ]]; then
    err "This script must be run as root (sudo bash setup.sh)"
    exit 1
fi

if ! grep -q 'aarch64' /proc/cpuinfo 2>/dev/null && ! uname -m | grep -q 'aarch64'; then
    err "This script is intended for 64-bit ARM (aarch64). Aborting."
    exit 1
fi

log "Starting Shadow setup on $(hostname)..."

# ── 0. Hostname ───────────────────────────────────────────
DESIRED_HOSTNAME="shadow"
CURRENT_HOSTNAME=$(hostname)
if [[ "$CURRENT_HOSTNAME" != "$DESIRED_HOSTNAME" ]]; then
    log "Setting hostname to '${DESIRED_HOSTNAME}'..."
    hostnamectl set-hostname "$DESIRED_HOSTNAME"
    sed -i "s/127.0.1.1.*$/127.0.1.1\t${DESIRED_HOSTNAME}/" /etc/hosts
else
    log "Hostname already set to '${DESIRED_HOSTNAME}'."
fi

# ── 1. System update ─────────────────────────────────────
log "Updating system packages..."
apt-get update -qq
apt-get upgrade -y -qq

# ── 2. GPU memory (headless) ─────────────────────────────
BOOT_CONFIG="/boot/firmware/config.txt"
if [[ ! -f "$BOOT_CONFIG" ]]; then
    BOOT_CONFIG="/boot/config.txt"
fi

if ! grep -q '^gpu_mem=16' "$BOOT_CONFIG" 2>/dev/null; then
    log "Setting GPU memory to 16MB..."
    # Remove any existing gpu_mem line
    sed -i '/^gpu_mem=/d' "$BOOT_CONFIG"
    echo "gpu_mem=16" >> "$BOOT_CONFIG"
else
    log "GPU memory already set to 16MB."
fi

# ── 3. Install Docker ────────────────────────────────────
if command -v docker &>/dev/null; then
    log "Docker already installed: $(docker --version)"
else
    log "Installing Docker..."
    apt-get install -y -qq ca-certificates curl gnupg

    install -m 0755 -d /etc/apt/keyrings
    if [[ ! -f /etc/apt/keyrings/docker.asc ]]; then
        curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
        chmod a+r /etc/apt/keyrings/docker.asc
    fi

    if [[ ! -f /etc/apt/sources.list.d/docker.list ]]; then
        echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] \
https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
            > /etc/apt/sources.list.d/docker.list
    fi

    apt-get update -qq
    apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

    systemctl enable docker
    log "Docker installed: $(docker --version)"
fi

# Add pi user to docker group
if ! id -nG "$SHADOW_USER" | grep -qw docker; then
    log "Adding $SHADOW_USER to docker group..."
    usermod -aG docker "$SHADOW_USER"
fi

# ── 4. Docker logging defaults ───────────────────────────
DOCKER_DAEMON="/etc/docker/daemon.json"
if [[ ! -f "$DOCKER_DAEMON" ]]; then
    log "Configuring Docker log rotation..."
    cat > "$DOCKER_DAEMON" <<'DAEMON'
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  }
}
DAEMON
    systemctl restart docker
else
    log "Docker daemon.json already exists, skipping."
fi

# ── 5. zram swap ─────────────────────────────────────────
if ! dpkg -s zram-tools &>/dev/null; then
    log "Installing zram-tools for compressed swap..."
    apt-get install -y -qq zram-tools
fi

ZRAM_CONF="/etc/default/zramswap"
if ! grep -q 'ALGO=zstd' "$ZRAM_CONF" 2>/dev/null; then
    log "Configuring zram (zstd, 50% RAM)..."
    cat > "$ZRAM_CONF" <<'ZRAM'
ALGO=zstd
PERCENT=50
PRIORITY=100
ZRAM
    systemctl restart zramswap || warn "zramswap restart failed (will apply on reboot)."
else
    log "zram already configured."
fi

# Disable default dphys-swapfile if present (SD card swap)
if systemctl is-active --quiet dphys-swapfile 2>/dev/null; then
    log "Disabling SD card swap (dphys-swapfile) in favor of zram..."
    systemctl disable --now dphys-swapfile
    rm -f /var/swap
fi

# ── 6. tmpfs mounts ──────────────────────────────────────
FSTAB="/etc/fstab"
declare -A TMPFS_MOUNTS=(
    ["/tmp"]="defaults,noatime,nosuid,nodev,size=256m"
    ["/var/log"]="defaults,noatime,nosuid,nodev,size=64m"
    ["/var/tmp"]="defaults,noatime,nosuid,nodev,size=128m"
)

for mount_point in "${!TMPFS_MOUNTS[@]}"; do
    opts="${TMPFS_MOUNTS[$mount_point]}"
    if ! grep -q "tmpfs ${mount_point} " "$FSTAB"; then
        log "Adding tmpfs mount for ${mount_point}..."
        echo "tmpfs ${mount_point} tmpfs ${opts} 0 0" >> "$FSTAB"
    fi
done

# ── 7. noatime on root filesystem ────────────────────────
if grep -q '/dev/mmcblk0p2.*defaults[^,]' "$FSTAB" 2>/dev/null || \
   grep -q 'PARTUUID=.*defaults[^,]' "$FSTAB" 2>/dev/null; then
    log "Adding noatime to root filesystem..."
    sed -i 's|\(.*\s/\s\+ext4\s\+\)defaults|\1defaults,noatime|' "$FSTAB"
elif grep -q 'noatime' "$FSTAB"; then
    log "Root filesystem already has noatime."
fi

# ── 8. UFW firewall ──────────────────────────────────────
if ! command -v ufw &>/dev/null; then
    log "Installing UFW..."
    apt-get install -y -qq ufw
fi

if ! ufw status | grep -q 'Status: active'; then
    log "Configuring UFW firewall..."
    ufw default deny incoming
    ufw default allow outgoing
    ufw allow 22/tcp comment 'SSH'
    ufw allow from 192.168.0.0/16 to any port 38745 proto tcp comment 'Shadow Gateway (LAN)'
    ufw allow in on wg0 comment 'WireGuard VPN'
    ufw --force enable
    log "UFW enabled."
else
    log "UFW already active."
    # Ensure our rules exist
    ufw allow 22/tcp comment 'SSH' 2>/dev/null || true
    ufw allow from 192.168.0.0/16 to any port 38745 proto tcp comment 'Shadow Gateway (LAN)' 2>/dev/null || true
    ufw allow in on wg0 comment 'WireGuard VPN' 2>/dev/null || true
fi

# ── 9. WireGuard tools ───────────────────────────────────
if ! command -v wg &>/dev/null; then
    log "Installing WireGuard tools..."
    apt-get install -y -qq wireguard-tools
else
    log "WireGuard tools already installed."
fi

# ── 10. Create Shadow directory structure ─────────────────
log "Setting up Shadow directory at ${SHADOW_DIR}..."
sudo -u "$SHADOW_USER" mkdir -p \
    "${SHADOW_DIR}/config/secrets" \
    "${SHADOW_DIR}/workspace" \
    "${SHADOW_DIR}/backups" \
    "${SHADOW_DIR}/scripts"

# ── 11. Copy deployment files ────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

copy_if_missing() {
    local src="$1" dst="$2"
    if [[ ! -f "$dst" ]]; then
        cp "$src" "$dst"
        chown "${SHADOW_USER}:${SHADOW_USER}" "$dst"
        log "Copied $(basename "$dst")"
    else
        warn "$(basename "$dst") already exists, skipping (won't overwrite)."
    fi
}

copy_if_missing "${SCRIPT_DIR}/docker-compose.yml" "${SHADOW_DIR}/docker-compose.yml"
copy_if_missing "${SCRIPT_DIR}/config/openclaw.json" "${SHADOW_DIR}/config/openclaw.json"

# Always update scripts (they're safe to overwrite)
for script in backup.sh update.sh health-check.sh ha-metrics.sh; do
    if [[ -f "${SCRIPT_DIR}/scripts/${script}" ]]; then
        cp -n "${SCRIPT_DIR}/scripts/${script}" "${SHADOW_DIR}/scripts/${script}" 2>/dev/null || true
        chmod +x "${SHADOW_DIR}/scripts/${script}"
        chown "${SHADOW_USER}:${SHADOW_USER}" "${SHADOW_DIR}/scripts/${script}"
    fi
done

# Copy .env.example; never overwrite .env
copy_if_missing "${SCRIPT_DIR}/.env.example" "${SHADOW_DIR}/.env.example"

if [[ ! -f "${SHADOW_DIR}/.env" ]]; then
    cp "${SCRIPT_DIR}/.env.example" "${SHADOW_DIR}/.env"
    chown "${SHADOW_USER}:${SHADOW_USER}" "${SHADOW_DIR}/.env"
    warn ".env created from template — edit it with your API keys and tokens!"
fi

# Copy crontab snippet
if [[ -f "${SCRIPT_DIR}/crontab.shadow" ]]; then
    cp "${SCRIPT_DIR}/crontab.shadow" "${SHADOW_DIR}/crontab.shadow"
    chown "${SHADOW_USER}:${SHADOW_USER}" "${SHADOW_DIR}/crontab.shadow"
fi

# ── 12. File permissions ──────────────────────────────────
log "Setting file permissions..."
chmod 700 "${SHADOW_DIR}/config" "${SHADOW_DIR}/config/secrets"
chmod 600 "${SHADOW_DIR}/.env"
chmod 755 "${SHADOW_DIR}/workspace"
chown -R "${SHADOW_USER}:${SHADOW_USER}" "${SHADOW_DIR}"

# ── 13. Install systemd service ──────────────────────────
SERVICE_SRC="${SCRIPT_DIR}/systemd/shadow.service"
SERVICE_DST="/etc/systemd/system/shadow.service"

if [[ -f "$SERVICE_SRC" ]]; then
    cp "$SERVICE_SRC" "$SERVICE_DST"
    systemctl daemon-reload
    systemctl enable shadow.service
    log "shadow.service installed and enabled (will start on next boot)."
else
    warn "shadow.service not found in ${SCRIPT_DIR}/systemd/, skipping."
fi

# ── 14. Summary ──────────────────────────────────────────
echo ""
log "============================================"
log "  Shadow setup complete!"
log "============================================"
echo ""
log "Next steps:"
echo "  1. Edit ${SHADOW_DIR}/.env — set your gateway token and timezone"
echo "     Generate token: openssl rand -hex 32"
echo ""
echo "  2. (Optional) Configure WireGuard:"
echo "     Copy your wg0.conf to /etc/wireguard/wg0.conf"
echo "     sudo systemctl enable --now wg-quick@wg0"
echo ""
echo "  3. Start Shadow:"
echo "     cd ${SHADOW_DIR} && docker compose up -d"
echo ""
echo "  4. Verify Slack connection:"
echo "     curl http://localhost:38745/readyz"
echo ""
echo "  5. Verify gateway:"
echo "     curl http://localhost:38745/healthz"
echo ""
echo "  6. Install scheduled tasks:"
echo "     crontab ${SHADOW_DIR}/crontab.shadow"
echo ""
warn "A reboot is recommended to apply GPU memory, tmpfs, and noatime changes."
