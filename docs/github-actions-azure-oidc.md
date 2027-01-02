# GitHub Actions and Azure OIDC

## Scope

This pipeline is designed for the current development Bicep baseline in:

- Subscription: Visual Studio Enterprise Subscription (MS FTE)
- Subscription ID: `f3f94f00-508f-4f61-ad9b-58755fcbd9cc`
- Tenant ID: `e5f9cf18-d5cc-472b-8246-30c756911ed7`
- Resource group: `rg-aibuilder-dev-swe`
- Region for new identity resources: Sweden Central

The workflows do not create or modify Azure resources until the deployment workflow is manually started and the GitHub deployment environment is approved.

## Workflows

| Workflow | Trigger | Azure permission |
|---|---|---|
| Infrastructure validation | Infrastructure pull request and push to main/project dev branches | None |
| Infrastructure What-If | Owner dispatch from main with the reviewed commit SHA | Plan identity: Reader + What-If action only |
| Deploy development infrastructure | Manual dispatch from main | Plan identity, then deployment identity after environment approval |

Pull request validation compiles and lints infrastructure without Azure credentials. The separate What-If workflow takes its definition and Bicep inputs from the same reviewed commit on the protected default branch. The repository owner must start a fresh dispatch with the full SHA. Keep the public repository's default Actions policy for `pull_request_target` in place.

Existing pull requests into `main` can still show a startup failure from the old workflow until this change is on the default branch. Preserve that result as evidence of the policy block. If Azure evidence is needed before promotion, an authorized operator can check out the exact reviewed candidate locally and run the same read-only preview under an approved plan identity:

```text
az deployment group what-if --subscription <approved-subscription> --resource-group rg-aibuilder-dev-swe --validation-level ProviderNoRbac --template-file infrastructure/bicep/main.bicep --parameters infrastructure/bicep/parameters/dev.bicepparam
```

Record the candidate SHA and result in the release evidence. This preview covers the baseline diagnostics template. The Cloud worker workflow has its own image-bound What-If for the worker rollout.

## Azure identity design

Create two user-assigned managed identities in `rg-aibuilder-dev-swe`:

| Identity | Purpose | Permissions |
|---|---|---|
| `id-aibuilder-github-plan-swe` | Standalone and pre-deployment What-If | Built-in Reader at resource-group scope plus custom `Microsoft.Resources/deployments/whatIf/action` at resource-group scope. No target-resource write permissions. |
| `id-aibuilder-github-deploy-swe` | Apply an approved deployment | Built-in Reader and explicit ARM deployment operations at resource-group scope; diagnostic-settings read/write only on the target ACA environment. |

Do not reuse `id-aibuilder-runtime-swe` or `id-aibuilder-pull-swe`. CI/CD identities must remain separate from application runtime identities.

The deployment identity must not receive subscription-wide Contributor or Owner. Scope its role assignments to `rg-aibuilder-dev-swe`, except diagnostic-setting write access, which is scoped to the single target ACA environment. The current template only manages that diagnostic setting. Expand the custom role only when a reviewed Bicep change requires additional resource actions.

The What-If workflow must use Azure CLI `--validation-level ProviderNoRbac`. This validation level allows the plan identity to use Reader plus the What-If action without target-resource write access. The workflow checks that Azure CLI is version 2.76.0 or newer before running What-If.

## Federated credentials

Configure the following federated identity credentials on the corresponding user-assigned managed identity:

| Identity | Credential name | Issuer | Subject | Audience |
|---|---|---|---|---|
| Plan | `github-infrastructure-plan` | `https://token.actions.githubusercontent.com` | `repo:alexandruPescaru/personal-ai-builder-lab:environment:infrastructure-plan` | `api://AzureADTokenExchange` |
| Deploy | `github-infrastructure-deploy` | `https://token.actions.githubusercontent.com` | `repo:alexandruPescaru/personal-ai-builder-lab:environment:infrastructure-deploy` | `api://AzureADTokenExchange` |

The GitHub environment names and the federated credential subjects must match exactly. Do not use a client secret.

## Azure bootstrap script

Run `infrastructure/scripts/bootstrap-github-oidc.ps1` from an authenticated PowerShell session with Azure CLI installed. The default mode is preview only. Review the displayed subscription, resource scopes and permissions. Run with `-Apply` only after review.

The script creates or verifies:
- Two user-assigned managed identities.
- Three custom roles: What-If action, deployment operations and ACA diagnostics editor.
- Five scoped role assignments.
- Two federated credentials.

The plan identity receives Reader plus the What-If action only. The deploy identity receives Reader, explicit deployment operations and diagnostic-setting write access scoped to the ACA environment. Existing custom role definitions are checked for exact actions, assignable scopes and absence of data permissions before reuse. The script does not configure GitHub environments or branch protection.

## GitHub environment configuration

Create two GitHub repository environments under **Settings → Environments**.

### `infrastructure-plan`

Add these environment variables:

- `AZURE_CLIENT_ID`: client ID of `id-aibuilder-github-plan-swe`
- `AZURE_TENANT_ID`: `e5f9cf18-d5cc-472b-8246-30c756911ed7`
- `AZURE_SUBSCRIPTION_ID`: `f3f94f00-508f-4f61-ad9b-58755fcbd9cc`
- `AZURE_RESOURCE_GROUP`: `rg-aibuilder-dev-swe`

Limit allowed deployment branches to `main` and exclude tags. The environment-based OIDC subject does not include the branch, so this restriction applies the branch boundary across workflows in the repository. The plan identity is read-only on resources and uses `ProviderNoRbac` for preview.

### `infrastructure-deploy`

Add the same variables, but set `AZURE_CLIENT_ID` to the client ID of `id-aibuilder-github-deploy-swe`.

Configure **Required reviewers** and prevent self-review. Limit allowed deployment branches to `main`. Do not allow administrator bypass unless there is a documented emergency process.

The deployment job cannot start until the environment protection rule is satisfied. The plan job runs first and produces What-If output. Approval is requested only before the deployment job.

## Permissions and validation

- Workflow-level permissions are read-only.
- `id-token: write` is granted only to jobs that authenticate to Azure.
- The validation workflow has no Azure token permission.

After configuring Azure identities and GitHub environments:

1. Open a pull request that changes a file under `infrastructure/bicep/`.
2. Confirm **Bicep validation** passes.
3. After human promotion, dispatch **Infrastructure What-If** from `main` with the reviewed SHA and inspect the change set.
4. When a deployment is intended, dispatch **Deploy development infrastructure** separately from `main`.
5. Confirm the plan job completes.
6. Confirm the deploy job waits for environment approval.
7. Approve only after reviewing the What-If output.
8. Verify the resulting Azure deployment and resource properties.

Treat the manual Azure What-If run as release evidence. It does not report a pull request status, and this change requires no ruleset update.

## Current limitations

- Verify live branch and environment protections in GitHub before configuring Azure federation.
- Azure identities, custom role definitions, role assignments and federated credentials are not created by these workflows.
- GitHub environment variables and approval rules must be configured manually.
- The deployment workflow targets the current development resource group only.
- The first deployment should be reviewed against the current inventory. Do not assume the workflow has been validated until the identity and environment setup is complete.
