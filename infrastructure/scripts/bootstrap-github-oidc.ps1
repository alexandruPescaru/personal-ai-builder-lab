param([switch]$Apply)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# Default: preview only. Apply: create identities, scoped roles, assignments and OIDC trust.
$SubscriptionId = 'f3f94f00-508f-4f61-ad9b-58755fcbd9cc'
$TenantId = 'e5f9cf18-d5cc-472b-8246-30c756911ed7'
$ResourceGroup = 'rg-aibuilder-dev-swe'
$Location = 'swedencentral'
$Repo = 'alexandruPescaru/personal-ai-builder-lab'
$Issuer = 'https://token.actions.githubusercontent.com'
$Audience = 'api://AzureADTokenExchange'

$PlanName = 'id-aibuilder-github-plan-swe'
$DeployName = 'id-aibuilder-github-deploy-swe'
$PlanSubject = "repo:${Repo}:environment:infrastructure-plan"
$DeploySubject = "repo:${Repo}:environment:infrastructure-deploy"

# Stable IDs for custom role definitions. Reader is the Azure built-in role.
$WhatIfRoleId = 'c3b38b15-7cc9-4c8f-9f4b-2e5a5e8d1101'
$DeploymentRoleId = 'c3b38b15-7cc9-4c8f-9f4b-2e5a5e8d1102'
$ReaderRoleId = 'acdd72a7-3385-48ef-bd42-f606fba81ae7'
$DiagnosticsRoleId = 'c3b38b15-7cc9-4c8f-9f4b-2e5a5e8d1103'

function Invoke-AzCli([string[]]$CliArgs) {
    $azCommand = Get-Command az -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $out = & $azCommand.Source @CliArgs 2>&1
    if ($LASTEXITCODE -ne 0) { throw "az $($CliArgs -join ' ') failed: $($out -join "`n")" }
    return ($out -join "`n")
}
function Tsv([string[]]$CliArgs) { return (Invoke-AzCli ($CliArgs + @('--output','tsv'))).Trim() }

$account = Invoke-AzCli @('account','show','--output','json') | ConvertFrom-Json
if ($account.id -ne $SubscriptionId -or $account.tenantId -ne $TenantId) {
    throw "Select the expected tenant and subscription first: az account set --subscription $SubscriptionId"
}
$rg = Invoke-AzCli @('group','show','--name',$ResourceGroup,'--output','json') | ConvertFrom-Json
$acaId = Tsv @('resource','show','--resource-group',$ResourceGroup,'--name','cae-aibuilder-dev-swe-vnet','--resource-type','Microsoft.App/managedEnvironments','--query','id')
$lawId = Tsv @('resource','show','--resource-group',$ResourceGroup,'--name','law-aibuilder-dev-swe','--resource-type','Microsoft.OperationalInsights/workspaces','--query','id')
if (-not $acaId -or -not $lawId) { throw 'Expected ACA environment or Log Analytics workspace not found.' }

Write-Host "Subscription: $SubscriptionId"
Write-Host "Resource group: $($rg.id)"
Write-Host "ACA diagnostic-settings scope: $acaId"
Write-Host "Log Analytics workspace: $lawId"
Write-Host "Plan OIDC subject: $PlanSubject"
Write-Host "Deploy OIDC subject: $DeploySubject"
Write-Host 'Planned permissions:'
Write-Host ' - Plan identity: Reader on this resource group + Microsoft.Resources/deployments/whatIf/action only'
Write-Host ' - Deploy identity: Reader on this resource group + explicit ARM deployment operations'
Write-Host ' - Deploy identity only: diagnosticSettings/read and write on the target ACA environment'
Write-Warning 'The What-If workflow must use --validation-level ProviderNoRbac. This lets the plan identity preview with Reader plus the What-If action, without target-resource write access.'
if (-not $Apply) {
    Write-Host 'PREVIEW ONLY. No Azure changes made. Re-run with -Apply to create the configuration.'
    exit 0
}

function Ensure-Role([string]$Name,[string]$Id,[string[]]$Actions,[string]$Scope) {
    $found = Tsv @('role','definition','list','--name',$Name,'--query','[0].id')
    if ($found) {
        $current = Invoke-AzCli @('role','definition','list','--name',$Name,'--output','json') | ConvertFrom-Json
        $actualActions = @($current[0].permissions | ForEach-Object { $_.actions } | Where-Object { $_ } | ForEach-Object { $_ } | Sort-Object -Unique)
        $expectedActions = @($Actions | Sort-Object -Unique)
        $actualAssignableScopes = @($current[0].assignableScopes | Sort-Object -Unique)
        $expectedAssignableScopes = @($Scope)
        $actualNotActions = @($current[0].permissions | ForEach-Object { $_.notActions } | Where-Object { $_ } | ForEach-Object { $_ } | Sort-Object -Unique)
        $actualDataActions = @($current[0].permissions | ForEach-Object { $_.dataActions } | Where-Object { $_ } | ForEach-Object { $_ } | Sort-Object -Unique)
        $actualNotDataActions = @($current[0].permissions | ForEach-Object { $_.notDataActions } | Where-Object { $_ } | ForEach-Object { $_ } | Sort-Object -Unique)
        if (($actualActions -join '|') -ne ($expectedActions -join '|')) { throw "Role '$Name' has different Actions. Review manually; no update attempted." }
        if (($actualAssignableScopes -join '|') -ne ($expectedAssignableScopes -join '|')) { throw "Role '$Name' has different AssignableScopes. Review manually; no update attempted." }
        if ($actualNotActions.Count -gt 0 -or $actualDataActions.Count -gt 0 -or $actualNotDataActions.Count -gt 0) {
            throw "Role '$Name' contains NotActions or data permissions. Review manually; no update attempted."
        }
        if ($current[0].roleType -ne 'CustomRole') { throw "Role '$Name' is not a custom role. Review manually; no update attempted." }
        return ($current[0].id -split '/')[-1]
    }
    $def = @{Name=$Name;Id=$Id;IsCustom=$true;Description='AI Builder Lab GitHub Actions least-privilege role';AssignableScopes=@($Scope);Actions=$Actions;NotActions=@();DataActions=@();NotDataActions=@()}
    $tmp = Join-Path $env:TEMP ("aibl-role-" + [guid]::NewGuid() + ".json")
    try {
        $def | ConvertTo-Json -Depth 8 | Set-Content -Path $tmp -Encoding utf8
        Invoke-AzCli @('role','definition','create','--role-definition',$tmp) | Out-Null
    } finally { if (Test-Path $tmp) { Remove-Item $tmp -Force } }
    return $Id
}
function Ensure-Assignment([string]$Principal,[string]$RoleId,[string]$Scope) {
    $existing = Tsv @('role','assignment','list','--assignee-object-id',$Principal,'--scope',$Scope,'--all','--query',"[?contains(roleDefinitionId, '$RoleId')] | [0].id")
    if (-not $existing) {
        Invoke-AzCli @('role','assignment','create','--assignee-object-id',$Principal,'--assignee-principal-type','ServicePrincipal','--role',$RoleId,'--scope',$Scope) | Out-Null
    }
}
function Ensure-Fic([string]$Identity,[string]$Name,[string]$Subject) {
    $found = Tsv @('identity','federated-credential','list','--identity-name',$Identity,'--resource-group',$ResourceGroup,'--query',"[?name=='$Name'] | [0].name")
    if ($found) {
        $fic = Invoke-AzCli @('identity','federated-credential','show','--identity-name',$Identity,'--resource-group',$ResourceGroup,'--name',$Name,'--output','json') | ConvertFrom-Json
        if ($fic.issuer -ne $Issuer -or $fic.subject -ne $Subject -or $fic.audiences -notcontains $Audience) { throw "Federated credential '$Name' exists but does not match expected trust. No update attempted." }
    } else {
        Invoke-AzCli @('identity','federated-credential','create','--identity-name',$Identity,'--resource-group',$ResourceGroup,'--name',$Name,'--issuer',$Issuer,'--subject',$Subject,'--audiences',$Audience) | Out-Null
    }
}

foreach ($name in @($PlanName,$DeployName)) {
    if (-not (Tsv @('identity','list','--resource-group',$ResourceGroup,'--query',"[?name=='$name'] | [0].id"))) {
        Invoke-AzCli @('identity','create','--name',$name,'--resource-group',$ResourceGroup,'--location',$Location) | Out-Null
    }
}
$rgScope = $rg.id
$whatIfRole = Ensure-Role 'AI Builder Lab What-If' $WhatIfRoleId @('Microsoft.Resources/deployments/whatIf/action') $rgScope
$deploymentRole = Ensure-Role 'AI Builder Lab Deployment Operations' $DeploymentRoleId @(
    'Microsoft.Resources/deployments/read',
    'Microsoft.Resources/deployments/write',
    'Microsoft.Resources/deployments/validate/action',
    'Microsoft.Resources/deployments/whatIf/action',
    'Microsoft.Resources/deployments/operations/read',
    'Microsoft.Resources/deployments/operationstatuses/read',
    'Microsoft.Resources/subscriptions/resourceGroups/read'
) $rgScope
$diagnosticsRole = Ensure-Role 'AI Builder Lab ACA Diagnostics Editor' $DiagnosticsRoleId @('Microsoft.Insights/diagnosticSettings/read','Microsoft.Insights/diagnosticSettings/write') $rgScope

$plan = Invoke-AzCli @('identity','show','--name',$PlanName,'--resource-group',$ResourceGroup,'--output','json') | ConvertFrom-Json
$deploy = Invoke-AzCli @('identity','show','--name',$DeployName,'--resource-group',$ResourceGroup,'--output','json') | ConvertFrom-Json

# Both identities can inspect resources in this RG. Only the plan identity can
# invoke What-If. Only the deploy identity can create ARM deployments or write
# the diagnostic setting, and that resource write is scoped to the ACA target.
Ensure-Assignment $plan.principalId $ReaderRoleId $rgScope
Ensure-Assignment $plan.principalId $whatIfRole $rgScope

Ensure-Assignment $deploy.principalId $ReaderRoleId $rgScope
Ensure-Assignment $deploy.principalId $deploymentRole $rgScope
Ensure-Assignment $deploy.principalId $diagnosticsRole $acaId

Ensure-Fic $PlanName 'github-infrastructure-plan' $PlanSubject
Ensure-Fic $DeployName 'github-infrastructure-deploy' $DeploySubject

$plan = Invoke-AzCli @('identity','show','--name',$PlanName,'--resource-group',$ResourceGroup,'--output','json') | ConvertFrom-Json
$deploy = Invoke-AzCli @('identity','show','--name',$DeployName,'--resource-group',$ResourceGroup,'--output','json') | ConvertFrom-Json
Write-Host "`nSet these GitHub environment variables manually:"
Write-Host "infrastructure-plan:   AZURE_CLIENT_ID=$($plan.clientId)"
Write-Host "infrastructure-deploy: AZURE_CLIENT_ID=$($deploy.clientId)"
Write-Host "Both environments: AZURE_TENANT_ID=$TenantId"
Write-Host "Both environments: AZURE_SUBSCRIPTION_ID=$SubscriptionId"
Write-Host "Both environments: AZURE_RESOURCE_GROUP=$ResourceGroup"
Write-Host 'Configure infrastructure-deploy required reviewers and restrict it to main in GitHub Settings -> Environments.'
