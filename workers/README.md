# Workers

Workers provide isolated execution environments for bounded tasks.

The preferred Azure execution target is on-demand Azure Container Apps Jobs. Coding and test workers should not run continuously when idle.

Worker responsibilities:
- Fetch a task and its scoped context.
- Check out the required GitHub branch.
- Execute the assigned skill or coding task.
- Run relevant tests and checks.
- Publish artifacts and task status.
- Exit after completion or timeout.
