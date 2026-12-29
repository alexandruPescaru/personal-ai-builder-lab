# Project Checkpoint — 29 December 2026 (PostgreSQL and n8n)

## Repository state

- Integration branch: `project-orchestrator-dev`
- Verified checkpoint: `9c7105a` (merged PR #35)
- PR #34 added persisted `/status` workflow support; PR #35 added the outbox dispatcher implementation.
- The local working tree is clean except for the pre-existing untracked `.local-backups/` directory. Preserve it.

## Verified local runtime observations

- `deployment-n8n-1` and `deployment-postgres-1` were running; the PostgreSQL container reported healthy.
- A loopback GET to n8n `/healthz` returned HTTP 200 with `{"status":"ok"}`.
- The local PostgreSQL container belongs to the n8n development stack. This session did not inspect credentials or query the task database.
- No workflow was activated, no task database operation was run, no queue message was sent and no worker was executed.

## Implemented state

- The controlled `/new` end-to-end test from 28 December passed through n8n and the temporary Quick Tunnel. Its task remained accepted, approval-required and undispatched; the workflow was then deactivated and PostgreSQL quarantine was verified. See the [28 December checkpoint](2026-12-28-project-checkpoint.md) for task-level evidence.
- The versioned workflow now includes UUID-validated `/status` using `lab.get_task_status()` through the restricted intake principal. Its exported `active` state is false. Local workflow tests pass, but the new PostgreSQL node has not been runtime-tested.
- `/cancel` remains unavailable because the database function requires the separate operator role. Do not bind an operator credential to the Telegram intake workflow without an approved security design.
- The dispatcher uses `lab.claim_outbox()` and `lab.finish_outbox()`. Its tests use fake adapters and confirm that messages contain only `task_id` and `schema_version`. The dispatcher has not been started or connected to PostgreSQL or Azure.
- n8n's saved local workflow was not compared with the current versioned export in this session.

## Current gates and risks

- The last verified task-database state in the 28 December checkpoint was gate closed, with runtime principals disabled and unbound. This session made no task-database changes, but did not independently re-query that state.
- n8n and the local n8n database container are healthy. That does not verify connectivity to the separate task database.
- The dispatcher package dependencies are pinned directly, but npm is unavailable in this environment. A lockfile and container build remain unverified.
- PostgreSQL credential rotation, the application database role and private connectivity remain deployment gates.
- No Azure identity/RBAC, network, public webhook or deployment changes are included.

## Safe next steps

1. Reconcile the inactive local n8n workflow export and confirm both PostgreSQL nodes use only the restricted intake credential. Do not expose credential values.
2. Obtain a specific approval for one controlled `/status` node test. Define the synthetic task ID, preflight manifests, allowed database operation and quarantine checks. Keep the Telegram trigger inactive and do not send a Telegram message.
3. Before any task database call, follow the guarded runtime activation and immediate quarantine procedure in the database operations README. Keep the gate closed outside that approved window.
4. Separately decide a least-privilege cancellation authorization design and the mapping between worker profiles and task types before implementing those capabilities.
5. Keep live queue dispatch, worker execution, Azure deployment and public tunnel changes behind their separate approvals.
