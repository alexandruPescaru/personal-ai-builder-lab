# Local Codex coding worker

This is a one-notification Windows host prototype. It accepts exactly
`task_id` and `schema_version`, then asks PostgreSQL to claim that task. The
database envelope, approval, assignment, lease and fencing token remain
authoritative. The worker starts Codex only for an approved queued `coding`
task assigned to the `coding` profile with `repo:read`, `repo:branch-write`
and `model:inference` permissions.

The worker creates a worktree outside the source checkout, named with the task
ID and PostgreSQL fence. Codex runs there with the `workspace-write` sandbox,
automatic approval review, no subagents, web search disabled and ephemeral
session data. It does not push, merge, open a pull request, deploy, send queue
messages or execute the task unless PostgreSQL returns an eligible claim.
Task worktrees are retained for operator review.

Git and Codex child processes receive a small Windows path/runtime environment
allowlist. The PostgreSQL URL and other `LAB_*` settings are not inherited by
the task process.

## Local setup

Requirements: Node.js 20+, Git, PostgreSQL connectivity for a separately
provisioned worker login, and the Codex CLI installed and signed in by the
operator. The CLI uses its existing local sign-in; do not copy auth files or
put API keys in the task environment.

From this directory, install the pinned PostgreSQL client and run fake-backed
tests:

```powershell
npm install
npm test
```

Set these process environment values in a local terminal or a protected
secret manager. Do not commit the database connection string:

```powershell
$env:LAB_WORKER_DATABASE_URL = '<connection string for the dedicated worker login>'
$env:LAB_REPOSITORY_ROOT = 'C:\Users\alexa\personal-ai-builder-lab'
$env:LAB_WORKTREE_ROOT = 'C:\Users\alexa\lab-task-worktrees'
$env:LAB_WORKER_BASE_BRANCH = 'project-orchestrator-dev'
```

Optional settings are `LAB_WORKER_LEASE_SECONDS` (10–7200, default 60),
`LAB_GIT` (default `git`) and `LAB_CODEX` (default `codex`). The worktree root
must be outside the source repository. Use a worker database login whose
PostgreSQL session identity is bound to the `coding` worker profile and has
only the migration-granted worker functions.

## One notification

The queue body contract is represented locally as a single JSON line. This
prototype does not read or send Azure queue messages:

```powershell
'{"task_id":"<approved-queued-task-uuid>","schema_version":"1.0"}' | node .\index.mjs
```

PostgreSQL must have the runtime gate open for this worker identity, and the
task must already be approved, queued, assigned to `coding`, and policy
current. The worker does not open the gate, enable principals or change intake
policies. A no-row claim means no task ran. A successful claim increments the
fence, which the worker supplies to lease renewal and completion. If lease
renewal fails, the Codex process is stopped and no completion is written.

## Current prototype boundary

The repository's current local database evidence has no enabled/bound worker
principal and no `coding` intake policy. Therefore this code and its tests do
not establish a live end-to-end run. Provisioning a worker identity, adjusting
policy or opening the runtime gate requires a separate reviewed database
change and controlled-test approval. No such changes are included here.
