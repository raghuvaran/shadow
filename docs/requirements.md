# Shadow (OpenClaw) on Raspberry Pi 4 - Requirements Document

## 1. Project Overview

**OpenClaw** is a personal AI agent platform (MIT licensed) that runs a local Gateway (WebSocket control plane) connecting to 20+ messaging channels (Slack, Telegram, Slack, Discord, Signal, etc.) and coordinating AI agent execution. It provides voice interaction, browser automation, cron scheduling, and a visual canvas UI.

**Goal**: Deploy OpenClaw on a Raspberry Pi 4 (4GB RAM, 32GB SD card) as an always-on personal AI agent named **"Shadow"**, accessible via Slack.

**Source**: https://github.com/openclaw/openclaw

---

## 2. Hardware Constraints

| Resource | Available | Notes |
|----------|-----------|-------|
| CPU | Broadcom BCM2711, quad-core Cortex-A72 @ 1.8GHz (ARM64) | 64-bit capable, decent single-thread perf for ARM |
| RAM | 4 GB LPDDR4 | Shared with GPU (default 76MB GPU allocation) |
| Storage | 32 GB SD card | ~28 GB usable after OS; SD I/O is slow (~40 MB/s seq) |
| Network | Gigabit Ethernet + WiFi 5 (802.11ac) | Wired recommended for reliability |
| USB | 2x USB 3.0, 2x USB 2.0 | Available for external storage if needed |
| Power | 5V/3A via USB-C | Must ensure adequate PSU to avoid throttling |

### Key Limitations
- **RAM is the primary bottleneck**: Node.js + dependencies + message processing can easily exceed 2-3GB
- **SD card wear**: Frequent writes (logs, SQLite, temp files) degrade SD cards; need write-reduction strategy
- **No GPU compute**: AI inference must happen via external APIs (OpenAI, Anthropic, etc.) — no local LLM
- **Thermal throttling**: Sustained CPU load can cause throttling without active cooling

---

## 3. Software Requirements

### 3.1 Operating System

| Requirement | Specification |
|-------------|---------------|
| OS | Raspberry Pi OS Lite (64-bit / arm64) — Bookworm-based |
| Kernel | Linux 6.x aarch64 |
| Desktop | **None** — headless server mode to save RAM |
| SSH | Enabled for remote management |

**Why 64-bit**: OpenClaw's Docker images target `linux/arm64`. Node.js 24 arm64 binaries are available. 32-bit would limit memory addressing and break compatibility.

### 3.2 Runtime Environment

**Option A: Docker (Recommended)**
| Component | Version | Notes |
|-----------|---------|-------|
| Docker Engine | 24.x+ | ARM64 builds available |
| Docker Compose | v2.x | Plugin mode (bundled with Docker) |
| OpenClaw Image | `ghcr.io/openclaw/openclaw:latest` | Multi-arch manifest includes `linux/arm64` |

**Option B: Native Node.js**
| Component | Version | Notes |
|-----------|---------|-------|
| Node.js | 24.x (recommended) or 22.16+ | ARM64 binaries from NodeSource or nvm |
| pnpm | 10.23.0 | Required package manager |
| Build tools | gcc, g++, make, python3 | For native module compilation (sharp, sqlite3, etc.) |

### 3.3 System Packages (Native install only)
```
git curl procps hostname lsof openssl ca-certificates
```

### 3.4 Optional Components

| Component | Purpose | RAM Cost | Recommended for RPi? |
|-----------|---------|----------|----------------------|
| Chromium + Xvfb | Browser automation / web scraping | ~300-500MB | **No** — too heavy for 4GB |
| Sandbox container | Isolated code execution | ~100-200MB | **No** — skip unless needed |
| ElevenLabs TTS | Voice synthesis | Minimal (API-based) | Yes, if voice is needed |
| WireGuard | VPN tunnel (existing home server) | ~2MB resident | **Yes** — already available |

---

## 4. Network & External Service Requirements

### 4.1 Required API Keys (minimum one LLM provider)
- **Anthropic API key (recommended) — primary model provider
- OR **AWS Bedrock** credentials — for Claude/other models

### 4.2 Messaging Channel

| Channel | Auth Method | Notes |
|---------|------------|-------|
| Slack | bot token pairing (Bolt) | No official API needed; uses web protocol |

**Only Slack is enabled.** All other channels (Telegram, Discord, Slack, Signal, etc.) are disabled to minimize resource usage.

### 4.3 Docker Networking: Host Mode

**Decision**: Use `network_mode: host` so the container shares the Pi's network stack directly.

| Capability | With `host` mode |
|------------|-----------------|
| Same IP as Pi on LAN | Yes |
| mDNS / Bonjour discovery | Yes |
| Direct access to LAN devices | Yes |
| Port mapping required | No — ports bind directly to host |
| Network isolation | None (acceptable for dedicated Pi) |

This gives OpenClaw first-class citizen access to the home network — no NAT, no bridge, no port forwarding. UPnP, mDNS, and all LAN protocols work natively.

### 4.4 Network Ports
| Port | Service | Notes |
|------|---------|-------|
| 38745 | Gateway WebSocket | Directly on Pi's IP via host networking |
| 38746 | Bridge | Directly on Pi's IP via host networking |
| 22 | SSH | For remote management |

### 4.5 DNS & Firewall
- Outbound HTTPS (443) to LLM APIs, messaging services
- Inbound: Only SSH (22) and optionally Gateway (38745) if exposing directly
- **WireGuard VPN** for secure remote access (existing home VPN server)
- **UFW** rules still apply since container uses host network stack

---

## 5. Storage Requirements

### 5.1 Space Budget (32GB SD card)

| Component | Estimated Size | Notes |
|-----------|---------------|-------|
| Raspberry Pi OS Lite (64-bit) | ~2.5 GB | Minimal headless install |
| Docker Engine + runtime | ~1.5 GB | |
| OpenClaw Docker image (slim) | ~1.0-1.5 GB | Slim variant recommended |
| OpenClaw config + workspace | ~500 MB | Grows over time |
| Node modules (native install) | ~1.5-2.0 GB | If not using Docker |
| Swap file | 2 GB | Critical for 4GB RAM |
| System overhead + logs | ~1 GB | |
| **Total estimated** | **~9-11 GB** | |
| **Free space remaining** | **~17-19 GB** | For workspace, media, logs |

### 5.2 SD Card Wear Mitigation
- Mount `/tmp` and `/var/log` as tmpfs (RAM-backed)
- Configure log rotation with aggressive limits
- Use `noatime` mount option on root filesystem
- Consider USB SSD for `/var/lib/docker` and OpenClaw workspace

---

## 6. Memory Budget

### 6.1 RAM Allocation (4 GB total)

| Component | Estimated Usage | Notes |
|-----------|----------------|-------|
| Linux kernel + system services | ~200-300 MB | Headless, minimal services |
| Docker daemon | ~100-150 MB | |
| OpenClaw Gateway (Node.js) | ~300-800 MB | Depends on active sessions/channels |
| OpenClaw CLI | ~100-200 MB | If running alongside |
| Slack (Bolt) | ~100-200 MB | Single channel |
| SQLite + sharp | ~50-100 MB | Image processing spikes higher |
| Swap headroom | 2 GB (on disk) | Performance degrades in swap |
| **Total estimated** | **~1.0-2.0 GB active** | |
| **Available headroom** | **~2.0-3.0 GB** | Sufficient with single Slack channel |

### 6.2 Memory Optimization Strategies
- Set `NODE_OPTIONS="--max-old-space-size=1536"` to cap V8 heap
- Single channel only (Slack)
- Disable browser automation (Chromium)
- Reduce GPU memory to 16MB: `gpu_mem=16` in `/boot/config.txt`
- Configure 2GB swap file (zram preferred for SD card longevity)

---

## 7. Performance Considerations

### 7.1 What Works Well on RPi 4
- Gateway WebSocket server (low CPU, event-driven)
- Text-based messaging (Slack)
- API-based AI inference (no local compute needed)
- Cron jobs and webhooks
- WireGuard VPN networking

### 7.2 What Will Struggle
- **Image processing** (sharp): Large images will be slow; set size limits
- **Multiple simultaneous conversations**: Each active session consumes memory
- **Build from source**: `pnpm install` + TypeScript build is very slow (~15-30 min) and needs 3GB+ RAM
- **Browser automation**: Chromium is too heavy; should be disabled
- **Voice wake-word detection**: CPU-intensive; not practical

### 7.3 Startup Time
- Docker container cold start: ~30-60 seconds
- Gateway readiness: ~15-30 seconds after container starts
- Total boot-to-ready: ~2-5 minutes (including OS boot)

---

## 8. Security Requirements

### 8.1 System-Level
- Change default `pi` user password
- SSH key-only authentication (disable password auth)
- Enable UFW firewall; allow only SSH + required ports
- Automatic security updates (`unattended-upgrades`)
- Fail2ban for SSH brute-force protection

### 8.2 OpenClaw-Level
- Set DM policy to `pairing` (default) — requires pairing code for unknown senders
- Store API keys in `~/.openclaw/` with strict file permissions (600)
- Use `OPENCLAW_GATEWAY_TOKEN` for Gateway auth
- Never bind Gateway to `0.0.0.0` without auth; access via WireGuard VPN

### 8.3 Docker-Level
- Run container as non-root user (default in OpenClaw image)
- `network_mode: host` — no network isolation (acceptable for dedicated Pi on trusted home LAN)
- Enable `no-new-privileges` security option
- Keep images updated for security patches
- Note: `NET_RAW`/`NET_ADMIN` capability drops are incompatible with host networking; rely on UFW instead

---

## 9. Reliability & Monitoring

### 9.1 Service Management
- Docker container restart policy: `unless-stopped` or `always`
- OR systemd service with `Restart=always` for native install
- Health check endpoint: `GET /healthz` and `GET /readyz` on port 38745

### 9.2 Monitoring
- Monitor with `docker stats` or lightweight Prometheus node exporter
- Set up alerts for: high memory usage (>80%), high CPU temp (>75°C), disk space (<2GB free)
- Log rotation: max 50MB total log retention

### 9.3 Backup Strategy
- Backup `~/.openclaw/` directory (config, conversations, keys)
- Automated daily backup to external storage or cloud
- SD card image backup monthly

---

## 10. Deployment Strategy Recommendation

### Recommended: Docker Compose (Slim Image)

**Rationale**:
1. Official ARM64 Docker images are built and tested in CI
2. Slim variant reduces image size and memory footprint
3. Easy updates via `docker compose pull && docker compose up -d`
4. `network_mode: host` gives first-class LAN access (mDNS, UPnP, same IP as Pi)
5. No need to manage Node.js versions or native build dependencies
6. Easy rollback via image pinning

### Alternative: Native Node.js

Only if Docker overhead (~250MB RAM) is unacceptable. Requires:
- Manual Node.js installation and updates
- Native compilation of C++ addons (sharp, better-sqlite3)
- systemd service configuration
- More complex update process

---

## 11. Messaging Channel

**Slack (Bolt)** — the sole messaging interface for Shadow.

- Uses the Bolt library (unofficial Slack Web protocol)
- Authentication via bot token pairing on first setup
- No official Meta API key required
- Moderate memory usage (~100-200MB)
- All other channels are disabled to conserve resources

---

## 12. Success Criteria

1. OpenClaw Gateway starts and passes health checks within 5 minutes of boot
2. Slack channel connected and responsive
3. AI agent responds to messages within acceptable latency (network-bound, not CPU-bound)
4. System runs stable for 24+ hours without OOM kills or crashes
5. Memory usage stays under 3GB during normal operation
6. CPU temperature stays under 70°C with passive cooling (or 80°C active)
7. SD card has >5GB free space after full installation
8. Remote management via SSH/WireGuard VPN is functional

---

## 13. Assumptions & Risks

### Assumptions
- Stable internet connection (wired Ethernet preferred)
- AI inference is fully API-based (no local models)
- RPi 4 is dedicated to OpenClaw (no other heavy services)
- User has basic Linux/Docker familiarity
- Fresh Raspberry Pi OS installation

### Risks
| Risk | Impact | Mitigation |
|------|--------|------------|
| OOM during build from source | Build fails | Use Docker (pre-built images) |
| SD card failure | Data loss, downtime | Use quality SD card (A2 rated); backup regularly; consider USB SSD |
| Thermal throttling under load | Degraded performance | Use heatsink + fan; monitor temps |
| OpenClaw update breaks ARM64 | Service down | Pin to known-good version; test updates before applying |
| Slack Bolt ban | Channel unavailable | Use official Meta Cloud API as fallback |
| Memory leak over time | OOM crash | Scheduled daily container restart; monitor memory trends |

---

## 14. Out of Scope

- Local LLM inference (RPi 4 lacks sufficient RAM/compute)
- Browser automation with Chromium
- Voice wake-word detection
- iOS/macOS/Android companion apps
- Multi-gateway clustering
- GUI/desktop environment on the RPi
