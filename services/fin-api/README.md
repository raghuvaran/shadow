# fin-api

Family banking aggregator. Connects to bank accounts and exposes sanitized transaction/balance data via a local HTTP API.

## Security

- Bank credentials and raw account data stay inside this container
- API responses are sanitized: no SSNs, full account numbers, or auth tokens
- Binds to `127.0.0.1:39100` — only reachable from the Pi itself (Shadow)

## API

| Endpoint | Description |
|----------|-------------|
| `GET /healthz` | Health check |
| `GET /accounts` | List accounts (masked numbers, balances) |
| `GET /transactions?account=<id>&days=30` | Recent transactions |
| `GET /balances` | All account balances summary |

## Setup

```bash
cp .env.example .env
# Edit .env with bank credentials
docker compose up -d
```

## Development

```
fin-api/
├── docker-compose.yml
├── .env.example
├── Dockerfile
└── src/
```
