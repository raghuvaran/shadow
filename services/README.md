# Services

Standalone containers that run alongside Shadow on the Pi. Each service exposes a local HTTP API that Shadow can query — but Shadow has no access to the service's code, environment, or filesystem.

## Security Model

```
Shadow (OpenClaw)                   Services
┌──────────────┐                   ┌──────────────┐
│  container   │  HTTP requests    │  container   │
│  (host net)  │ ───────────────>  │  (bridge net)│
│              │  localhost:PORT    │              │
│  NO access:  │                   │  Owns:       │
│  - code      │  <───────────────  │  - creds     │
│  - env vars  │  sanitized JSON   │  - raw data  │
│  - volumes   │  (no PII)         │  - secrets   │
└──────────────┘                   └──────────────┘
```

**Boundaries enforced by:**
- Separate Docker networks (Shadow uses host, services use bridge)
- No shared volumes between Shadow and services
- Services bind to `127.0.0.1` only — not exposed to LAN
- Services strip sensitive fields (SSN, account numbers) before responding
- Shadow cannot `docker exec` into service containers (requires host SSH)

## Adding a Service

1. Create a directory under `services/`:
   ```
   services/
   └── my-service/
       ├── docker-compose.yml
       ├── .env.example
       ├── Dockerfile          # (if custom image)
       └── src/                # (application code)
   ```

2. Bind to `127.0.0.1:<PORT>` — pick an unused port above 39000
3. Add health check endpoint at `/healthz`
4. Document the API in the service's own README

## Port Allocation

| Port | Service |
|------|---------|
| 38745 | Shadow Gateway |
| 38746 | Shadow Bridge |
| 39100 | fin-api (financial) |

## Current Services

- [`fin-api/`](fin-api/) — Family banking aggregator (transactions, balances)
