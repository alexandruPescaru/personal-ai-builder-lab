targetScope = 'resourceGroup'

@description('Name of the existing VNet-integrated Azure Container Apps managed environment.')
param containerAppsEnvironmentName string = 'cae-aibuilder-dev-swe-vnet'

@description('Name of the existing Log Analytics workspace used for Container Apps diagnostics.')
param logAnalyticsWorkspaceName string = 'law-aibuilder-dev-swe'

@description('Name of the diagnostic setting attached to the Container Apps managed environment.')
param diagnosticSettingName string = 'diag-aibuilder-containerapps-vnet'

resource containerAppsEnvironment 'Microsoft.App/managedEnvironments@2024-03-01' existing = {
  name: containerAppsEnvironmentName
}

resource logAnalyticsWorkspace 'Microsoft.OperationalInsights/workspaces@2022-10-01' existing = {
  name: logAnalyticsWorkspaceName
}

resource containerAppsDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = {
  name: diagnosticSettingName
  scope: containerAppsEnvironment
  properties: {
    workspaceId: logAnalyticsWorkspace.id
    logs: [
      {
        category: 'ContainerAppConsoleLogs'
        enabled: true
      }
      {
        category: 'ContainerAppSystemLogs'
        enabled: true
      }
      {
        category: 'ContainerAppHTTPLogs'
        enabled: true
      }
    ]
    metrics: [
      {
        category: 'AllMetrics'
        enabled: false
      }
    ]
  }
}

output containerAppsEnvironmentId string = containerAppsEnvironment.id
output logAnalyticsWorkspaceId string = logAnalyticsWorkspace.id
output diagnosticSettingResourceId string = containerAppsDiagnostics.id
