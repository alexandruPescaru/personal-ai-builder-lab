# Codex worker

This directory will contain the isolated Codex CLI worker image and runtime configuration.

The worker must:
- Use task-scoped repository access.
- Avoid privileged container execution.
- Enforce execution time and resource limits.
- Keep credentials out of logs and artifacts.
- Create feature branches and pull requests rather than committing to main.
- Return test results, changed-file summaries and execution metadata.

Interactive and autonomous model authentication must remain separate and explicit.
