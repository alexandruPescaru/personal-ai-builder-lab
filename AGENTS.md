# Agent operating rules

These rules apply to every AI agent, coding assistant and automated workflow working in this repository.

## Branch model

The repository uses an integration branch per project and a protected repository release branch:

- `main`: stable, reviewed integration branch. Never use it as a working branch.
- `project-<project-slug>-dev`: long-lived development/integration branch for one project or independently deliverable workstream.
- `<agent-or-user>-<short-title>`: short-lived task branch created from that project's dev branch.

Examples:
- `project-orchestrator-dev`
- `project-research-agent-dev`
- `developer-add-queue-worker` (only when the task belongs to the repository-wide foundation)
- `developer-orchestrator-add-task-dispatch`
- `alexandru-orchestrator-update-contracts`

Use lowercase kebab-case. Project slugs must be stable and unique. Do not create a project dev branch for a one-file or trivial change; use a short-lived branch from the relevant existing project dev branch.

## Required branch and pull-request workflow

1. Read the relevant README, agent instructions and applicable docs.
2. Check the current branch and working tree.
3. Identify the project/workstream that owns the change.
4. For project work, create or use `project-<project-slug>-dev`. Create it from the latest `main` only when starting that project workstream; do not reset an existing dev branch to main.
5. Create a short-lived task branch from the project's dev branch. For repository-wide foundation work, branch from `main`.
6. Make one focused change. Do not mix unrelated project work.
7. Run relevant tests, linters and validation. Never claim a check passed unless its output confirms it.
8. Review the diff for secrets, generated files and unrelated changes.
9. Commit with a clear imperative message.
10. Open a pull request:
    - Task branch → its matching `project-<project-slug>-dev`.
    - Project dev branch → `main` only for an intentional integration/release.
    - Repository-wide foundation branch → `main`.
11. Include summary, validation evidence, risks, security/cost impact and deployment impact.
12. Wait for checks and human review. A pull request is not permission to merge.
13. Never enable auto-merge or merge automatically. A human must make the final merge decision and perform the merge after reviewing the PR and checks.

Do not open task PRs directly against `main` when a project dev branch exists. Do not merge a project dev branch into `main` as part of routine task completion.

## Protected operations

Agents must not:
- Push directly to `main`.
- Bypass branch protection, required checks or review requirements.
- Approve their own pull requests.
- Merge, enable auto-merge or deploy without explicit human approval.
- Change GitHub rulesets, branch protection, repository permissions or secrets without explicit human authorization.
- Apply destructive Azure changes, RBAC changes or network boundary changes without an approved plan.
- Commit secrets, credentials, local audit exports or personal data.
- Modify agent policies or their own operating instructions without a pull request and human review.

## Pull request quality

Every pull request must state:
- What changed and why.
- Target project/workstream and target branch.
- Files or components affected.
- Tests and validation performed, including exact commands.
- What was not tested.
- Security, cost and operational impact.
- Whether infrastructure changes are included.
- Any required human action.

If validation cannot run, state the blocker. Do not fabricate results.
