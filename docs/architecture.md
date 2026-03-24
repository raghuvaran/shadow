# Shadow (OpenClaw) on Raspberry Pi 4 - Architecture Document

> **Agent Name**: Shadow

## 1. System Overview

```
┌─────────────────────────────────────────────────────────────────┐
│                    Raspberry Pi 4 (4GB RAM)                     │
│                  Raspberry Pi OS Lite 64-bit                    │
│                                                                 │
│  ┌───────────────────────────────────────────────────────────┐  │
│  │              Docker Engine (network_mode: host)            │  │
│  │                                                           │  │
│  │  ┌─────────────────────────────────────────────────────┐  │  │
│  │  │           OpenClaw Container (slim image)           │  │  │
│  │  │                                                     │  │  │
│  │  │  ┌──────────────┐   ┌───────────────────────────┐  │  │  │
│  │  │  │   Gateway     │   │   Messaging Channel       │  │  │  │
│  │  │  │  (Node.js)    │   │                           │  │  │  │
│  │  │  │  :38745 WS    │◄─►│  Slack (Bolt)      │  │  │  │
│  │  │  │  :38746 Bridge│   │                           │  │  │  │
│  │  │  └──────┬───────┘   └───────────────────────────┘  │  │  │
│  │  │         │                                           │  │  │
│  │  │         ▼                                           │  │  │
│  │  │  ┌──────────────┐   ┌───────────────────────────┐  │  │  │
│  │  │  │ Agent Engine  │──►│  External AI APIs         │  │  │  │
│  │  │  │ (sessions,    │   │  (OpenAI / Anthropic /    │  │  │  │
│  │  │  │  tools, cron) │   │   AWS Bedrock)            │  │  │  │
│  │  │  └──────────────┘   └───────────────────────────┘  │  │  │
│  │  │                                                     │  │  │
│  │  │  ┌──────────────────────────────────────────────┐   │  │  │
│  │  │  │  Data Layer                                  │   │  │  │
│  │  │  │  ~/.openclaw/  (bind-mounted from host)      │   │  │  │
│  │  │  │  - openclaw.json (config)                    │   │  │  │
│  │  │  │  - SQLite DB (sessions, memory)              │   │  │  │
│  │  │  │  - workspace/ (agent working directory)      │   │  │  │
│  │  │  └──────────────────────────────────────────────┘   │  │  │
│  │  └─────────────────────────────────────────────────────┘  │  │
│  └───────────────────────────────────────────────────────────┘  │
│                                                                 │
│  ┌─────────────┐  ┌──────────────┐  ┌──────────────────────┐   │
│  │  WireGuard   │  │  UFW         │  │  systemd             │   │
│  │  (VPN)       │  │  (firewall)  │  │  (service mgmt)      │   │
│  └─────────────┘  └──────────────┘  └──────────────────────┘   │
│                                                                 │
│  ┌──────────────────────────────────────────────────────────┐   │
│  │  Host Network Stack (shared with container)              │   │
│  │  eth0: 192.168.x.x (home LAN)  wg0: 10.x.x.x (VPN)    │   │
│  └──────────────────────────────────────────────────────────┘   │
└─────────────────────────────────────────────────────────────────┘
```

---

## 2. Networking Architecture

### 2.1 Host Network Mode

The container runs with `network_mode: host`, sharing the Pi's network stack entirely.

```
Home Network (192.168.1.0/24)
│
├── Router / Gateway (192.168.1.1)
│
├── Raspberry Pi (192.168.1.50)     ◄── OpenClaw container sees this IP
│   ├── eth0: 192.168.1.50              directly; no Docker bridge/NAT
│   ├── wg0: 10.x.x.x (WireGuard VPN)
│   ├── :38745 — OpenClaw Gateway WS
│   ├── :38746 — OpenClaw Bridge
│   └── :22    — SSH
│
├── Phone (192.168.1.100)           ◄── Slack messages route via cloud, not LAN
├── Laptop (192.168.1.101)          ◄── Manage Shadow via SSH
└── IoT devices (192.168.1.x)      ◄── Discoverable via mDNS from container
```

### 2.2 Traffic Flow

```
Slack messages:
  User → Slack Cloud → Internet → Pi:outbound-poll → Shadow Gateway → Agent → LLM API → Response → Slack → User

Remote access (management only):
  User → WireGuard VPN → Pi:wg0 (10.x.x.x) → localhost:38745 → Shadow Gateway
```

### 2.3 Firewall Rules (UFW)

```bash
# Default deny inbound, allow outbound
ufw default deny incoming
ufw default allow outgoing

# Allow SSH
ufw allow 22/tcp

# Allow OpenClaw Gateway from LAN only
ufw allow from 192.168.0.0/16 to any port 38745 proto tcp

# Allow WireGuard interface (all traffic on VPN)
ufw allow in on wg0
```

---

## 3. Container Architecture

### 3.1 Docker Compose Configuration

```yaml
# docker-compose.yml
version: "3.8"

services:
  shadow:
    image: ghcr.io/openclaw/openclaw:latest  # Multi-arch, includes arm64
    container_name: shadow
    network_mode: host
    restart: unless-stopped
    user: "1000:1000"

    environment:
      - HOME=/home/node
      - TZ=${TZ:-UTC}
      - NODE_OPTIONS=--max-old-space-size=1536
      - OPENCLAW_GATEWAY_TOKEN=${OPENCLAW_GATEWAY_TOKEN}
      - NODE_ENV=production

    volumes:
      - ${OPENCLAW_CONFIG_DIR:-./config}:/home/node/.openclaw
      - ${OPENCLAW_WORKSPACE_DIR:-./workspace}:/home/node/.openclaw/workspace

    healthcheck:
      test: ["CMD", "curl", "-sf", "http://127.0.0.1:38745/healthz"]
      interval: 30s
      timeout: 5s
      retries: 3
      start_period: 60s

    security_opt:
      - no-new-privileges:true

    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
```

### 3.2 Environment File

```bash
# .env
TZ=America/Los_Angeles          # Your timezone
OPENCLAW_GATEWAY_TOKEN=<random-secure-token>
OPENCLAW_CONFIG_DIR=/home/pi/shadow/config
OPENCLAW_WORKSPACE_DIR=/home/pi/shadow/workspace
OPENCLAW_GATEWAY_PORT=38745
```

### 3.3 Why Slim Image

The OpenClaw CI builds two variants per architecture:
- **Standard**: Includes optional packages (Chromium, Docker CLI)
- **Slim**: Minimal runtime only

For RPi 4, slim saves ~300-500MB disk and avoids pulling unused Chromium/Xvfb layers.

---

## 4. Directory Structure on Host

```
/home/pi/
├── shadow/
│   ├── docker-compose.yml        # Container orchestration
│   ├── .env                      # Environment variables (secrets)
│   ├── config/                   # Bind-mounted as ~/.openclaw in container
│   │   ├── openclaw.json         # Main configuration
│   │   ├── secrets/              # API keys, tokens
│   │   ├── channels/             # Channel-specific configs
│   │   └── db/                   # SQLite databases
│   ├── workspace/                # Agent working directory
│   ├── backups/                  # Local backup destination
│   └── scripts/
│       ├── backup.sh             # Daily backup script
│       ├── update.sh             # Pull & restart latest image
│       └── health-check.sh       # External health monitoring
```

File permissions:
```
config/          → 700 (owner only)
config/secrets/  → 700 (owner only)
.env             → 600 (owner read/write only)
workspace/       → 755
```

---

## 5. OS-Level Configuration

### 5.1 Boot Config (`/boot/firmware/config.txt`)

```ini
# Reduce GPU memory to minimum (headless, no display)
gpu_mem=16

# Enable 64-bit kernel
arm_64bit=1

# Optional: Overclock for better performance (with adequate cooling)
# over_voltage=6
# arm_freq=2000
```

### 5.2 Swap Configuration (zram preferred)

```
# zram: compressed swap in RAM — avoids SD card writes
# Provides ~2x effective compression, so 1GB zram ≈ 2GB swap capacity
# Installed via zram-tools package

/etc/default/zramswap:
  ALGO=zstd
  PERCENT=50        # Use 50% of RAM = 2GB zram → ~4GB effective swap
  PRIORITY=100
```

Fallback: 2GB swap file on SD card (only if zram insufficient).

### 5.3 Filesystem Optimizations

```bash
# /etc/fstab additions
tmpfs /tmp         tmpfs defaults,noatime,nosuid,nodev,size=256m 0 0
tmpfs /var/log     tmpfs defaults,noatime,nosuid,nodev,size=64m  0 0
tmpfs /var/tmp     tmpfs defaults,noatime,nosuid,nodev,size=128m 0 0

# Root filesystem: add noatime
# Change: /dev/mmcblk0p2  /  ext4  defaults       0  1
# To:     /dev/mmcblk0p2  /  ext4  defaults,noatime  0  1
```

### 5.4 Docker Data Directory

By default, Docker stores images/containers in `/var/lib/docker`. On SD card, this is fine but slow. If a USB SSD is attached:

```bash
# /etc/docker/daemon.json
{
  "data-root": "/mnt/ssd/docker",
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  }
}
```

---

## 6. Service Management

### 6.1 Startup Order

```
Boot
 ├── 1. systemd basic services
 ├── 2. Network (dhcpcd / NetworkManager)
 ├── 3. Docker Engine (systemd unit)
 ├── 4. WireGuard (wg-quick@wg0 systemd unit)
 └── 5. OpenClaw container (docker compose, restart: unless-stopped)
         ├── Gateway starts, binds :38745, :38746
         ├── Health check passes (/healthz, /readyz)
         └── Slack channel connects (Bolt)
```

### 6.2 systemd Service for Docker Compose

```ini
# /etc/systemd/system/openclaw.service
[Unit]
Description=Shadow AI Agent (OpenClaw)
After=docker.service network-online.target
Requires=docker.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
User=pi
WorkingDirectory=/home/pi/shadow
ExecStart=/usr/bin/docker compose up -d
ExecStop=/usr/bin/docker compose down
TimeoutStartSec=120

[Install]
WantedBy=multi-user.target
```

### 6.3 Scheduled Maintenance

```
# Cron jobs (crontab -e as pi user)

# Daily: restart container to reclaim leaked memory
0 4 * * * cd /home/pi/shadow && docker compose restart

# Weekly: pull latest image and recreate if updated
0 3 * * 0 cd /home/pi/shadow && docker compose pull && docker compose up -d

# Daily: backup config
0 2 * * * /home/pi/shadow/scripts/backup.sh
```

---

## 7. Data Architecture

### 7.1 Persistent Data

| Data | Location (in container) | Backed up? | Notes |
|------|------------------------|------------|-------|
| Configuration | `~/.openclaw/openclaw.json` | Yes | Main config YAML/JSON |
| API keys | `~/.openclaw/secrets/` | Yes (encrypted) | LLM + channel credentials |
| Session DB | `~/.openclaw/db/` | Yes | SQLite — conversations, memory |
| Workspace | `~/.openclaw/workspace/` | Optional | Agent-created files |
| Logs | Container stdout/stderr | No | Ephemeral, via Docker log driver |

### 7.2 Backup Strategy

```
/home/pi/shadow/scripts/backup.sh:

1. Stop container briefly (optional, for DB consistency)
   OR use SQLite .backup command for hot backup
2. tar -czf /home/pi/shadow/backups/openclaw-$(date +%Y%m%d).tar.gz \
     /home/pi/shadow/config/
3. Keep last 7 daily backups, delete older
4. Optional: rsync to remote/cloud storage
```

### 7.3 Data Flow

```
User Message (Slack)
  │
  ▼
Channel Adapter (Bolt)
  │
  ▼
Gateway Router (session lookup, DM policy check)
  │
  ▼
Agent Engine
  ├── Context: load from SQLite (conversation history, memory)
  ├── Tools: resolve from config (ClawHub skills, built-in tools)
  │
  ▼
LLM API Call (OpenAI/Anthropic)
  │  ├── Send: system prompt + context + user message + tools
  │  └── Receive: assistant response + optional tool calls
  │
  ▼ (if tool calls)
Tool Executor
  ├── Execute tool(s) in workspace
  ├── Return results to LLM for next turn
  └── Loop until final response
  │
  ▼
Response Router
  ├── Format for target channel
  ├── Save to session DB
  └── Send via channel adapter → User
```

---

## 8. Configuration Architecture

### 8.1 OpenClaw Configuration (`openclaw.json`)

```jsonc
{
  // Agent model — use a cost-effective model for always-on usage
  "model": "gpt-4o-mini",           // or "claude-haiku-4-5" for lower cost
  "fallback_model": "gpt-4o-mini",

  // Gateway settings
  "gateway": {
    "host": "0.0.0.0",              // Bind all interfaces (host networking)
    "port": 38745
  },

  // DM security policy
  "dm_policy": "pairing",           // Require pairing code for unknown senders

  // Agent identity
  "agent_name": "Shadow",

  // Channels — Slack only
  "channels": {
    "slack": { "enabled": true }
    // All other channels disabled
  },

  // Resource-conscious settings
  "browser": { "enabled": false },  // Disable Chromium
  "voice": { "enabled": false },    // Disable voice (no mic on headless Pi)

  // Session management
  "session_prune_days": 7,          // Auto-prune old sessions to save disk
  "max_concurrent_sessions": 5      // Limit parallel conversations
}
```

### 8.2 Environment Variable Hierarchy

```
Priority (highest to lowest):
1. Environment variables in docker-compose.yml / .env
2. ~/.openclaw/openclaw.json configuration
3. OpenClaw built-in defaults
```

---

## 9. Security Architecture

### 9.1 Defense Layers

```
Layer 1: Network
  ├── UFW firewall (deny all inbound except SSH + LAN:38745)
  ├── WireGuard VPN for remote access (existing home VPN server)
  └── Home router NAT (no inbound from internet by default)

Layer 2: Docker
  ├── Non-root user (node:1000)
  ├── no-new-privileges
  ├── Read-only container filesystem (optional: --read-only)
  └── Host network (trade: no network isolation for LAN access)

Layer 3: OpenClaw
  ├── DM pairing policy (unknown senders must pair first)
  ├── Gateway token authentication
  └── Inbound DMs treated as untrusted input

Layer 4: Host OS
  ├── SSH key-only auth
  ├── Fail2ban
  ├── Automatic security updates
  └── Minimal attack surface (headless, no GUI)
```

### 9.2 Secrets Management

```
Secrets stored in:  /home/pi/shadow/config/secrets/
Permissions:        700 (directory), 600 (files)
Owner:              pi:pi (UID 1000, matches container node user)

Secrets include:
  - LLM API keys (OpenAI, Anthropic, Bedrock credentials)
  - Gateway token (OPENCLAW_GATEWAY_TOKEN)
  - Slack session data (Bolt auth state)
```

---

## 10. Update & Rollback Strategy

### 10.1 Update Flow

```
1. Pull new image:
   docker compose pull

2. Check image digest:
   docker inspect --format='{{.RepoDigests}}' ghcr.io/openclaw/openclaw:latest

3. Recreate container:
   docker compose up -d

4. Verify health:
   curl -s http://127.0.0.1:38745/healthz

5. If unhealthy, rollback:
   docker compose down
   docker compose up -d --force-recreate  # Uses cached previous image
   # OR pin to known-good digest in docker-compose.yml
```

### 10.2 Version Pinning

For stability, pin to a specific image digest instead of `latest`:

```yaml
# docker-compose.yml
services:
  shadow:
    image: ghcr.io/openclaw/openclaw@sha256:<known-good-digest>
```

Update intentionally by changing the digest after testing.

---

## 11. Monitoring Architecture

### 11.1 Health Checks

```
Internal (Docker):
  curl -sf http://127.0.0.1:38745/healthz  → 200 OK = healthy
  curl -sf http://127.0.0.1:38745/readyz   → 200 OK = ready

External (cron script):
  /home/pi/shadow/scripts/health-check.sh
  - Check container is running
  - Check Gateway responds
  - Check CPU temp < 75°C
  - Check memory usage < 80%
  - Check disk space > 2GB free
  - Alert via Slack (self-message) or email on failure
```

### 11.2 Resource Monitoring

```bash
# Quick status check
docker stats shadow --no-stream

# Output example:
# CONTAINER   CPU %   MEM USAGE / LIMIT   NET I/O   BLOCK I/O
# shadow    2.5%    850MiB / 3.7GiB     --/--     10MB/5MB
```

### 11.3 Log Access

```bash
# Live logs
docker compose logs -f shadow

# Last 100 lines
docker compose logs --tail=100 shadow

# Logs are capped at 3 x 10MB files (30MB total) via logging config
```

---

## 12. Diagram: Component Interaction

```
         ┌──────────┐
         │ Slack │
         │  Cloud   │
         └────┬─────┘
              │ poll
              ▼
┌─────────────────────────────────────────┐
│         Channel Adapter                 │
│              Bolt                    │
└─────────────────┬───────────────────────┘
                  │
                  ▼
┌─────────────────────────────────────────┐
│            Gateway Router               │
│  - Session management                   │
│  - DM policy enforcement                │
│  - Message routing                      │
└─────────────────┬───────────────────────┘
                  │
                  ▼
┌─────────────────────────────────────────┐
│            Agent Engine                 │
│  - Context assembly                     │
│  - Tool resolution (ClawHub skills)     │
│  - Multi-turn conversation loop         │
└──────┬──────────────────┬───────────────┘
       │                  │
       ▼                  ▼
┌──────────────┐  ┌───────────────────┐
│  SQLite DB   │  │  External LLM API │
│  (sessions,  │  │  (OpenAI /        │
│   memory)    │  │   Anthropic /     │
│              │  │   Bedrock)        │
└──────────────┘  └───────────────────┘
```

---

## 13. Scaling Considerations (Future)

While out of scope for initial deployment, the architecture supports:

| Growth Path | How |
|------------|-----|
| More channels | Add to `openclaw.json`; monitor memory |
| USB SSD storage | Move Docker data-root + workspace to SSD |
| RPi 5 / 8GB upgrade | Same architecture, relax memory limits |
| Remote Gateway | Move container to cloud VPS; connect via WireGuard |
| Multiple agents | Separate containers with shared config volume |
