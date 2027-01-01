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
renewal, predefined and independent suites, fenced completion and intake status.
It uses psql in place of the launcher pg client. It does not test the actual bot,
Windows prompts, model CLI, live gate, watchdog or role handoff timing.

On Windows run `node workers/codex/integration.mjs --local` for the separate
operator-local path with a throwaway DPAPI vault. This covers duplicate IDs,
source mismatch, cancellation after quarantine, transaction rollback, claim,
review and disabling the policy. It also exercises delivery to a temporary Git remote with a simulated draft response. Use `--artifacts` for the synthetic Telegram
retention regression. Neither option changes the deployed Telegram template.
Run `pwsh -NoProfile -File workers/codex/tests/launcher.ps1` for mocked prompts,
argument order and cancellation without launching Node.

## Diagnosing a stopped run

Run `node workers/codex/integration.mjs --failure` on Windows for a synthetic
module rejection through disposable local intake, approval and completion.
The test verifies the stored code, one attempt, no retained content and a
closed fixture. No model or production connection is required.

On exit 2, inspect the launcher's JSON output or the authorized task result
after quarantine. Failures use the existing optional `error` field, for
example `{"code":"CODING_MODULE_SENSITIVE","retryable":false}`. Successful results
omit it. On exit 1, check the launcher's error stream. A startup failure,
lost lease or uncertain completion cannot reliably record a result. Preserve
only the fixed code in operational notes. Never log subprocess output,
credentials, generated text, exception messages or stacks.

| Code suffix after `CODING_` | Stage to check |
| --- | --- |
| LAUNCH, CLAIM, LEASE | Launcher preflight or connection, claim transaction, lease renewal |
| PREPARE, GENERATE | Retention preflight, generation workspace or cleanup |
| MODEL_PROCESS, MODEL_TIMEOUT | CLI invocation or its own time limit |
| OUTPUT_READ, OUTPUT_JSON, OUTPUT_SHAPE | File access or size, JSON parsing, module-only contract |
| INSPECT, MODULE_SCAN, TEST_SCAN | Plan or base verification, implementation filter, test filter |
| VALIDATE, INDEPENDENT_SUITE, TRUSTED_SUITE | Validator or indicated suite, including container and report failures |
| PACKAGE, VAULT_WRITE | Patch and bundle construction, encrypted storage |
| CANCELLED, DEADLINE | External stop or overall execution budget |
| DISCARD, COMPLETION_DENIED | Cleanup failure or explicit database refusal |
| COMPLETION_UNKNOWN, RECEIPT | Missing completion acknowledgement or failed receipt after successful completion |
| UNKNOWN | Unrecognized internal stage |

Scanner codes start with CODING_MODULE_ or CODING_TEST_. SENSITIVE flags
credential-like or private text, CHARSET disallowed characters, SYNTAX a
parse failure, IMPORT an unexpected dependency, NAME a denied identifier,
COMPUTED a dynamic member lookup and CONSTRUCT disallowed syntax. SCAN is the
fallback. Inspect the rule with synthetic input before considering a new task.
Never reissue a generation just to diagnose an earlier rejection.

These are stage indicators. A suite code alone cannot establish that an assertion
failed. Reconcile the task, fence, result and local receipt before any further
action. An ambiguous acknowledgement leaves the sealed package inaccessible.
Never resubmit automatically or infer success from a file. Earlier results
without codes cannot be diagnosed retroactively. Refresh reviewed launcher
and monitor pins, including diagnostics.mjs, before a future supervised run.

## Future supervised run (requires separate authorization)

Keep /code disabled, workers and dispatchers stopped and the runtime quarantined
until a separately reviewed window with automatic quarantine. Back up the DB.
Review workers/codex/local-bridge.sql and install or upgrade as lab_owner after
migration 001 and grants only with database change approval. It needs schema
creation rights. The added schema has its own grants outside the existing lab
privilege checker. Verify only the operator can preview/approve and only the
coding worker can claim. Review the trigger on lab.tasks and test recovery
before rollout. The launcher cannot open or quarantine the runtime.

### Optional local intake

Only upgrade a known, owner-controlled B.4 schema after verifying its grants,
delivery table and trigger. Drain queued and running tasks first. Installation
preserves delivery history and leaves a new local policy absent. Separately
authorize the owner-only call `SELECT lab_local.configure_intake(true)` under
quarantine. Include the exact returned policy version and rules in the reviewed
runtime manifest, ordered by bot_ref and task_type. The operator-local coding
entry sorts before telegram-primary. Never loosen the manifest comparison.

Use the reviewed merge SHA for every launcher mode. HEAD and the local origin
integration ref must match it and workers/codex must be clean. The Node CLI now
expects that SHA immediately after the UUID. Retire wrappers pinned to an old
commit, Telegram source or an empty delivery table. Rehearse new watchdog
bindings before authorizing any role. Never pass both role URLs to one process.

With only the operator active, generate one UUIDv4 and retain it before Submit.
Submit builds a fixed approval-required task in PostgreSQL. It creates no
Telegram update and grants no model execution. A duplicate returns created=false.
After a lost response check the existing UUID. Never retry with a new UUID.
Quarantine after submission. During the next operator window verify v3,
operator-local, local:authorized-operator, artifact:write and the full digest.
Telegram v1/v2 reviews keep their prior shape. The same operator login is trusted
for creation and approval. Human confirmation and watchdogs remain external
controls. Cancel an abandoned submission by UUID under separate authorization.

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
# Submit only for a new local task. Run subsequent modes in their authorized windows.
.\Invoke-LabCodingTask.ps1 -Mode Submit -TaskId $id -ReviewedBase $sha
.\Invoke-LabCodingTask.ps1 -Mode Preview -TaskId $id -ReviewedBase $sha
.\Invoke-LabCodingTask.ps1 -Mode Approve -TaskId $id -ReviewedBase $sha -Digest $digest -Expiry $expiry
.\Invoke-LabCodingTask.ps1 -Mode Execute -TaskId $id -ReviewedBase $sha -Digest $digest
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

For local intake, cancel or finish outstanding tasks, re-establish quarantine
and have the owner call `SELECT lab_local.configure_intake(false)` under change
control. Verify disabled status and update the reviewed manifest with the new
version, retaining the disabled row. Preserve source events and delivery records.
Disabling intake does not delete artifacts. Follow the artifact expiry runbook.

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

See [managed portfolio tasks](PROJECTS.md) for the separate local project queue, validation, draft PRs and recovery.

See [cloud task activation and recovery](CLOUD.md) for the separate Azure worker and GitHub project adapter.
