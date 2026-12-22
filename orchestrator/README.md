# Orchestrator

The initial orchestration layer is n8n Community Edition.

Responsibilities:

- Accept and validate incoming tasks.
- Assign task IDs and persist workflow state.
- Dispatch asynchronous work.
- Route results between specialist workflows.
- Manage retries, timeouts and failure states.
- Request human approvals for consequential actions.
- Send progress and completion notifications.

Keep workflow definitions version-controlled. Do not store credentials in workflow exports.

## State and dispatch

PostgreSQL is the authoritative task state store. Azure Storage Queues are transport channels:

- `agent-tasks`: task ID and schema version.
- `agent-results`: task ID and result notification reference.

Use the schemas in `contracts/`. Queue messages must not contain credentials or large payloads. Store large inputs and outputs in the `artifacts` blob container and reference them by URI.

The orchestrator must create a task record before enqueueing. Use the task UUID as an idempotency key. A duplicate delivery must not create a second active execution.

See `docs/orchestration-and-worker-contracts.md` for lifecycle, state transitions and retry semantics.
