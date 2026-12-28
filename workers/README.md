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

## Local Windows operator helper

The repository also includes a separate local PowerShell helper in [local-powershell](local-powershell/README.md). It is not an Azure worker, queue consumer, n8n integration or remote shell. It provides fixed local inspection actions and explicitly approved Git fetch/fast-forward operations. It does not expose a network listener or permit arbitrary command execution.
