[CmdletBinding()]
param(
 [string]$RepositoryPath=(Join-Path $PSScriptRoot '../..'),
 [switch]$ConfigureChatGPTDesktop,
 [switch]$RunTests
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repo=[IO.Path]::GetFullPath($RepositoryPath)
$expectedBranch='project-orchestrator-dev'
function Invoke-Git([string[]]$Arguments) {
 $git=(Get-Command git -CommandType Application -ErrorAction Stop|Select-Object -First 1).Source
 $si=[Diagnostics.ProcessStartInfo]::new();$si.FileName=$git;$si.WorkingDirectory=$repo;$si.UseShellExecute=$false;$si.RedirectStandardOutput=$true;$si.RedirectStandardError=$true
 foreach($a in $Arguments){[void]$si.ArgumentList.Add($a)}
 $p=[Diagnostics.Process]::new();$p.StartInfo=$si
 try{$null=$p.Start();$o=$p.StandardOutput.ReadToEnd();$e=$p.StandardError.ReadToEnd();$p.WaitForExit();if($p.ExitCode-ne 0){throw "git $($Arguments -join ' ') failed: $e"};return $o.Trim()}
 finally{$p.Dispose()}
}
if(-not(Test-Path -LiteralPath (Join-Path $repo '.git'))){throw "Not a Git working tree: $repo"}
$pwsh=Get-Command pwsh -CommandType Application -ErrorAction Stop|Select-Object -First 1
$node=Get-Command node -CommandType Application -ErrorAction Stop|Select-Object -First 1
$pv=$PSVersionTable.PSVersion
if($pv.Major-lt 7 -or ($pv.Major-eq 7 -and $pv.Minor-lt 2)){throw 'PowerShell 7.2 or newer is required.'}
$nodeVersionText=& $node.Source --version
if($LASTEXITCODE-ne 0){throw 'Could not read Node.js version.'}
$nodeVersion=[version]($nodeVersionText.TrimStart('v'))
if($nodeVersion.Major-lt 20){throw 'Node.js 20 or newer is required.'}
$origin=Invoke-Git @('remote','get-url','origin')
if($origin -notmatch '(?i)github\.com[:/]alexandruPescaru/personal-ai-builder-lab(?:\.git)?$'){throw "Unexpected origin URL: $origin. No synchronization was attempted."}

# Preserve the known local backup directory. Stop on every other tracked or untracked change.
$statusLines=(Invoke-Git @('status','--porcelain','--untracked-files=all')) -split '\r?\n' | Where-Object { $_.Trim() }
$unexpected=@()
foreach($line in $statusLines){
 $trimmed=$line.TrimEnd()
 if($trimmed.StartsWith('?? .local-backups/') -or $trimmed -eq '?? .local-backups'){continue}
 $unexpected += $trimmed
}
if($unexpected.Count-gt 0){throw "Working tree has changes outside .local-backups. Nothing was changed: $($unexpected -join '; ')"}

Write-Host 'Fetching origin/project-orchestrator-dev...'
Invoke-Git @('fetch','origin')|Out-Null
Write-Host 'Fast-forwarding local project-orchestrator-dev...'
Invoke-Git @('merge','--ff-only','origin/project-orchestrator-dev')|Out-Null
Write-Host 'Repository synchronized. .local-backups was not read, moved or modified.'

$server=Join-Path $repo 'workers/local-powershell/mcp/server.mjs'
$helper=Join-Path $repo 'workers/local-powershell/Invoke-LabLocalAction.ps1'
if(-not(Test-Path -LiteralPath $server -PathType Leaf)){throw 'MCP server file is missing after synchronization.'}
if(-not(Test-Path -LiteralPath $helper -PathType Leaf)){throw 'PowerShell action runner is missing after synchronization.'}

if($RunTests){
 $syntax=Join-Path $repo 'workers/local-powershell/tests/Test-PowerShellSyntax.ps1'
 $smoke=Join-Path $repo 'workers/local-powershell/tests/Invoke-LocalAgent.Tests.ps1'
 Write-Host 'Checking Node MCP server syntax...'
 & $node.Source --check $server
 if($LASTEXITCODE-ne 0){throw 'Node MCP server syntax check failed.'}
 Write-Host 'Running Node MCP protocol tests...'
 Push-Location (Join-Path $repo 'workers/local-powershell/mcp')
 try { & $node.Source --test server.test.mjs; if($LASTEXITCODE-ne 0){throw 'Node MCP protocol tests failed.'} }
 finally { Pop-Location }
 Write-Host 'Validating PowerShell syntax...'
 & $pwsh.Source -NoLogo -NoProfile -ExecutionPolicy Bypass -File $syntax -RepositoryPath $repo
 if($LASTEXITCODE-ne 0){throw 'PowerShell parser validation failed.'}
 Write-Host 'Running local-agent smoke tests...'
 & $pwsh.Source -NoLogo -NoProfile -ExecutionPolicy Bypass -File $smoke -RepositoryPath $repo
 if($LASTEXITCODE-ne 0){throw "Local-agent smoke tests failed with exit code $LASTEXITCODE."}
}

if($ConfigureChatGPTDesktop){
 $configDir=Join-Path $HOME '.codex';$configPath=Join-Path $configDir 'config.toml'
 New-Item -ItemType Directory -Path $configDir -Force|Out-Null
 $existing=if(Test-Path -LiteralPath $configPath){Get-Content -LiteralPath $configPath -Raw}else{''}
 if($existing -match '(?m)^\[mcp_servers\.ai_builder_lab_local\]\s*$'){
  Write-Warning "MCP configuration already contains ai_builder_lab_local. It was not overwritten: $configPath"
 } else {
  if(Test-Path -LiteralPath $configPath){$backup=$configPath+'.bak-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8);Copy-Item -LiteralPath $configPath -Destination $backup;Write-Host "Existing Codex configuration backed up to $backup"}
  $nodeLiteral=ConvertTo-Json -InputObject $node.Source -Compress
  $pwshLiteral=ConvertTo-Json -InputObject $pwsh.Source -Compress
  $serverLiteral=ConvertTo-Json -InputObject $server -Compress
  $repoLiteral=ConvertTo-Json -InputObject $repo -Compress
  $nl=[Environment]::NewLine
  $block=$nl+'[mcp_servers.ai_builder_lab_local]'+$nl+
   "command = $nodeLiteral"+$nl+
   "args = [$serverLiteral]"+$nl+
   "cwd = $repoLiteral"+$nl+
   "env = { LAB_POWERSHELL = $pwshLiteral }"+$nl+
   'startup_timeout_sec = 10'+$nl+
   'tool_timeout_sec = 210'+$nl+
   'enabled = true'+$nl
  Add-Content -LiteralPath $configPath -Value $block -Encoding utf8
  Write-Host "Configured ai_builder_lab_local in $configPath"
 }
}
if($RunTests){
 $syntax=Join-Path $repo 'workers/local-powershell/tests/Test-PowerShellSyntax.ps1'
 $smoke=Join-Path $repo 'workers/local-powershell/tests/Invoke-LocalAgent.Tests.ps1'
 Write-Host 'Checking Node MCP server syntax...'
 & $node.Source --check $server
 if($LASTEXITCODE-ne 0){throw 'Node MCP server syntax check failed.'}
 Write-Host 'Running Node MCP protocol tests...'
 Push-Location (Join-Path $repo 'workers/local-powershell/mcp')
 try { & $node.Source --test server.test.mjs; if($LASTEXITCODE-ne 0){throw 'Node MCP protocol tests failed.'} }
 finally { Pop-Location }
 Write-Host 'Validating PowerShell syntax...'
 & $pwsh.Source -NoLogo -NoProfile -ExecutionPolicy Bypass -File $syntax -RepositoryPath $repo
 if($LASTEXITCODE-ne 0){throw 'PowerShell parser validation failed.'}
 Write-Host 'Running local-agent smoke tests...'
 & $pwsh.Source -NoLogo -NoProfile -ExecutionPolicy Bypass -File $smoke -RepositoryPath $repo
 if($LASTEXITCODE-ne 0){throw "Local-agent smoke tests failed with exit code $LASTEXITCODE."}
}
Write-Host ''
Write-Host 'Local agent installation checks completed.'
Write-Host "PowerShell: $($pv.ToString())"
Write-Host "Node.js: $nodeVersionText"
Write-Host "Repository: $repo"
if($ConfigureChatGPTDesktop){Write-Host 'Restart the ChatGPT desktop app or Codex host, then inspect /mcp.'}
else{Write-Host 'To configure ChatGPT desktop, rerun with -ConfigureChatGPTDesktop.'}
){throw "Unexpected origin URL: $origin. No synchronization was attempted."}
$branch=Invoke-Git @('branch','--show-current')
if($branch-ne $expectedBranch){throw "Expected branch '$expectedBranch'; found '$branch'. No branch switch was attempted."}

# Preserve the known local backup directory. Stop on every other tracked or untracked change.
$statusLines=(Invoke-Git @('status','--porcelain','--untracked-files=all')) -split '\r?\n' | Where-Object { $_.Trim() }
$unexpected=@()
foreach($line in $statusLines){
 $trimmed=$line.TrimEnd()
 if($trimmed.StartsWith('?? .local-backups/') -or $trimmed -eq '?? .local-backups'){continue}
 $unexpected += $trimmed
}
if($unexpected.Count-gt 0){throw "Working tree has changes outside .local-backups. Nothing was changed: $($unexpected -join '; ')"}

Write-Host 'Fetching origin/project-orchestrator-dev...'
Invoke-Git @('fetch','origin')|Out-Null
Write-Host 'Fast-forwarding local project-orchestrator-dev...'
Invoke-Git @('merge','--ff-only','origin/project-orchestrator-dev')|Out-Null
Write-Host 'Repository synchronized. .local-backups was not read, moved or modified.'

$server=Join-Path $repo 'workers/local-powershell/mcp/server.mjs'
$helper=Join-Path $repo 'workers/local-powershell/Invoke-LabLocalAction.ps1'
if(-not(Test-Path -LiteralPath $server -PathType Leaf)){throw 'MCP server file is missing after synchronization.'}
if(-not(Test-Path -LiteralPath $helper -PathType Leaf)){throw 'PowerShell action runner is missing after synchronization.'}

if($ConfigureChatGPTDesktop){
 $configDir=Join-Path $HOME '.codex';$configPath=Join-Path $configDir 'config.toml'
 New-Item -ItemType Directory -Path $configDir -Force|Out-Null
 $existing=if(Test-Path -LiteralPath $configPath){Get-Content -LiteralPath $configPath -Raw}else{''}
 if($existing -match '(?m)^\[mcp_servers\.ai_builder_lab_local\]\s*$'){
  Write-Warning "MCP configuration already contains ai_builder_lab_local. It was not overwritten: $configPath"
 } else {
  if(Test-Path -LiteralPath $configPath){$backup=$configPath+'.bak-'+(Get-Date -Format 'yyyyMMdd-HHmmss');Copy-Item -LiteralPath $configPath -Destination $backup;Write-Host "Existing Codex configuration backed up to $backup"}
  $nodeLiteral=ConvertTo-Json -InputObject $node.Source -Compress
  $pwshLiteral=ConvertTo-Json -InputObject $pwsh.Source -Compress
  $serverLiteral=ConvertTo-Json -InputObject $server -Compress
  $repoLiteral=ConvertTo-Json -InputObject $repo -Compress
  $nl=[Environment]::NewLine
  $block=$nl+'[mcp_servers.ai_builder_lab_local]'+$nl+
   "command = $nodeLiteral"+$nl+
   "args = [$serverLiteral]"+$nl+
   "cwd = $repoLiteral"+$nl+
   "env = { LAB_POWERSHELL = $pwshLiteral }"+$nl+
   'startup_timeout_sec = 10'+$nl+
   'tool_timeout_sec = 210'+$nl+
   'enabled = true'+$nl
  Add-Content -LiteralPath $configPath -Value $block -Encoding utf8
  Write-Host "Configured ai_builder_lab_local in $configPath"
 }
}
if($RunTests){
 $test=Join-Path $repo 'workers/local-powershell/tests/Invoke-LocalAgent.Tests.ps1'
 Write-Host 'Running local-agent smoke tests...'
 & $pwsh.Source -NoLogo -NoProfile -File $test -RepositoryPath $repo
 if($LASTEXITCODE-ne 0){throw "Local-agent smoke tests failed with exit code $LASTEXITCODE."}
}
Write-Host ''
Write-Host 'Local agent installation checks completed.'
Write-Host "PowerShell: $($pv.ToString())"
Write-Host "Node.js: $nodeVersionText"
Write-Host "Repository: $repo"
if($ConfigureChatGPTDesktop){Write-Host 'Restart the ChatGPT desktop app or Codex host, then inspect /mcp.'}
else{Write-Host 'To configure ChatGPT desktop, rerun with -ConfigureChatGPTDesktop.'}
