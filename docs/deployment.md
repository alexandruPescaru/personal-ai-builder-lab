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

The first template manages only the diagnostic setting on cae-aibuilder-dev-swe-vnet, targeting law-aibuilder-dev-swe. It references existing resources and does not create or delete infrastructure.

Local validation:

    az bicep build --file .\infrastructure\bicep\main.bicep

    az deployment group what-if --resource-group rg-aibuilder-dev-swe --template-file .\infrastructure\bicep\main.bicep --parameters .\infrastructure\bicep\parameters\dev.bicepparam

Only deploy after reviewing What-If output:

    az deployment group create --resource-group rg-aibuilder-dev-swe --template-file .\infrastructure\bicep\main.bicep --parameters .\infrastructure\bicep\parameters\dev.bicepparam

## CI/CD direction

- Pull requests: Bicep build and lint, plus What-If once GitHub OIDC is configured.
- Main branch: protected merge after required checks and human review.
- Deployment: GitHub Actions using OIDC and an approval-protected environment.
- No long-lived Azure client secret in GitHub.

The CI workflow and OIDC federation are not part of the initial scaffold. Add them after repository validation and Azure identity configuration are planned.
