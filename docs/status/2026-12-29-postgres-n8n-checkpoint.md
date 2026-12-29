# Project Checkpoint — 29 December 2026

## Repository state

- Latest merged integration commit: `3c8276d` on `project-orchestrator-dev` (PRs #36–#38 merged).
- This checkpoint accompanies the coding-intake feature branch. Its proposed changes have not been merged.
- Preserve the pre-existing untracked `.local-backups/` directory.

## Verified local runtime state

- The controlled Telegram `/new` intake test and the synthetic n8n `/status` node test passed in their respective approved windows.
- PostgreSQL was returned to quarantine after the status test. The last user-provided verification showed `runtime_control.is_open = false`, both existing principals disabled and unbound, and no outbox row for the synthetic task.
- Local Docker inspection found n8n and PostgreSQL running. It did not show a `cloudflared` container; the Windows service state has not been inspected.
- No queue message has been sent and no worker has run.

## Implementation state

- PR #38 added the one-notification Windows Codex worker. It uses PostgreSQL claim, lease renewal, fencing and completion, and refuses tasks outside the `coding` profile.
- The coding-intake branch proposes workflow v0.2 with `/code <objective>`, a strict coding envelope, workflow tests, and an administrator-run PostgreSQL preparation script. The workflow export is inactive and has not been imported into local n8n.
- The preparation script creates a dedicated disabled coding principal and approval-required `telegram-primary` / `coding` policy. It does not activate the principal or open the gate. It has not been run against the local database.
- A follow-up worker check requires the exact permissions `repo:read`, `repo:branch-write` and `model:inference`; this follow-up is included in the coding-intake proposal and is not yet merged.
- The current database evidence has no coding worker principal or coding intake policy. `/code` cannot reach a policy-current runnable task until these are prepared.

## Cloudflare tunnel

- The user reports registering a new domain with Cloudflare. The exact domain/hostname has not been provided, and Named Tunnel routing, the Windows service and n8n webhook configuration have not been verified.
- Keep the tunnel as n8n ingress only. Do not expose the Codex worker or PostgreSQL through it. Protect the editor with Cloudflare Access while preserving Telegram webhook delivery.
- Issue [#28](https://github.com/alexandruPescaru/personal-ai-builder-lab/issues/28) still includes domain registration in its scope and should be reconciled once the hostname is known.

## Validation and gates

- Workflow tests: 20 passed.
- Codex worker tests: 5 passed, including rejection of extra permissions.
- Workflow JSON parsed and remained inactive; `git diff --check` passed.
- PostgreSQL preparation SQL was not executed. No live Codex, n8n `/code`, queue, Telegram or tunnel test was performed.
- Installing `pg@8.23.1` was blocked by npm registry DNS (`ENOTFOUND`); the worker CLI dependency remains uninstalled in this environment.

## Next steps

1. Review the coding-intake pull request targeting `project-orchestrator-dev`; do not merge it to `main`.
2. Provide the registered domain so issue #28 and the stable n8n hostname can be updated accurately. DNS, service and webhook changes remain separate operations.
3. Review and, when authorized, run the PostgreSQL preparation script as the trusted administrator. Verify the gate stays closed and the coding principal remains disabled and unbound.
4. Plan a separate controlled coding acceptance that includes operator assignment/approval and explicit permission to activate the required principals, open the gate and execute one synthetic task. No Azure queue dispatch is required for the local one-shot prototype.
