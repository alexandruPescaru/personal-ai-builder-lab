# Contributing

## Branch convention

Use project-specific development branches for substantial work:

- Project integration: `project-<project-slug>-dev`.
- Human task branch: `<github-username>-<short-title>`.
- Agent task branch: `<assigned-agent-slug>-<short-title>`.

Examples:
- `project-orchestrator-dev`
- `alexandru-orchestrator-update-contracts`
- `developer-orchestrator-add-task-dispatch`

Use lowercase kebab-case and one focused branch per change.

## Pull requests

- Task branches target their matching project dev branch.
- Project dev branches target `main` only for deliberate integration or release.
- Repository-wide foundation changes may target `main`.
- Include a clear summary, validation evidence, risks and deployment impact.
- Do not approve your own pull request.
- Do not merge automatically or enable auto-merge. A human makes the final merge decision.
- Do not bypass required checks or human review.

## Commit messages

Use concise imperative messages, for example:

    Add project branch workflow

## Validation

Run relevant tests, linters and infrastructure validation before requesting review. Include exact commands and results. State clearly when validation could not be completed.
