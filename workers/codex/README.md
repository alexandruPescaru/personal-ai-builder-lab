# Local coding acceptance worker

Milestone B replaces the stdin/worktree prototype with one operator-reviewed
URL validation exercise. No listener, polling service, dispatcher, Telegram
command, automatic grant or deployment is included. The old stdin interface
is retired. Never run this launcher from n8n.

## Offline and disposable checks

From the repository root with Node 20.3+ and the locked dependencies installed,
run `npm --prefix workers/codex test`. Run `node workers/codex/integration.mjs`
with local Docker and trusted, preloaded postgres:16-alpine and node:20-alpine
images. The integration script creates its own networkless PostgreSQL container
with tmpfs data, no ports, synthetic principals and local trust authentication.
Only docker exec connects. The database expires after 180 seconds and is
removed on exit. The script injects fake source strings and never calls Codex.
It tests the actual migration, grants, optional SQL, review, exclusive delivery,
renewal, generated and independent suites, fenced completion and intake status.
It uses psql in place of the launcher pg client. It does not test the actual bot,
Windows prompts, model CLI, live gate, watchdog or role handoff timing.

## Future supervised run (requires separate authorization)

Keep /code disabled, workers and dispatchers stopped and the runtime quarantined
until a separately reviewed window with automatic quarantine. Back up the DB.
Review workers/codex/local-bridge.sql and install once as lab_owner after
migration 001 and grants only with database change approval. It needs schema
creation rights. The added schema has its own grants outside the existing lab
privilege checker. Verify only the operator can preview/approve and only the
coding worker can claim. Review the trigger on lab.tasks and test recovery
before rollout. The launcher cannot open or quarantine the runtime.

Use a trusted Windows host, native codex.exe, Git, local Docker and a reviewed
checkout. Independently verify the local origin/project-orchestrator-dev SHA
against the reviewed revision. No fetch occurs. The SHA scopes approval only.
No repository files are sent or checked out. Only this exact objective is accepted:

> Implement a pure JavaScript function that validates HTTPS portfolio project URLs. Include unit tests. Do not modify existing files, access GitHub or deploy anything.

Use separate sessions with only the corresponding loopback PostgreSQL URL
(127.0.0.1, explicit database and password, no query parameters). Inject secrets
from the local secret store. Never paste them into command lines or logs.

1. With only lab_operator_login enabled and LAB_OPERATOR_DATABASE_URL set,
   run Preview. Review task UUID, envelope, policy, permissions, SHA, two paths,
   execution limits, Unix expiry and SHA-256 digest. Reject any discrepancy.
2. Use the same values for Approve and type the requested confirmation.
   The database checks the snapshot under lock, assigns coding, approves and
   transfers generation one from the pending outbox into lab_local.delivery
   atomically. No Azure delivery is marked sent. Verify no dispatchable entry.
3. Quarantine between roles. Within five minutes of preview, enable only
   lab_worker_coding with LAB_WORKER_DATABASE_URL and confirm Execute once.
   A session advisory lock serializes launchers. The database reserves one
   fence, blocks direct claims and rejects replay. The worker rechecks the digest
   before committing. A digest binds review data and is not an authentication
   secret. Existing privileged roles and the launcher host must remain trusted.
4. Quarantine immediately afterward. Independently verify one terminal attempt,
   no pending dispatch, no test containers, and disabled credentials. Use the
   existing status function only during an authorized read window.

Example syntax from workers/codex with reviewed values in PowerShell variables

```powershell
.\Invoke-LabCodingTask.ps1 -Mode Preview -TaskId $id
.\Invoke-LabCodingTask.ps1 -Mode Approve -TaskId $id -Digest $digest -Expiry $expiry
.\Invoke-LabCodingTask.ps1 -Mode Execute -TaskId $id -Digest $digest
```

Execution uses a 60-second lease renewed every 15 seconds, a 180-second local
budget and one 140-second maximum read-only Codex call. The CLI needs its own
authentication and model connectivity. It runs in an empty temporary directory
with a filtered environment. No GitHub writes or repository tools are requested.
Generated code runs only in separate networkless, non-root, resource-limited
containers without host mounts. The acceptance paths exist only on tmpfs.
Tests are evidence of behavior, not proof that generated code is safe.
The default B.4 path persists a fixed summary and duration and discards the patch.
See [B.5 artifact review](ARTIFACTS.md) for the separately approved retention path.

## Stop and rollback

On mismatch, timeout or lost connectivity, stop the launcher, quarantine,
disable logins and inspect the task, fence, local receipt and outbox. Verify
the child process exited and remove only verified leftover lab-url containers
and temporary folders for that run. Never replay a receipt. Expiry prevents
claim but does not cancel a queued task. Under separate operator authorization
cancel an abandoned queue entry with lab.cancel_task. Recover an expired
running lease through the existing recovery procedure before reopening.
Preserve audit rows. Do not requeue reserved UUIDs or drop the guard with
outstanding reservations. Revert the worker release and revoke lab_local
runtime access under change control. Restore the backup only through a
separately approved recovery if database rollback is necessary.
