# Activepieces 🔁

Self-hosted Activepieces (Community Edition) with a webhook-only public gateway.

| What | Where | Reachable from |
| --- | --- | --- |
| UI and admin | http://localhost:8095 | this computer only |
| Webhook gateway | http://localhost:8097 | this computer; the internet once a tunnel is added |

## Start

```powershell
cd activepieces
powershell -ExecutionPolicy Bypass -File .\setup.ps1   # once: generates the secrets
docker compose up -d --wait
```

- **Create your account right away** at http://localhost:8095. The first account is the
  administrator; after it, sign-up is invitation only.
- **Back up `.env.local`.** Without `AP_ENCRYPTION_KEY`, saved connections cannot be
  decrypted, even from a full database backup.
- The first start downloads the piece catalog (a few minutes, about 1.7 GB RAM in the app).

## What protects it

| Layer | What it does |
| --- | --- |
| No open router port | Public access only through an outbound Cloudflare Tunnel |
| Local front door | `activepieces-ui` serves port 8095 to this computer only; other host names get `421` |
| Gateway allow-list | Only `/api/v1/webhooks/<flow id>`, `.../sync` and `GET /redirect`; the rest is 404 |
| Limits | 5 req/s per caller, 10 req/s per webhook, 20 req/s total (with bursts); 5 MB body |
| Worker firewall | Flows reach the internet and the app only: not your LAN, this PC or the database |
| Tunnel firewall | The tunnel reaches the gateway only, whatever the Cloudflare dashboard says |
| Secrets | Random, gitignored; the worker holds only its own token |
| Code steps | `SANDBOX_CODE_ONLY`: no environment, no network, no npm packages |

Flows that must call something on your LAN need an explicit `ACCEPT` line in
`x-netguard` **and** the address in `AP_SSRF_ALLOW_LIST`.

## Authenticate every webhook ⚠️

The trigger's default is **None**: anyone who has the URL can run the flow. In the
**Catch Webhook** trigger set **Authentication**:

| Choice | Use when | Set |
| --- | --- | --- |
| HMAC Signature | the sender signs requests (GitHub, Stripe-like) | secret, header name, prefix |
| Header Auth | you control the sender | e.g. `x-hook-secret` + 32 random bytes in hex |
| Basic Auth | the sender only supports it | long random password |

Good to know:

- A rejected asynchronous call still answers `200`; the flow just does not run.
- HMAC has no replay protection: for payments, also check an event ID or timestamp.
- `/sync` needs a **Return Response** step, or the caller gets `408` after 30 s.
- App triggers (GitHub, etc.) that register their own webhook do their own checks,
  which vary by piece.

## Publish (not done by this repo)

Use a **new** tunnel and hostname; leave the Appsmith tunnel alone.

1. Create your admin account first.
2. Cloudflare dashboard: **Networking > Tunnels > Create Tunnel**. Copy only the token.
3. Save it as `TUNNEL_TOKEN=...` in `activepieces/.env.tunnel.local`.
4. In the tunnel: **Routes > Add route > Published application**, hostname
   `hooks.example.com`, service URL `http://activepieces-gateway:8080`.
5. Put `AP_FRONTEND_URL=https://hooks.example.com` in `activepieces/.env.local`.
6. `docker compose --profile tunnel up -d --wait`
7. Add one rate limiting rule (the Free plan allows one): path starts with
   `/api/v1/webhooks/`, 50 requests per 10 s per IP, action Block.
8. Test from outside: `https://hooks.example.com/` must be `404`.
9. Turn flows off and on again so their webhooks register with the new address.

Keep the UI on `localhost`. Do **not** add a route to the app. If you ever need the UI
remotely, that is a separate hostname behind Cloudflare Access and a deliberate change
to the tunnel firewall. Do not put Access in front of the webhook hostname: senders
cannot log in.

**Optional paths** (commented in `gateway/nginx.conf`): approval/resume links and Slack-style
app events. File links (`/api/v1/files/...`) are also closed, so a service that must
download a file from your instance will fail until you allow that path.

## Connect an AI agent (MCP)

Server URL: `http://localhost:8095/mcp/platform`, then sign in. No custom header is needed:
`activepieces-ui` tells the app the host **and port**. Without that, Activepieces builds
sign-in links for port 80, so sign-in fails and the 15-minute access token cannot be renewed.

## Operate

```powershell
docker compose ps -a
docker compose logs -f activepieces-app activepieces-worker
docker compose --profile tunnel down        # stop; data is kept
```

Never add `-v` to `down`: it deletes the database.

**Backup**

```powershell
docker compose exec -T activepieces-postgres pg_dump -U activepieces -d activepieces -Fc -f /tmp/activepieces.dump
docker compose cp activepieces-postgres:/tmp/activepieces.dump "$HOME\activepieces.dump"
```

Keep the dump and a copy of `.env.local` outside this repository: it is public.

**Upgrade:** read the
[breaking changes](https://www.activepieces.com/docs/install/reference/breaking-changes),
back up, change the three `ghcr.io/activepieces/activepieces` tags together, then
`docker compose up -d --wait`.

**If the worker is unhealthy** after one of the `netguard` containers restarted on its
own: `docker compose up -d --force-recreate activepieces-netguard activepieces-worker`.

## Privacy notes

- Telemetry is off. The piece catalog and pieces are downloaded from Activepieces and npm.
- Upstream's default "cloud OAuth apps" remain available: connecting through them sends
  the token exchange through Activepieces' service. Use your own OAuth app (redirect URL
  `<AP_FRONTEND_URL>/redirect`) or set `AP_CLOUD_AUTH_ENABLED=false` to avoid that.
