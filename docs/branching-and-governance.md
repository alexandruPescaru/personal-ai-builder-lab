# Branching and repository governance

## Branch naming

Use this format for every new branch:

    <name>-<short-title>

- `name` is the contributor's GitHub username or the agent's assigned lowercase slug.
- `short-title` describes the change in lowercase kebab-case.
- Use only lowercase letters, numbers and hyphens.
- Use one focused branch per change.

Examples:
- `alexandru-update-readme`
- `researcher-market-sizing`
- `developer-implement-task-dispatch`
- `qa-add-worker-tests`

The existing `bootstrap/azure-bicep-foundation` branch is grandfathered only for PR #2, which initiated the repository structure. All subsequent branches must use the new convention.

## Branch protection for main

The intended GitHub ruleset for `main` is:

1. Require a pull request before merging.
2. Require at least one approval from a human other than the author.
3. Dismiss stale approvals when new commits are pushed.
4. Require conversation resolution.
5. Require status checks to pass before merging once CI checks exist.
6. Require branches to be up to date before merging once CI is reliable.
7. Block force pushes.
8. Block branch deletion.
9. Do not allow bypass for agents or automation identities.
10. Keep administrator bypass disabled where the repository plan and GitHub ruleset configuration permit it.

For a solo-maintained repository, do not enable a required one-person approval rule if it makes all merges impossible. Use a human-controlled approval process and configure the required review policy to match the available reviewers. Never treat an agent's approval as the human approval.

## Agent permissions

- Agents may create feature branches and pull requests.
- Agents may push commits only to their own working branches.
- Agents may not push to `main`, change repository settings, alter protection rules or manage secrets unless explicitly authorized.
- Agents may not approve or merge their own pull requests.
- Deployment and infrastructure mutation require separate human approval.

## Required checks

Planned required checks:
- Branch naming validation.
- Bicep build and lint for infrastructure changes.
- Unit and integration tests for application changes.
- Security and dependency checks where applicable.
- Azure What-If for infrastructure pull requests after OIDC is configured.

Do not mark a check as required until the workflow is stable and has completed successfully on the default branch.

## Enforcement status

The policy and a pull-request branch-name validation workflow are stored in the repository. GitHub branch protection is a repository-level setting and must also be enabled in GitHub Settings → Rules → Rulesets (or Branches → Branch protection rules). Documentation alone does not activate server-side protection.

The last observed GitHub state for `main` was unprotected. Verify the current setting before relying on protection.
