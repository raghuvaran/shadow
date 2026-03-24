# Shadow

A personal AI agent running [OpenClaw](https://github.com/openclaw/openclaw) on a Raspberry Pi 4, accessible via Slack.

## What is this?

Shadow turns a Raspberry Pi 4 into an always-on AI assistant you talk to through Slack. It runs the OpenClaw platform in Docker with optimizations for the Pi's 4GB RAM and 32GB SD card.

**Key choices:**
- **LLM**: Anthropic Claude (via API) — no local inference
- **Channel**: Slack (socket mode)
- **Networking**: Docker host mode for direct LAN access
- **Monitoring**: Home Assistant via MQTT

## Hardware

- Raspberry Pi 4, 4GB RAM, 32GB SD card
- Wired Ethernet recommended
- Heatsink or fan for sustained load

## Getting Started

See [`deploy/OPERATOR.md`](deploy/OPERATOR.md) for step-by-step instructions covering everything from flashing the SD card to sending your first message.

For a quick-start reference once the Pi is ready, see [`deploy/README.md`](deploy/README.md).

## Repository Layout

```
docs/                        # Design documents
  requirements.md            # Constraints, memory budget, security
  architecture.md            # System diagrams, networking, data flow

deploy/                      # Everything that goes on the Pi
  OPERATOR.md                # Full setup walkthrough (start here)
  README.md                  # Quick-start reference
  docker-compose.yml         # Container definition
  .env.example               # Environment variable template
  config/openclaw.json       # Agent configuration
  systemd/shadow.service     # Auto-start on boot
  crontab.shadow             # Scheduled maintenance
  scripts/
    setup.sh                 # One-shot Pi provisioning
    backup.sh                # Daily config + DB backup
    update.sh                # Image pull + restart
    health-check.sh          # System health monitor
    ha-metrics.sh            # Home Assistant MQTT metrics
```

## Architecture

```
Slack Cloud  -->  Shadow Gateway (:38745)  -->  Anthropic API
                       |
                  OpenClaw Agent
                  (sessions, tools, cron)
                       |
                  SQLite (persistent)
```

The container runs with `network_mode: host` so it sits directly on the home network — same IP as the Pi, no port mapping, full mDNS/UPnP access.

## Design Documents

- [Requirements](docs/requirements.md) — hardware constraints, memory budget, storage plan, security model
- [Architecture](docs/architecture.md) — system diagrams, container layout, networking, monitoring, update strategy

## License

MIT
