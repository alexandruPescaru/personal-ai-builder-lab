# Project Checkpoint — 29 December 2026 (PostgreSQL and n8n)

## Repository state

- Integration branch: `project-orchestrator-dev`
- Verified checkpoint: `9c7105a` (merged PR #35)
- PR #34 added persisted `/status` workflow support; PR #35 added the outbox dispatcher implementation.
- The local working tree is clean except for the pre-existing untracked `.local-backups/` directory. Preserve it.

## Verified local runtime observations

- `deployment-n8n-1` and `deployment-postgres-1` were running; the PostgreSQL container reported healthy.
- A loopback GET to n8n `/healthz` returned HTTP 200 with `{"status":"ok"}`.
- PostgreSQL contains separate `n8n` and `aibuilder_lab` databases. The task queries and controlled test ran only against `aibuilder_lab`.
- The n8n workflow remained inactive. A mock Telegram trigger item exercised the `/status` route through its PostgreSQL node; no live Telegram update or response was sent.
- The n8n PostgreSQL node returned task `814c0022-7bae-4b5f-b55c-7bdd87e82a0c` with status `accepted`, `attempt_count = 0`, and `updated_at = 2026-12-28T12:28:11.058Z`.
- After the test, `lab.runtime_control.is_open = false`; both `lab_telegram_intake` and `lab_operator_login` were disabled and unbound. The task had no outbox rows.
- No queue message was sent, no worker was executed, and no task approval or profile assignment was performed.

## Implemented state

- The controlled `/new` end-to-end test from 28 December passed through n8n and the temporary Quick Tunnel. Its task remained accepted, approval-required and undispatched; the workflow was then deactivated and PostgreSQL quarantine was verified. See the [28 December checkpoint](2026-12-28-project-checkpoint.md) for task-level evidence.
- The versioned workflow includes UUID-validated `/status` using `lab.get_task_status()` through the restricted intake principal. Its exported `active` state is false. The PostgreSQL status node has now passed one controlled runtime test using a mock Telegram update and an existing synthetic task.
- `/cancel` remains unavailable because the database function requires the separate operator role. Do not bind an operator credential to the Telegram intake workflow without an approved security design.
- The dispatcher uses `lab.claim_outbox()` and `lab.finish_outbox()`. Its tests use fake adapters and confirm that messages contain only `task_id` and `schema_version`. The dispatcher has not been started or connected to PostgreSQL or Azure.
- n8n's saved local workflow was not compared with the current versioned export in this session.

## Current gates and risks

- The task database is quarantined: the gate is closed and both runtime principals are disabled and unbound. The status task remains accepted, approval-required, unapproved, without a worker profile, and with dispatch generation zero. Its outbox has no rows.
- n8n and the local PostgreSQL container are healthy. The tested n8n credential successfully reached the separate task database through the restricted intake principal during the controlled window.
- The dispatcher package dependencies are pinned directly, but npm is unavailable in this environment. A lockfile and container build remain unverified.
- PostgreSQL credential rotation, the application database role and private connectivity remain deployment gates.
- No Azure identity/RBAC, network, public webhook or deployment changes are included.

## Safe next steps

1. Reconcile the inactive local n8n workflow with the versioned export and remove the temporary pinned trigger mock after the test. Do not expose credential values.
2. Build the first bounded worker path around the existing PostgreSQL claim/lease contract. Keep live queue dispatch, worker execution, Azure deployment and public tunnel changes behind their separate approvals.
3. Decide the least-privilege cancellation authorization design and map worker profiles to task types before implementing those capabilities.
