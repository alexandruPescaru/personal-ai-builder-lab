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
