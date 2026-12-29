# Workers

Workers provide isolated execution environments for bounded tasks.

The preferred Azure execution target is on-demand Azure Container Apps Jobs. Coding and test workers should not run continuously when idle.

Worker responsibilities:

- Fetch a task ID and schema version.
- Read and validate the authoritative task record.
- Claim a task lease before execution.
- Check out the required GitHub branch when repository access is required.
- Execute the assigned skill or coding task.
- Run relevant tests and checks.
- Publish artifacts and task status.
- Exit after completion or timeout.

## Contracts and safety

Use `contracts/task-envelope.schema.json` and `contracts/task-result.schema.json`. Do not trust queue payloads without schema validation and a database state check.

Workers must be idempotent, time-bounded and least-privileged. A task's permission list must be enforced by the orchestrator and worker runtime. Do not infer repository write permission from the worker image or agent role.

The first worker should validate tasks and return structured results without GitHub write permissions. Add coding capability only after queue, lease, result and artifact handling are verified.

## Outbox dispatcher

The initial dispatcher implementation is in
[outbox-dispatcher](outbox-dispatcher/README.md). It claims one ready delivery
from PostgreSQL, sends only `task_id` and `schema_version` to the task queue,
and records the send outcome. It does not change task state. Its unit tests use
fake database and queue adapters; live dispatch remains separately gated.

## Local Windows operator helper

The repository also includes a Windows-local operator agent in [local-powershell](local-powershell/README.md). It exposes fixed Git, Docker, Azure CLI read-only, file-inspection and local validation tools through a local MCP stdio server. Git synchronization and test execution require a Windows approval dialog. It is not an Azure worker, queue consumer or n8n runtime, and it does not expose a network listener or permit arbitrary command execution. Local history and result files are stored under the current Windows user's LocalAppData. Direct PostgreSQL task persistence remains disabled while the runtime gate is closed; the local MCP server must not bypass that boundary.
