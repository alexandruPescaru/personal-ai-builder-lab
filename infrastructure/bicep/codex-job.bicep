// Deploy only after storage access, private connectivity and vault review.
// The dedicated identity has no GitHub or deployment permissions.
param location string = 'swedencentral'
param environmentName string = 'cae-aibuilder-dev-swe-vnet'
param storageName string = 'staibuilderswe234460'
param registryName string = 'acraibuilderswe234460'
param pullIdentityName string = 'id-aibuilder-pull-swe'
param workerIdentityName string
param keyVaultSecretUri string
@minLength(71)
@maxLength(71)
param imageDigest string

resource env 'Microsoft.App/managedEnvironments@2024-03-01' existing = { name: environmentName }
resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' existing = { name: workerIdentityName }
resource pull 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' existing = { name: pullIdentityName }
resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' existing = { name: storageName }
resource queue 'Microsoft.Storage/storageAccounts/queueServices/queues@2023-05-01' = {
  name: '${storage.name}/default/codex-requests'
  properties: {}
}
resource containers 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = [for name in ['codex-input','codex-output']: {
  name: '${storage.name}/default/${name}'
  properties: { publicAccess: 'None' }
}]
resource job 'Microsoft.App/jobs@2025-01-01' = {
  name: 'job-codex-portfolio'
  location: location
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${identity.id}': {}
      '${pull.id}': {}
    }
  }
  properties: {
    environmentId: env.id
    configuration: {
      triggerType: 'Event'
      replicaTimeout: 300
      replicaRetryLimit: 0
      secrets: [
        {
          name: 'codex-api-key'
          keyVaultUrl: keyVaultSecretUri
          identity: identity.id
        }
      ]
      registries: [
        {
          server: '${registryName}.azurecr.io'
          identity: pull.id
        }
      ]
      eventTriggerConfig: {
        parallelism: 1
        replicaCompletionCount: 1
        scale: {
          minExecutions: 0
          maxExecutions: 1
          pollingInterval: 60
          rules: [
            {
              name: 'codex-requests'
              type: 'azure-queue'
              identity: identity.id
              metadata: {
                accountName: storage.name
                queueName: last(split(queue.name,'/'))
                queueLength: '1'
              }
            }
          ]
        }
      }
    }
    template: {
      containers: [
        {
          name: 'codex'
          image: '${registryName}.azurecr.io/lab-codex@${imageDigest}'
          resources: {
            cpu: json('0.5')
            memory: '1Gi'
          }
          env: [
            { name: 'STORAGE_ACCOUNT', value: storage.name }
            { name: 'WORKER_CLIENT_ID', value: identity.properties.clientId }
            { name: 'CODEX_API_KEY', secretRef: 'codex-api-key' }
          ]
        }
      ]
    }
  }
  dependsOn: [containers]
}
