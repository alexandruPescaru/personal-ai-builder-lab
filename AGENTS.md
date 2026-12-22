# Agent operating rules

These rules apply to every AI agent, coding assistant and automated workflow working in this repository.

## Identity and branch naming

- Every agent must use its assigned stable, lowercase slug as its branch owner name.
- Create branches using `<agent-name>-<short-title>`.
- Use lowercase kebab-case only.
- Examples: `researcher-competitor-analysis`, `developer-add-queue-worker`, `reviewer-fix-bicep-lint`.
- Human contributors use their GitHub username as the name prefix, for example `alexandru-update-readme`.
- Do not use generic names such as `work`, `changes`, `temp` or `agent-branch`.
- Keep the title short and describe one coherent change.
- The existing `bootstrap/azure-bicep-foundation` branch is grandfathered for PR #2 only. New branches must follow this convention.

## Required workflow

1. Read the relevant README, agent instructions and applicable docs before changing files.
2. Check the current branch and working tree.
3. Create a correctly named branch from the latest `main`.
4. Make a focused change. Do not mix unrelated changes.
5. Run relevant tests, linters and validation. Never claim a check passed unless its output confirms it.
6. Review the diff for secrets, generated files and unrelated changes.
7. Commit with a clear imperative message.
8. Open a pull request against `main` and include summary, validation evidence, risks and deployment impact.
9. Wait for required checks and human review.
10. Do not merge your own pull request unless a human explicitly authorizes that action.

## Protected operations

Agents must not:
- Push directly to `main`.
- Bypass branch protection, required checks or review requirements.
- Approve their own pull requests.
- Merge or deploy without explicit human approval.
- Change GitHub rulesets, branch protection, repository permissions or secrets without explicit human authorization.
- Apply destructive Azure changes, RBAC changes or network boundary changes without an approved plan.
- Commit secrets, credentials, local audit exports or personal data.
- Modify agent policies or their own operating instructions without a pull request and human review.

## Pull request quality

Every pull request must state:
- What changed and why.
- Files or components affected.
- Tests and validation performed, including exact commands.
- What was not tested.
- Security, cost and operational impact.
- Whether infrastructure changes are included.
- Any required human action.

If validation cannot run, state the blocker. Do not fabricate results.
