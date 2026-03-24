# Shadow - Deployment Guide

Shadow is a personal AI agent powered by OpenClaw, running on Raspberry Pi 4.

## Prerequisites

- Raspberry Pi 4 (4GB RAM, 32GB SD card)
- Raspberry Pi OS Lite 64-bit (Bookworm) flashed and booted
- SSH access enabled
- Internet connection (wired Ethernet recommended)
- Anthropic API key (recommended) or AWS Bedrock credentials
- Slack workspace with a bot app configured (socket mode)

## Quick Start

### 1. Copy files to Pi

```bash
scp -r . pi@<pi-ip>:/home/pi/shadow/
```

### 2. Configure environment

```bash
ssh pi@<pi-ip>
cd /home/pi/shadow
cp .env.example .env
nano .env
```

Fill in:
- `OPENCLAW_GATEWAY_TOKEN` — generate with `openssl rand -hex 32`
- `ANTHROPIC_API_KEY` — your Anthropic key (or configure AWS Bedrock)
- `SLACK_BOT_TOKEN` / `SLACK_APP_TOKEN` — your Slack bot credentials
- `TZ` — your timezone (e.g., `America/New_York`)

### 3. Run setup

```bash
sudo bash scripts/setup.sh
```

This installs Docker, configures zram swap, tmpfs mounts, UFW firewall, GPU memory optimization, and the Shadow systemd service. Safe to re-run.

### 4. Configure WireGuard (optional)

If you have a WireGuard VPN server:

```bash
sudo cp /path/to/wg0.conf /etc/wireguard/wg0.conf
sudo systemctl enable --now wg-quick@wg0
```

### 5. Reboot

```bash
sudo reboot
```

The reboot applies GPU memory, tmpfs, and noatime changes.

### 6. Start Shadow

```bash
cd /home/pi/shadow
docker compose up -d
```

### 7. Verify Slack Connection

```bash
curl http://localhost:38745/readyz
# Expected: {"ready":true,"failing":[]}
```

### 8. Verify

```bash
# Gateway health
curl http://localhost:38745/healthz

# Container resources
docker stats shadow --no-stream

# Full health check
bash scripts/health-check.sh
```

### 9. Install scheduled tasks

```bash
crontab crontab.shadow
```

This sets up:
- Health checks every 5 minutes
- **Token usage metrics every 5 minutes** (→ Home Assistant via MQTT)
- Daily backups at 2 AM
- Weekly image updates on Sundays at 3 AM
- Daily memory-reclaim restart at 4 AM

## Management

```bash
# View logs
docker compose logs -f shadow

# Restart
docker compose restart

# Stop
docker compose down

# Manual update
bash scripts/update.sh

# Manual backup
bash scripts/backup.sh
```

## File Layout

```
/home/pi/shadow/
├── docker-compose.yml
├── .env                    # Your secrets (never committed)
├── config/
│   ├── openclaw.json       # Agent configuration
│   └── secrets/            # Auto-generated credentials
├── workspace/              # Agent working directory
├── backups/                # Daily backup tarballs
└── scripts/
    ├── setup.sh            # One-time Pi setup
    ├── backup.sh           # Backup config + databases
    ├── update.sh           # Pull + restart if new image
    ├── health-check.sh     # System health monitoring
    ├── ha-metrics.sh       # Server/container metrics → HA
    └── ha-token-metrics.sh # Token usage/cost metrics → HA
```

## Ports

| Port | Service |
|------|---------|
| 38745 | Shadow Gateway (WebSocket) |
| 38746 | Shadow Bridge |
| 22 | SSH |

Gateway is accessible from LAN (192.168.x.x) and WireGuard VPN only. Blocked from internet by UFW.
