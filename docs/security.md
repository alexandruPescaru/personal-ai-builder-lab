# Security model

## Core controls

- Least privilege for GitHub and Azure identities.
- GitHub App permissions scoped to the required repository.
- Short-lived credentials where supported.
- GitHub Actions OIDC for Azure deployment authentication.
- Azure managed identities for service-to-service access.
- Secrets stored in Key Vault and never committed to Git.
- Isolated, bounded worker execution.
- Human approval for merge, deployment, destructive Azure operations, RBAC changes and network boundary changes.
- Agent-generated changes are proposed through pull requests; agents do not silently modify their own runtime policies.

## Credential handling

A PostgreSQL administrator credential was previously exposed in a conversation. Treat it as compromised and rotate the actual PostgreSQL administrator password. Updating or creating a Key Vault secret alone does not rotate the database credential. Verify the database-side change and update the secret through a secure process.

Do not place connection strings, passwords, tokens, private keys or exported audit files in this repository.

## Network posture

The recorded inventory shows public network access enabled for some development services. Do not disable public access or add private endpoints as a blanket action. First confirm runtime and administrator connectivity, DNS, regional routing, service dependencies and cost.

## GitHub controls

- Use feature branches and pull requests.
- Run automated validation before merge.
- Keep deployment credentials out of repository secrets where OIDC is available.
- Separate validation permissions from deployment permissions.
- Protect production deployment with an explicit approval environment.

## Worker controls

Each worker should:
- Receive only the credentials required for its task.
- Have a timeout and resource limits.
- Use a task-specific working directory.
- Avoid privileged container mode.
- Produce logs and artifacts without secrets.
- Be destroyed or recycled after task completion.
