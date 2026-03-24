# Shadow

A personal AI agent running [OpenClaw](https://github.com/openclaw/openclaw) on a Raspberry Pi 4, accessible via Slack.

## What is this?

Shadow turns a Raspberry Pi 4 into an always-on AI assistant you talk to through Slack. It runs the OpenClaw platform in Docker with optimizations for the Pi's 4GB RAM and 32GB SD card.

Companion services run in separate containers with strict security boundaries — Shadow queries them via local HTTP APIs but cannot access their code, credentials, or raw data.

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

deploy/                      # Shadow agent (OpenClaw)
  OPERATOR.md                # Full setup walkthrough (start here)
  README.md                  # Quick-start reference
  docker-compose.yml         # Container definition
  .env.example               # Environment variable template
  config/openclaw.json       # Agent configuration
  systemd/shadow.service     # Auto-start on boot
  crontab.shadow             # Scheduled maintenance
  scripts/                   # Setup, backup, update, health, metrics

services/                    # Companion containers (isolated)
  README.md                  # Security model, port allocation
  fin-api/                   # Family banking aggregator
```

## Architecture

```
                          ┌────────────────────┐
Slack Cloud  ──────────>  │  Shadow Gateway    │  ──────>  Anthropic API
                          │  (:38745, host net) │
                          └────────┬───────────┘
                                   │ HTTP (localhost)
                          ┌────────┴───────────┐
                          │  Services          │
                          │  (:39100+, bridge) │
                          │                    │
                          │  fin-api           │
                          │  (sanitized data)  │
                          └────────────────────┘
```

Shadow runs on the host network. Services run on isolated bridge networks, bind to `127.0.0.1`, and expose only sanitized JSON — no credentials, no PII. See [`services/README.md`](services/README.md) for the full security model.

## Design Documents

- [Requirements](docs/requirements.md) — hardware constraints, memory budget, storage plan, security model
- [Architecture](docs/architecture.md) — system diagrams, container layout, networking, monitoring, update strategy

## License

MIT
