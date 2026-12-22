# Contributing

## Branch convention

All new branches must use:

    <name>-<short-title>

Both parts use lowercase kebab-case. The name is the human contributor's GitHub username or the agent's assigned slug.

Examples:
- `alexandru-update-readme`
- `researcher-competitor-analysis`
- `developer-add-queue-worker`
- `qa-add-integration-tests`

Use one branch per coherent change. Avoid generic branch names.

The existing `bootstrap/azure-bicep-foundation` branch is a one-time exception for the initial infrastructure bootstrap PR #2. It must not be used as a pattern for future work.

## Pull requests

- Target `main`.
- Keep changes focused and reviewable.
- Include a clear summary and validation evidence.
- Identify risks and deployment impact.
- Do not merge your own pull request.
- Do not bypass required checks or human review.

## Commit messages

Use concise imperative messages, for example:

    Add branch governance and agent rules

## Validation

Run relevant tests, linters and infrastructure validation before requesting review. Include exact commands and results in the pull request. State clearly when validation could not be completed.
