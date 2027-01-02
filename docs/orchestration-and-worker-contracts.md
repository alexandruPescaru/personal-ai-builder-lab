# Orchestration and worker contracts

## Purpose

This document defines the first transport and lifecycle contract between n8n, Azure Storage Queues, PostgreSQL and on-demand worker jobs.

The contracts are deliberately independent of a specific agent framework. Agent roles are logical capabilities. A task is executed by a worker profile with a declared permission set and bounded runtime.

## Existing Azure resources

The current inventory records:

- Storage queues: `agent-tasks` and `agent-results`.
- Blob container: `artifacts`.
- PostgreSQL Flexible Server: `pg-aibuilder-db-che-64248` in Switzerland North.
- Runtime managed identity: `id-aibuilder-runtime-swe`.

Verify current Azure state and identity permissions before connecting a runtime. Do not assume the runtime identity is already configured for every operation described here.

## Components and ownership

| Component | Owns |
|---|---|
| Telegram adapter | User identity mapping, command parsing and user-facing notifications |
| n8n | Workflow orchestration, dispatch, retry policy and approval coordination |
| PostgreSQL | Authoritative task state, transitions, leases, event history and idempotency |
| `agent-tasks` | Task dispatch messages; transport only |
| Container Apps Job | One bounded task execution |
| `artifacts` | Durable task inputs and outputs |
| `agent-results` | Result notification messages; transport only |
| GitHub | Source, branches, commits, pull requests and engineering evidence |

PostgreSQL is the source of truth for task state. Queue visibility or message deletion must not be treated as the authoritative task status.

## Task envelope

The versioned JSON Schema is in `contracts/task-envelope.schema.json`.

Required fields:

- `schema_version`: currently `1.0`.
- `task_id`: UUID used as the idempotency key.
- `created_at`: UTC timestamp.
- `requested_by`: stable internal user reference, not a Telegram access token.
- `task_type`: research, product, validation, architecture, coding, QA or evaluation.
- `objective`: bounded task description.
- `execution_mode`: interactive or autonomous.
- `timeout_seconds`: hard upper bound for the worker.
- `permissions`: explicit capabilities requested for this task.

Optional context can reference a repository, base branch, issue and existing artifacts. Do not place full large documents or secrets in queue messages. Store large inputs in Blob Storage and pass an artifact URI.

The queue message must never contain:
- GitHub installation tokens.
- Azure access tokens.
- Database passwords or connection strings.
- Telegram bot tokens.
- Model provider API keys.
- Private keys or other credentials.

## Result envelope

The versioned JSON Schema is in `contracts/task-result.schema.json`.

A result identifies the task and worker, reports a terminal status, and can reference artifacts and GitHub outputs. Error messages must be sanitized before publication. Do not include prompt dumps containing secrets, environment variables or raw credential-bearing exceptions.

## Task state machine

```mermaid
stateDiagram-v2
    [*] --> accepted
    accepted --> queued
    accepted --> cancelled
    queued --> accepted: policy invalidated
    queued --> running
    queued --> cancelled
    running --> succeeded
    running --> failed
    running --> timed_out
    running --> cancelled
    running --> needs_approval
    needs_approval --> queued: approved
    needs_approval --> cancelled: rejected
    failed --> queued: retry allowed
    timed_out --> queued: retry allowed
```

Allowed transitions must be enforced in PostgreSQL transactionally. A worker cannot mark a task succeeded if it does not hold the current lease.

## Delivery and idempotency

Azure Storage Queues provide at-least-once delivery. Duplicate messages are expected and must not create duplicate work.

1. n8n creates the task record and event in PostgreSQL before enqueueing.
2. The task message contains the task ID and schema version.
3. The worker atomically claims the task using a lease with an expiry time.
4. If the task is already terminal or has a valid active lease, the duplicate message is acknowledged without starting another worker.
5. The worker renews its lease while running.
6. On completion, the worker writes the result and terminal state transactionally, then emits a result notification.
7. If a worker crashes, the lease expires and a retry policy can requeue the task.

Use bounded retries with exponential backoff and jitter. After the configured retry limit, retain the task's failed or timed-out state and sanitized failure evidence. Avoid infinite queue poison loops.

The local [task persistence foundation](../orchestrator/database/README.md)
uses a transactional outbox: task state, events and dispatch intent commit
together. Dispatch generations remain internal; queue notifications still
contain only the task ID and schema version. Any valid, delayed notification may
trigger the next eligible claim. Database status, eligibility and fencing—not
the notification generation—govern execution. The dispatcher and lease recovery
process are not yet implemented. The dispatcher receives the authorized profile
as internal routing metadata, never as part of the queue message. Future routing
and acknowledgement must not discard a notification solely because a worker
of the wrong profile could not claim it.

Every task remains accepted without a dispatch entry until an operator assigns
its worker profile and PostgreSQL evaluates a trusted source/type/permission
policy. An envelope's optional profile and approval flag are requests, not
authorization. If execution approval is required, it is a separate decision and both conditions
must be satisfied before dispatch. PostgreSQL checks the authenticated worker
principal's profile at claim time. The claim returns the authorized profile
separately from the unchanged envelope. Worker leases bind to the authenticated
login and durable principal UUID as well as a monotonic fencing counter.
Policy changes invalidate affected queued work and require re-evaluation and
fresh authorization; old outbox rows remain as history and only the current
generation is dispatchable. Running tasks are not silently interrupted.
An authorized operator may cancel accepted or queued tasks; stale notifications
cannot revive them. PostgreSQL authenticates the intake principal and its
source binding, but Telegram sender authentication remains the adapter's duty.

## Worker lifecycle

1. Receive task ID and schema version.
2. Claim the task lease and receive the authoritative envelope and assigned profile.
3. Validate the envelope against the JSON Schema.
4. Enforce the authorized profile and task permission policy.
5. Resolve scoped credentials at runtime using managed identity or a task-specific GitHub App installation token.
6. Fetch referenced artifacts and repository context.
7. Execute the assigned skill in a task-specific workspace.
8. Run the required checks and collect evidence.
9. Upload output artifacts with checksums.
10. Create a feature branch and pull request for code changes. Never push to `main`.
11. Publish a sanitized result and update task state.
12. Remove the workspace and exit.

Workers must have CPU, memory, execution timeout and concurrency limits. Do not use privileged containers. Do not mount Docker socket or host paths.

## GitHub permissions

Use a repository-scoped GitHub App installation. Grant only the permissions required by the worker:

- Contents: read; grant write only to coding workers that create branches and commits.
- Pull requests: read/write only where the worker opens or updates PRs.
- Issues: read/write only where task creation or status updates require it.
- Checks: read; write only for an explicitly implemented check-reporting workflow.

Do not put an installation token in PostgreSQL, Storage Queue messages or artifacts. Mint short-lived tokens just before the operation and keep them in process memory.

## Human approval

Require a human approval before:
- Merging a pull request.
- Deploying application or infrastructure changes.
- Applying destructive Azure operations.
- Changing RBAC, network boundaries or GitHub repository governance.
- Granting a task permissions outside its approved policy.

An agent can request approval and report evidence. It cannot approve its own request.

## First implementation slice

The first runtime increment should be a non-coding worker that validates a task envelope and returns a structured result. This proves queue dispatch, PostgreSQL state transitions, managed identity access, artifact handling and notifications without granting repository write permissions.

Only after that succeeds should the coding worker receive branch and pull-request permissions.

## Operational metrics

Record at minimum:

- Task queue age and depth.
- Task duration and retry count.
- Worker start failures and timeout count.
- Task completion status.
- Artifact bytes and upload failures.
- Model input/output tokens and estimated cost.
- Human approval wait time.
- GitHub branch and PR outcomes.

Never log access tokens, secrets, private prompts containing credentials or raw environment dumps.
