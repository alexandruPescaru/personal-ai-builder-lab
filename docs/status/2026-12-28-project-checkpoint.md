# Project Status Checkpoint — 28 December 2026 (Telegram intake end-to-end acceptance)

## Purpose

This checkpoint records the verified repository and local runtime state after the first controlled end-to-end Telegram `/new` intake test. It supersedes the earlier 28 December checkpoint for the Telegram intake workstream. It is a resume point, not a declaration that the platform is production-ready.

## Executive summary

The controlled Telegram intake test **passed**. A real Telegram `/new` message reached the local n8n workflow through the temporary Cloudflare Quick Tunnel. n8n persisted one task through the dedicated PostgreSQL intake principal and returned the task ID to Telegram. The task remained accepted, required approval, had no worker profile and was not dispatched.

The workflow was then deactivated. PostgreSQL runtime quarantine was completed and verified: the runtime gate is closed; both runtime login principals are disabled and unbound. The outbox query returned zero rows. No queue dispatch, worker execution, approval, profile assignment or Azure runtime deployment occurred.

## Verified test evidence

| Item | Observed result |
|---|---|
| Workflow | `telegram-intake-v0.1`, 15 nodes |
| Telegram delivery | One controlled `/new` message received; Telegram returned “Task accepted” |
| n8n workflow | Activated for the controlled test, then confirmed **Inactive** |
| Tunnel | Temporary Quick Tunnel; public `/healthz` returned `status: ok` before activation |
| PostgreSQL database | Local `aibuilder_lab` |
| Intake principal | `lab_telegram_intake`; enabled and bound only during the test, then disabled and unbound |
| Runtime gate | Opened for the approved test, then quarantined; final `is_open = false` |
| Operator principal | `lab_operator_login` remained disabled and unbound |
| Outbox | `SELECT status, COUNT(*) FROM lab.task_outbox GROUP BY status` returned zero rows |
| Queue / worker / Azure runtime | No dispatch, worker execution or Azure runtime deployment |

### Accepted task

- Task ID: `b75ac614-946e-41a3-bef8-3ddae330200a`
- Source: `telegram-primary`
- Task type: `research`
- Status: `accepted`
- `requested_approval = true`
- `approval_required = true`
- `approved_at = NULL`
- `worker_profile = NULL`
- `dispatch_generation = 0`
- Task events:
  - `accepted` at `2026-12-28 20:57:54.831893+00`
  - `policy_evaluated` at `2026-12-28 20:57:54.832681+00`

The two pre-existing synthetic intake records also remained accepted, approval-required, without worker profiles and with dispatch generation zero. Their task IDs are `c0174851-49a1-4bd5-969c-e044c8a17c68` and `814c0022-7bae-4b5f-b55c-7bdd87e82a0c`.

### Quarantine evidence

After the test, the following were observed:

- `lab.runtime_control.singleton = true`
- `lab.runtime_control.is_open = false`
- `lab_operator_login.enabled = false`, `bound_login_oid = NULL`
- `lab_telegram_intake.enabled = false`, `bound_login_oid = NULL`
- n8n workflow `telegram-intake-v0.1` confirmed Inactive.
- No rows were returned by the grouped outbox status query.

The runtime was opened at `2026-12-28 20:53:36.628928+00`. The final quarantine state was verified after the test. No quarantine timestamp is recorded in this checkpoint.

## Current operational boundaries

- Keep `telegram-intake-v0.1` **inactive**.
- Keep the PostgreSQL runtime gate closed and runtime principals disabled/unbound.
- Do not send further Telegram `/new` requests or run another intake test without a separately approved test window and preflight.
- Do not assign a worker profile or approve the accepted task.
- Do not dispatch queue messages or execute workers.
- Do not deploy Azure runtime components.
- Do not expose an unrestricted n8n editor.
- Preserve the queue contract: messages contain only `task_id` and `schema_version`; `dispatch_generation` remains internal to PostgreSQL.
- PostgreSQL remains the authoritative task state store; Azure Storage Queue is delivery notification only.
- Human approval remains required for merges, deployments, destructive Azure operations, RBAC changes and network-boundary changes.

The test validates Telegram webhook delivery through the current temporary tunnel, n8n workflow execution and PostgreSQL intake persistence for this controlled case. It does not validate queue dispatch, worker execution, Azure runtime connectivity, or the `/status` and `/cancel` paths.

## Cloudflare tunnel status

The current interim hostname is:

`https://physically-gap-pizza-pools.trycloudflare.com/`

It passed a public `/healthz` check during this session. This is a temporary Quick Tunnel URL and is not a durable endpoint. Its availability depends on the running `cloudflared` process and the hostname may change when the tunnel is restarted.

GitHub issue [#28 — Set up a permanent Cloudflare Named Tunnel for n8n](https://github.com/alexandruPescaru/personal-ai-builder-lab/issues/28) remains open. Complete domain selection/registration, Cloudflare DNS delegation, Named Tunnel creation, Windows service installation, stable n8n webhook URL configuration and Cloudflare Access protection before treating the endpoint as persistent.

## Repository and governance

- Repository: `alexandruPescaru/personal-ai-builder-lab`
- Development integration branch: `project-orchestrator-dev`
- This checkpoint is being prepared on a separate documentation branch and should be merged through a pull request.
- Do not merge the development line into `main` as part of this checkpoint.
- Preserve the active branch rulesets and required branch naming checks.
- Do not stage or delete the local untracked `.local-backups/` directory.
- The previous checkpoint's local checkout details are historical and must be rechecked on resume; do not assume the current local branch or working tree from that older report.

## Next steps

### Resume safely

1. Fetch and prune origin.
2. Review and merge the checkpoint pull request into `project-orchestrator-dev` after the normal repository checks.
3. Switch the local checkout to `project-orchestrator-dev` and fast-forward from origin.
4. Confirm the working tree. Preserve `.local-backups/`; do not stage it.
5. Confirm the n8n workflow remains inactive and the PostgreSQL runtime gate remains closed before any further work.

### Next engineering increments

1. Complete issue #28: replace the Quick Tunnel with a permanent Cloudflare Named Tunnel and stable hostname. Protect the editor with Cloudflare Access while preserving Telegram webhook delivery.
2. Add persisted `/status` and `/cancel` operations with least-privilege authorization and tests.
3. Implement and test the transactional outbox dispatcher while preserving the exact queue message contract.
4. Implement queue consumers, lease recovery and result notification.
5. Plan a separate acceptance gate for the first isolated, non-coding worker only after dispatcher and consumer controls are complete.
6. Complete Azure OIDC identity, federation and GitHub environment configuration; verify What-If before any deployment.

Do not reopen the runtime gate or reactivate the Telegram workflow merely to resume repository work. Any further runtime test requires separate explicit approval and the full preflight/quarantine procedure.

## Checkpoint acceptance

This report is the resume point for the next working session. The controlled Telegram-to-n8n-to-PostgreSQL intake path passed for task `b75ac614-946e-41a3-bef8-3ddae330200a`. The system was returned to its safe state: workflow inactive, runtime gate closed, principals disabled/unbound, task accepted and undispatched, and outbox empty. No merge to `main`, queue dispatch, worker execution or Azure runtime deployment is authorized by this checkpoint.
