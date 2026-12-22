# Current Azure infrastructure inventory

Last reconciled: 2026-12-21

This document records the known development environment. It is not a replacement for a fresh Azure audit. Resource state can change; verify before applying infrastructure changes.

## Subscription and resource group

- Subscription: Visual Studio Enterprise Subscription (MS FTE)
- Resource group: rg-aibuilder-dev-swe
- Primary region: Sweden Central
- Database region: Switzerland North

## Provisioned resources

| Resource | Name | Region / notes |
|---|---|---|
| Container Apps environment | cae-aibuilder-dev-swe | Sweden Central; original environment, not VNet-integrated |
| Container Apps environment | cae-aibuilder-dev-swe-vnet | Sweden Central; VNet-integrated |
| Log Analytics workspace | law-aibuilder-dev-swe | Sweden Central |
| Container Registry | acraibuilderswe234460 | Basic; admin user disabled |
| Key Vault | kv-aibuilder-swe-234460 | Sweden Central; RBAC enabled; purge protection enabled; soft delete enabled |
| Storage account | staibuilderswe234460 | Standard_LRS; queues and blob container |
| PostgreSQL Flexible Server | pg-aibuilder-db-che-64248 | Switzerland North; PostgreSQL 16; Standard_B1ms; public access disabled |
| Pull managed identity | id-aibuilder-pull-swe | AcrPull on the registry |
| Runtime managed identity | id-aibuilder-runtime-swe | Storage queue/blob and Key Vault access |

Storage queues:
- agent-tasks
- agent-results

Blob container:
- artifacts

## Network

- Sweden Central VNet: vnet-aibuilder-dev-swe — 10.42.0.0/22
- Switzerland North VNet: vnet-aibuilder-db-che — 10.43.0.0/22
- VNet peerings are Connected and FullyInSync.
- PostgreSQL private DNS zone: aibuilder-dev-swe.postgres.database.azure.com
- Private DNS links exist for both VNets.
- No private endpoints were found in the last recorded audit.

## Diagnostics

Both Container Apps environments have diagnostic settings targeting law-aibuilder-dev-swe.

For the VNet-integrated environment, diag-aibuilder-containerapps-vnet enables:
- ContainerAppConsoleLogs
- ContainerAppSystemLogs
- ContainerAppHTTPLogs

The first Bicep deployment in this repository manages this diagnostic setting only. The existing environments, workspace, registry, database, Key Vault, Storage, identities, VNets and DNS resources are referenced as inventory, not brought under Bicep management by this template.

## Security observations and open verification

1. The last audit showed public network access enabled for ACR and Key Vault. Storage network rules had a default action of Allow. Review access paths before tightening network controls; do not apply blanket restrictions that could break runtime or administrator access.
2. No private endpoints were found in the recorded audit.
3. PostgreSQL administrator credentials were previously exposed in a chat. Treat the credential as compromised. Verify that the PostgreSQL administrator password itself has been rotated. The presence of a Key Vault secret named postgres-admin-password does not prove that the database password was changed.
4. Confirm the runtime identity has only the required data-plane permissions.
5. Review actual Azure costs before adding always-on resources or private endpoints.

## Bicep baseline scope

The initial Bicep deployment:
- References the existing VNet-integrated Container Apps environment.
- References the existing Log Analytics workspace.
- Manages the diagnostic setting on that environment.
- Does not create or delete infrastructure.
- Does not modify the other 14 resources shown as Ignore by the reviewed What-If output.

Run What-If before every deployment and review all proposed changes.
