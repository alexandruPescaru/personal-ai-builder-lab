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
