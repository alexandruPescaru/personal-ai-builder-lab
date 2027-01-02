# GitHub Actions and repository governance

## Workflows

- **Branch naming validation** runs for every pull request. The job context is
  `Branch naming convention`.
- **Infrastructure validation** builds, lints and compiles Bicep inputs when
  infrastructure files change.
- **Infrastructure What-If** runs when the repository owner dispatches it on
  `main` with the reviewed commit SHA. Pull requests use credential-free
  infrastructure validation.
- **Infrastructure What-If** and **deployment** use separate Azure OIDC
  identities and GitHub environments. Deployment requires human approval.

## Branch rulesets

Import both JSON definitions from `.github/rulesets/` through
**Repository Settings → Rules → Rulesets → New ruleset → Import a ruleset**:

- `main.json` protects `main`.
- `project-orchestrator-dev.json` protects `project-orchestrator-dev`.

Both rulesets require a pull request, one approving review, approval of the
latest push, resolved review threads, the `Branch naming convention` status
check, and prohibit branch deletion and force pushes. No bypass actors are
configured. Enforcement is set to `active` in the imported definitions.

After importing, verify in repository settings that both rulesets are active,
target the intended branch, and show no bypass actors. Then verify the branch
pages report protection enabled and that a test pull request receives the
required status check. Do not treat the JSON files in Git as enforcement.

The GitHub integration used for this repository can read rulesets but does not
have permission to create or update them. Importing and verifying the rulesets
therefore remains a repository-owner action.

## Azure workflows

Do not add Azure credentials as long-lived repository secrets. Plan and
deployment workflows must use separate least-privilege OIDC identities and an
approval-protected GitHub environment. Do not run deployment or bootstrap
apply operations as part of routine pull-request validation.
