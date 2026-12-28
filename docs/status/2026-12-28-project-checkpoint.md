# Project Status Checkpoint — 28 December 2026

## Purpose

This report records the verified repository, orchestration, database and governance state at the end of the 28 December 2026 working session. It is a checkpoint, not a declaration that the platform is production-ready.

## Executive summary

The repository is synchronized and the recent branch cleanup is complete. The development branch contains the merged Telegram intake negative-path tests. The local n8n/PostgreSQL integration has passed a dedicated least-privilege connection test, and the PostgreSQL runtime gate is closed. The Telegram intake workflow remains inactive. Queue dispatch, worker execution and Azure runtime deployment remain intentionally out of scope.

## Verified repository state

| Item | Checkpoint |
|---|---|
| Repository | `alexandruPescaru/personal-ai-builder-lab` |
| Local active branch | `main` |
| Local `main` | Matches `origin/main` at `e9157ebe6cfd39e1418975ef280d5d1811771a54` |
| Remote `main` | `e9157ebe6cfd39e1418975ef280d5d1811771a54` |
| Remote `project-orchestrator-dev` | Merge commit for PR #25: `872a6fe29db1f847774d3b5842685cead30b989f` |
| Remote branches | `main` and `project-orchestrator-dev` only (plus symbolic `origin/HEAD -> origin/main`) |
| Working tree | No tracked changes; untracked `.local-backups/` remains intentionally untouched |
| Local recovery branch | `recovery/stash-savepoint-2026-12-28` preserved |
| Branch cleanup | Closed/unmerged PR #16 branch deleted from remote; fetch/prune confirmed the remaining remote branch list |

The local `project-orchestrator-dev` branch was previously confirmed at the PR #25 merge commit. The current local checkout is `main`. Do not remove the recovery branch or `.local-backups/` as part of routine cleanup.

## Completed in this workstream

- PR #25, **test: add Telegram intake negative-path coverage**, merged into `project-orchestrator-dev` on 28 December 2026.
  - Merge commit: `872a6fe29db1f847774d3b5842685cead30b989f`.
  - The added test suite was run in Docker using `node:20-alpine`; observed result: **11/11 tests passed**.
  - Tests do not call Telegram, PostgreSQL, n8n or Azure.
- Local repository `main` fast-forwarded to `origin/main`; both resolve to `e9157ebe6cfd39e1418975ef280d5d1811771a54`.
- Closed/unmerged PR #16's branch `copilot/fix-branch-naming-convention` was deleted from origin. A subsequent fetch/prune confirmed only the two long-lived remote branches remain.
- PostgreSQL security review completed.
- Dedicated n8n-to-PostgreSQL connection test completed locally using the least-privilege intake principal.
- A synthetic intake record was verified in PostgreSQL:
  - Task ID: `c0174851-49a1-4bd5-969c-e044c8a17c68`.
  - Telegram update ID: `987654321`.
  - State: `accepted`.
  - Approval: required.
  - Worker profile: none.
  - Dispatch generation: `0`.
  - Outbox: no entry.
- `lab.quarantine_runtime()` confirmed the runtime gate closed; runtime principals were disabled and their login bindings cleared.

## Current operational boundaries

The following controls remain in force:

- The n8n workflow `telegram-intake-v0.1` remains **inactive**.
- Do not activate the Telegram trigger or expose a public webhook.
- Do not dispatch queue messages or execute workers.
- Do not deploy Azure runtime components.
- Do not open the PostgreSQL runtime gate except for a separately approved, bounded test with explicit preconditions and post-test quarantine.
- Do not assign a worker profile or approve the synthetic task.
- Queue messages must contain only `task_id` and `schema_version`. Keep `dispatch_generation` internal to the PostgreSQL outbox.
- PostgreSQL remains the authoritative task state store; Azure Storage Queue is delivery notification only.
- Human approval remains required for merges, deployments, destructive Azure operations, RBAC changes and network-boundary changes.

The local connection test proves the dedicated database connection and the recorded intake result. It does **not** prove that the complete n8n workflow executes end to end, that Telegram webhook delivery works, or that Azure queue dispatch and workers work.

## Architecture state

| Component | State at checkpoint |
|---|---|
| Telegram bot | Local prototype; basic command handling |
| n8n | Local instance; workflow imported but inactive |
| PostgreSQL task persistence | Implemented; local security and persistence checks completed |
| n8n PostgreSQL credential | Dedicated least-privilege connection tested locally |
| Full task-envelope validation in n8n | Must be verified before workflow acceptance |
| `/new` end-to-end workflow | Not yet accepted end to end |
| `/status` and `/cancel` persistence paths | Not implemented/accepted |
| Transactional outbox dispatcher | Not implemented |
| Azure Storage Queue delivery | Not implemented |
| Queue consumers and lease recovery runtime | Not implemented |
| Azure Container Apps Job workers | Not deployed |
| Azure OIDC plan/deploy identities and federation | Setup and live workflow verification remain pending |
| GitHub branch rulesets | Active on `main` and `project-orchestrator-dev`; preserve current settings |

## Next steps

### 1. Resume local repository work safely

1. Confirm `.local-backups/` contains only the intended local backup material; do not stage it.
2. Fetch origin and switch to `project-orchestrator-dev`.
3. Fast-forward the local development branch to the remote head.
4. Confirm the working tree is clean apart from the intentionally retained backup directory.

### 2. Close the Telegram intake integration gap

1. Compare the imported local n8n workflow with `orchestrator/workflows/telegram-intake-v0.1.json`.
2. Verify sender/chat authorization occurs before database access.
3. Add or verify full validation against `contracts/task-envelope.schema.json`; command-level validation alone is insufficient.
4. Confirm the PostgreSQL node uses the dedicated `lab_telegram_intake` credential.
5. Keep the workflow inactive. Do not execute it until a separate controlled test is approved and its runtime-gate preconditions are independently checked.

### 3. Complete controlled acceptance only when explicitly authorized

1. Define the test window and synthetic update ID.
2. Verify the approved local database, intake principal, login binding, source and policy.
3. Open the runtime gate only for the approved test.
4. Verify accepted task state, approval required, no worker profile and no outbox entry.
5. Quarantine immediately and verify the gate is closed, principals disabled and bindings cleared.
6. Record evidence with secrets redacted. A test is a pass only when every expected result is observed.

### 4. Continue platform integration in dependency order

1. Verify PostgreSQL administrator credential rotation and remote private connectivity before any remote runtime connection.
2. Implement and test the outbox dispatcher while preserving the queue contract.
3. Implement queue consumers, lease recovery and result notification.
4. Implement persisted `/status` and `/cancel` operations.
5. Only then plan the first isolated, non-coding worker and its separate acceptance gates.

### 5. Keep infrastructure and release work separate

- Complete Azure OIDC identity, federation and GitHub environment configuration.
- Run and verify the GitHub Actions What-If workflow.
- Preserve the active branch rulesets and required naming checks.
- Do not merge the 37-commit development line into `main` as part of this checkpoint. Integration to `main` is a separate release decision.

## Resume command sequence

Run from PowerShell in the repository:

```powershell
git -C $repo fetch --prune origin
git -C $repo switch project-orchestrator-dev
git -C $repo pull --ff-only origin project-orchestrator-dev
git -C $repo status --short --branch
git -C $repo rev-parse HEAD
git -C $repo rev-parse origin/project-orchestrator-dev
```

Expected: local and remote development branch SHAs match. The untracked `.local-backups/` directory may remain visible; do not stage or delete it.

## Checkpoint acceptance

This checkpoint is ready to use as the resume point for the next session. No merge to `main`, queue dispatch, worker execution, runtime deployment or public webhook activation is authorized by this report.
