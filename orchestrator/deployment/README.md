# n8n deployment and operations

## Purpose
n8n is the first orchestration runtime for AI Builder Lab. It accepts authenticated Telegram commands, validates requests, creates durable task records, dispatches task IDs and reports task progress.

This folder contains deployment guidance and a local development stack. It does not deploy or configure Azure resources.

## Target Azure topology
- Azure Container Apps: one n8n main application in the existing VNet-integrated environment `cae-aibuilder-dev-swe-vnet`.
- PostgreSQL Flexible Server: use the existing private server `pg-aibuilder-db-che-64248`, after database connectivity and credential rotation are verified.
- Key Vault: store the n8n encryption key, PostgreSQL application credential and Telegram bot token.
- User-assigned managed identity: dedicated identity for n8n secret retrieval. Do not reuse the GitHub deployment identity or pull identity.
- Public HTTPS ingress: required for Telegram webhook delivery. Restrict n8n editor access; do not expose an unauthenticated editor.
- Azure Storage Queues: dispatch task IDs through `agent-tasks` and receive result notifications through `agent-results`.
- Blob Storage: store large task inputs, outputs and evidence in `artifacts`.

The ACA environment is VNet-integrated and PostgreSQL is in the peered Switzerland North VNet. Before deployment, verify DNS resolution from a container in ACA and verify the private database path. VNet peering alone does not prove application connectivity.

## Runtime model
Start with one n8n main instance using PostgreSQL persistence. Do not enable n8n queue mode for the first slice: queue mode adds a Redis-compatible service and separate workers. The Lab's Azure Storage Queue is the agent task transport; it is not a replacement for n8n's internal queue-mode backend.

Use a minimum of one replica for dependable webhook delivery. Scale-to-zero can introduce cold-start delay and Telegram webhook retries. Revisit replica count after measuring webhook latency and cost.

n8n is the workflow control plane, not the coding execution environment. Coding and QA tasks run in bounded Container Apps Jobs with task-scoped permissions.

## Required pre-deployment checks
1. Rotate the PostgreSQL administrator credential previously exposed. Verify the database-side password changed; updating a Key Vault secret alone is insufficient.
2. Create a dedicated PostgreSQL database and least-privilege application role for n8n. Do not use the administrator account.
3. Verify ACA-to-PostgreSQL private DNS resolution and TCP connectivity.
4. Create a dedicated n8n managed identity and grant only Key Vault secret-read access to required secrets.
5. Confirm the Key Vault network path from ACA.
6. Generate a high-entropy n8n encryption key. Store it in Key Vault and preserve it across restarts. Loss of this key can make stored credentials unusable.
7. Create a Telegram bot with BotFather. Store its token only in Key Vault / n8n credentials.
8. Define allowed Telegram user and chat IDs before enabling the trigger.
9. Configure the public HTTPS webhook URL and validate Telegram can reach it.
10. Review What-If, cost impact and rollback plan before applying Azure changes.

## Local development
Copy `.env.example` to `.env`, set a unique local encryption key and passwords, and set `N8N_IMAGE` to an explicitly approved n8n image tag. Do not commit `.env`.

```powershell
docker compose --env-file .env up -d
docker compose ps
docker compose logs -f n8n
```

Open `http://localhost:5678`. Local development binds to loopback only. It is not a Telegram webhook endpoint and must not be used for production credentials.

PostgreSQL also binds to loopback only on host port `55432` by default, forwarding to container port `5432`. This lets the Windows Codex worker connect to the local database at `127.0.0.1:55432`; it does not expose PostgreSQL to the LAN or Cloudflare Tunnel. Set `POSTGRES_HOST_PORT` in `.env` only if that local port is already in use.

Stop with `docker compose down`. Removing the local database volume is destructive: `docker compose down --volumes`.

## Named Tunnel URL preparation (issue #28)

The editor and webhook URLs serve different audiences. After separate deployment
approval, replace the corresponding local settings in the untracked `.env` with
the following values. Keep the existing encryption key and volume names.

```dotenv
N8N_HOST=n8n.apescaru.com
N8N_PROTOCOL=http
N8N_PORT=5678
N8N_EDITOR_BASE_URL=https://n8n.apescaru.com/
N8N_WEBHOOK_URL=https://hooks.apescaru.com/
```

Cloudflare terminates HTTPS. The connector uses HTTP on loopback. Keep secure
cookies, one trusted proxy hop, owner-only Access with MFA and connector JWT
validation on the editor. Only exact `GET /healthz` without a query is public
on the hooks host. Setting a URL does not publish a route.

Validate without starting containers from this directory using
`docker compose --env-file .env.example config --quiet`. Never print the
rendered configuration with real secrets. Keep Telegram inactive, skip trigger
tests and webhook registration, and leave the PostgreSQL runtime gate closed.
After an approved migration, verify the generated URLs, Access redirect,
health-only rule, zero registered webhooks and closed gate. If validation
fails, retain ingress restrictions and restore the saved configuration under
the approved rollback plan. Remove stale Quick Tunnel references before restart.

## Initial workflow slices
1. Telegram ingress and sender allowlist.
2. Command parsing and task envelope validation.
3. PostgreSQL task creation with idempotency key.
4. Azure Storage Queue dispatch containing only task ID and schema version.
5. Status polling / result notification.
6. Human approval callback for merge and deployment requests.

The queue message is a notification, not authoritative task state. PostgreSQL remains the source of truth. Do not send secrets, full task payloads or large artifacts in queue messages.

## Telegram security
- Use a private bot; do not publish the bot token.
- Validate sender ID and chat ID before processing commands.
- Reject group chats by default. Enable a group only through an explicit allowlist entry.
- Treat message text and attachments as untrusted input.
- Do not let a Telegram message grant new permissions or bypass approval gates.
- Do not expose the n8n editor through the bot webhook.
- Redact tokens, credentials and personal message content from logs.
- Rotate the bot token immediately if exposed.

## Operational controls
- Pin the approved n8n image version; do not deploy `latest`.
- Keep the encryption key stable across revisions.
- Use HTTPS for public ingress and secure cookies in production.
- Enable execution-data pruning and set a retention window.
- Do not persist successful execution payloads unless required.
- Set CPU, memory, timeout and replica limits.
- Back up PostgreSQL and test restoration.
- Export workflow definitions without credential values and review them in Git.
- Apply changes through pull requests and the protected project development branch.

## First-deployment non-goals
- n8n queue mode / Redis.
- Multiple n8n main replicas.
- Public unauthenticated editor.
- Direct coding-agent execution inside n8n.
- Automatic GitHub merge or Azure deployment.
- Storing task payloads as queue messages.
