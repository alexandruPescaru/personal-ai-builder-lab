# ADR 0002: n8n and Telegram as the first orchestration interface

- Status: Proposed
- Date: 2026-12-22
- Project branch: `project-orchestrator-dev`

## Context
The Lab needs a mobile-first interface for task intake, progress, approvals and results. Telegram is the initial chat interface. n8n provides a visual workflow runtime and integration layer.

The Azure foundation includes a VNet-integrated Container Apps environment, PostgreSQL Flexible Server in a peered region, Key Vault and Storage Queues. However, the application database role, credential rotation, n8n secret access and webhook ingress have not been verified.

## Decision
Use n8n Community Edition as the initial orchestrator and Telegram as the first user-facing channel.
- Run n8n on Azure Container Apps.
- Use PostgreSQL for n8n persistence and a separate Lab task schema/database boundary.
- Keep PostgreSQL as the authoritative task state store.
- Use Azure Storage Queues only for task ID and schema-version dispatch notifications.
- Store large inputs, outputs and evidence in Blob Storage.
- Use a dedicated managed identity and Key Vault secrets for n8n.
- Expose only the required HTTPS webhook ingress.
- Require an explicit Telegram sender/chat allowlist.
- Keep n8n editor authentication separate from Telegram authentication.
- Use a single n8n main instance initially; defer queue mode and Redis until measured workload requires it.
- Run agent coding and QA workloads in isolated Container Apps Jobs, not inside n8n.
- Require human approval for GitHub merge, Azure deployment, RBAC and destructive operations.

## Consequences
Positive:
- Fast path to mobile-first task orchestration.
- Workflow definitions can be exported and reviewed in Git.
- Existing Azure PostgreSQL, Key Vault, Storage and ACA foundation can be reused after verification.
- Agent execution remains isolated from the orchestration control plane.

Trade-offs:
- One n8n instance is a limited availability model.
- Telegram requires a reachable public HTTPS webhook.
- A stable encryption key and database backup are critical.
- A minimum replica improves webhook responsiveness but adds baseline compute cost.
- n8n's own queue mode is intentionally deferred; Lab task dispatch uses Azure Storage Queues.

## Deployment gates
No production deployment until all are true:
1. PostgreSQL administrator credential rotation is verified at the database.
2. A dedicated n8n database and least-privilege role exist.
3. ACA-to-PostgreSQL private DNS and connectivity are verified.
4. Dedicated n8n managed identity and Key Vault access are tested.
5. Encryption key is stored and recoverable through the approved backup process.
6. Telegram sender/chat allowlist and bot credential are configured.
7. HTTPS ingress and webhook reachability are tested.
8. Cost and What-If outputs are reviewed.
9. Human approval is recorded.

## Rejected alternatives
- Running agent code inside n8n: rejected because the workflow control plane should not host untrusted coding workloads.
- Using PostgreSQL administrator credentials from n8n: rejected because it violates least privilege.
- Queue-mode n8n with Redis on day one: deferred due to added service and operational cost.
- Exposing the n8n editor without authentication: rejected.
