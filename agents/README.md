# Agents

Logical agent roles are defined here. Each agent should have a documented input contract, output contract, allowed tools, permissions, timeout and evaluation rubric.

Initial roles:

- Orchestrator
- Researcher
- Product manager
- Validator
- Architect
- Developer
- QA / reviewer
- Evaluator

Do not create a dedicated always-on service for each role by default. Prefer reusable skills executed by bounded workflows and on-demand workers.

## Task contracts

All agent tasks use the versioned task envelope in `contracts/task-envelope.schema.json`. All worker responses use `contracts/task-result.schema.json`.

Agent role does not grant permissions. Every task must declare its execution mode, timeout and explicit permission set. The orchestrator must reject unsupported or excessive permissions before dispatch.

Agent outputs should reference durable artifacts rather than embedding large documents in queue messages. Code changes must be delivered through feature branches and pull requests.
