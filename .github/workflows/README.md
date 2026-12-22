# GitHub Actions workflows

Planned workflows:
- Bicep build and lint on infrastructure pull requests.
- Azure What-If using GitHub OIDC after federation is configured.
- Approval-protected infrastructure deployment.
- Application build, test and deployment workflows.

Do not add Azure credentials as long-lived repository secrets. Deployment workflows must use least-privilege OIDC federation and an approval-protected environment.
