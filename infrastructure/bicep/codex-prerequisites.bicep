// Operator-only bootstrap. Never deploy from the worker or CI identity.
// Keep the original ARM deployment operations and Reader grants separate.
param workerIdentityName string

resource deploy 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' existing = { name: 'id-aibuilder-github-deploy-swe' }
resource worker 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' existing = { name: workerIdentityName }
resource pull 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' existing = { name: 'id-aibuilder-pull-swe' }
resource environment 'Microsoft.App/managedEnvironments@2024-03-01' existing = { name: 'cae-aibuilder-dev-swe-vnet' }
resource queueService 'Microsoft.Storage/storageAccounts/queueServices@2023-05-01' existing = { name: 'staibuilderswe234460/default' }
resource blobService 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' existing = { name: 'staibuilderswe234460/default' }

var grants = [
  { name: 'job', action: 'Microsoft.App/jobs/write' }
  { name: 'queue', action: 'Microsoft.Storage/storageAccounts/queueServices/queues/write' }
  { name: 'container', action: 'Microsoft.Storage/storageAccounts/blobServices/containers/write' }
  { name: 'join', action: 'Microsoft.App/managedEnvironments/join/action' }
  { name: 'attach', action: 'Microsoft.ManagedIdentity/userAssignedIdentities/assign/action' }
]
resource roles 'Microsoft.Authorization/roleDefinitions@2022-04-01' = [for grant in grants: {
  name: guid(resourceGroup().id, 'codex-rollout', grant.action)
  properties: {
    roleName: 'Lab Codex rollout ${grant.name} ${uniqueString(resourceGroup().id)}'
    type: 'CustomRole'
    assignableScopes: [resourceGroup().id]
    permissions: [
      {
        actions: [grant.action]
        dataActions: []
        notActions: []
        notDataActions: []
      }
    ]
  }
}]

resource jobGrant 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(resourceGroup().id, deploy.id, roles[0].id)
  properties: {
    principalId: deploy.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: roles[0].id
  }
}

resource queueGrant 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: queueService
  name: guid(queueService.id, deploy.id, roles[1].id)
  properties: {
    principalId: deploy.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: roles[1].id
  }
}

resource containerGrant 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: blobService
  name: guid(blobService.id, deploy.id, roles[2].id)
  properties: {
    principalId: deploy.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: roles[2].id
  }
}

resource joinGrant 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: environment
  name: guid(environment.id, deploy.id, roles[3].id)
  properties: {
    principalId: deploy.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: roles[3].id
  }
}

resource attachGrant 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: worker
  name: guid(worker.id, deploy.id, roles[4].id)
  properties: {
    principalId: deploy.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: roles[4].id
  }
}

resource pullAttachGrant 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: pull
  name: guid(pull.id, deploy.id, roles[4].id)
  properties: {
    principalId: deploy.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: roles[4].id
  }
}
