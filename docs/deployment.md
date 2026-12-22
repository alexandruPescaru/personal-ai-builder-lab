# Deployment approach

## Infrastructure

Bicep is the source format for Azure infrastructure. Deployment must follow this sequence:

1. Build and lint the Bicep template.
2. Run Azure What-If against the intended resource group.
3. Review the complete proposed change set.
4. Obtain human approval for infrastructure changes.
5. Deploy in Incremental mode.
6. Verify the deployment and the resulting resource properties.

Do not use a deployment command until the What-If output has been reviewed. Destructive changes, replacements, RBAC changes and network changes require explicit review.

## Current Bicep baseline

The first template manages only the diagnostic setting on `cae-aibuilder-dev-swe-vnet`, targeting `law-aibuilder-dev-swe`. It references existing resources and does not create or delete infrastructure.

Local validation:

    az bicep build --file .\infrastructure\bicep\main.bicep
    az bicep lint --file .\infrastructure\bicep\main.bicep
    az bicep build-params --file .\infrastructure\bicep\parameters\dev.bicepparam

Run What-If before every deployment:

    az deployment group what-if --resource-group rg-aibuilder-dev-swe --template-file .\infrastructure\bicep\main.bicep --parameters .\infrastructure\bicep\parameters\dev.bicepparam

Only deploy after reviewing What-If output:

    az deployment group create --resource-group rg-aibuilder-dev-swe --mode Incremental --template-file .\infrastructure\bicep\main.bicep --parameters .\infrastructure\bicep\parameters\dev.bicepparam

## GitHub Actions

The repository contains three infrastructure workflows:

- `infrastructure-validation.yml`: Bicep build, lint and parameter-file compilation on infrastructure pull requests and pushes to main.
- `infrastructure-what-if.yml`: Azure What-If on infrastructure pull requests using a read-only federated identity.
- `infrastructure-deploy.yml`: manual deployment from main. It runs What-If first and waits for approval in the `infrastructure-deploy` GitHub environment before applying changes.

See [GitHub Actions and Azure OIDC](github-actions-azure-oidc.md) for identity, federation, permissions and environment setup.

The workflows are not operational until the two Azure identities, their role assignments, federated credentials, GitHub environment variables and deployment approval rules are configured.

## Deployment safety

- Do not store long-lived Azure client secrets in GitHub.
- Use separate plan and deployment identities.
- Keep the plan identity read-only.
- Scope the deployment identity to the development resource group.
- Require a human reviewer before the deployment job starts.
- Do not deploy from a feature branch.
- Do not bypass What-If review or environment protection.
