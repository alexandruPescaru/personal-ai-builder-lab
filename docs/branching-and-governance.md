# Branching and repository governance

## Branch topology

Use a separate development branch for each substantial project or independently deliverable workstream.

| Branch | Purpose | Created from | Pull requests target |
|---|---|---|---|
| `main` | Stable, reviewed integration and release branch | — | Never a task target |
| `project-<project-slug>-dev` | Project-specific integration branch | Latest `main` when the project starts | `main` for deliberate integration/release |
| `<agent-or-user>-<short-title>` | Short-lived task branch | Matching project dev branch | Matching project dev branch |
| `<agent-or-user>-<short-title>` | Repository-wide foundation task | Latest `main` | `main` |

Examples:
- `project-orchestrator-dev`
- `project-research-agent-dev`
- `developer-orchestrator-add-task-dispatch`
- `alexandru-orchestrator-update-contracts`

Use lowercase kebab-case. The project dev branch is long-lived and isolated from other project work. Task branches are disposable and focused. Do not create a new project dev branch for a trivial change.

## Branch naming

- Project integration branches: `project-<project-slug>-dev`.
- Human task branches: `<github-username>-<short-title>`.
- Agent task branches: `<assigned-agent-slug>-<short-title>`.
- Use lowercase letters, numbers and hyphens only.
- Keep the title short and describe one coherent change.
- The existing `bootstrap/azure-bicep-foundation` branch is grandfathered only for PR #2.

## Pull-request flow

1. Task branch → matching project dev branch.
2. Project dev branch → `main` only for a deliberate, human-reviewed integration or release.
3. Repository-wide foundation task branch → `main`.

A task PR must not target `main` when its project dev branch exists. Do not automatically merge PRs. Do not enable GitHub auto-merge. A human must review the changes, confirm checks and make the final merge decision.

## Main branch ruleset

The importable ruleset definition is stored at `.github/rulesets/main.json`. It targets only `refs/heads/main` and is configured to:
- Require a pull request.
- Require one approval.
- Dismiss stale approvals when new commits are pushed.
- Require approval of the most recent push by someone other than the pusher.
- Require all review conversations to be resolved.
- Block branch deletion and force pushes.
- Define no bypass actors.

Required status checks are intentionally not listed yet. Add stable check names after the workflows have run successfully and the names are confirmed from GitHub.

The JSON file is a configuration artifact; it does not activate itself. Import/create it in GitHub **Settings → Rules → Rulesets** and verify that enforcement is active for `main`. Also disable **Allow auto-merge** in repository settings: a ruleset requiring a PR does not, by itself, turn off GitHub's auto-merge feature.

## Agent permissions

- Agents may create project dev branches and short-lived task branches.
- Agents may push commits only to their own task branches and may update a project dev branch only through an approved PR.
- Agents may open PRs but may not approve their own PRs, merge PRs, enable auto-merge, or bypass protections.
- Agents may not change repository settings, rulesets or secrets unless explicitly authorized.
- Deployment and infrastructure mutation require separate human approval.

## Required checks

Planned checks include branch naming validation, Bicep build/lint, application tests, security/dependency checks and Azure What-If after OIDC is configured.

Do not add a check as required until it is stable, has completed successfully and its exact GitHub check name is known.

## Enforcement status

The policy and JSON configuration are stored in the repository. GitHub repository settings must still be changed manually. The last observed ruleset API response was an empty list; therefore, no server-side ruleset was active at that time. Verify current GitHub settings before relying on enforcement.
