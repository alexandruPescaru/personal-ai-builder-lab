[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('git-status','git-log','git-branch','git-diff-check','docker-ps','git-fetch','git-pull-ff')]
    [string]$Action,
    [switch]$Approve,
    [string]$RepositoryPath = (Join-Path $PSScriptRoot '../..')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-AuditEvent {
    param([string]$ActionName,[string]$Outcome,[int]$ExitCode,[long]$DurationMs)
    $auditRoot = Join-Path $env:LOCALAPPDATA 'AIBuilderLab/local-agent'
    $auditFile = Join-Path $auditRoot 'audit.jsonl'
    New-Item -ItemType Directory -Path $auditRoot -Force | Out-Null
    $event = [ordered]@{
        timestamp_utc = [DateTime]::UtcNow.ToString('o')
        action = $ActionName
        outcome = $Outcome
        exit_code = $ExitCode
        duration_ms = $DurationMs
        computer = $env:COMPUTERNAME
        user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    }
    ($event | ConvertTo-Json -Compress) | Add-Content -LiteralPath $auditFile -Encoding utf8
}

function Invoke-Process {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string[]]$Arguments,
        [Parameter(Mandatory)][string]$WorkingDirectory,
        [int]$TimeoutSeconds = 30
    )
    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $FilePath
    $startInfo.WorkingDirectory = $WorkingDirectory
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    foreach ($argument in $Arguments) { [void]$startInfo.ArgumentList.Add($argument) }

    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        if (-not $process.Start()) { throw "Could not start '$FilePath'." }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            try { $process.Kill($true) } catch {}
            throw "Action exceeded the $TimeoutSeconds-second timeout."
        }
        $stdout = $stdoutTask.GetAwaiter().GetResult()
        $stderr = $stderrTask.GetAwaiter().GetResult()
        $clock.Stop()
        return [pscustomobject]@{ ExitCode = $process.ExitCode; DurationMs = $clock.ElapsedMilliseconds; Stdout = $stdout; Stderr = $stderr }
    }
    finally { if ($process) { $process.Dispose() } }
}

$repo = [System.IO.Path]::GetFullPath($RepositoryPath)
if (-not (Test-Path -LiteralPath (Join-Path $repo '.git'))) {
    throw "RepositoryPath is not a Git working tree: $repo"
}
$git = (Get-Command git -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
$docker = Get-Command docker -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1

$readOnlyActions = @('git-status','git-log','git-branch','git-diff-check','docker-ps')
$approvalActions = @('git-fetch','git-pull-ff')
if ($Action -in $approvalActions -and -not $Approve) {
    throw "Action '$Action' changes local Git metadata or files. Re-run with -Approve after reviewing the action."
}
if ($Action -notin $readOnlyActions -and $Action -notin $approvalActions) {
    throw "Action '$Action' is not registered."
}

$arguments = switch ($Action) {
    'git-status' { @('-C',$repo,'status','--short','--branch') }
    'git-log' { @('-C',$repo,'log','-5','--oneline','--decorate') }
    'git-branch' { @('-C',$repo,'branch','--show-current') }
    'git-diff-check' { @('-C',$repo,'diff','--check') }
    'git-fetch' { @('-C',$repo,'fetch','origin') }
    'git-pull-ff' { @('-C',$repo,'pull','--ff-only') }
    'docker-ps' { @('ps','--format','table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}') }
}

if ($Action -eq 'docker-ps') {
    if (-not $docker) { throw 'Docker CLI was not found on PATH.' }
    $executable = $docker.Source
}
else { $executable = $git }

if ($Action -eq 'git-pull-ff') {
    $statusText = & $git -C $repo status --porcelain
    if ($LASTEXITCODE -ne 0) { throw 'Could not verify the working tree before pull.' }
    if ($statusText) { throw 'Refusing git pull: working tree is not clean. Resolve local changes first.' }
}

$timeout = if ($Action -in @('git-fetch','git-pull-ff')) { 120 } else { 30 }
$started = [DateTime]::UtcNow
try {
    $result = Invoke-Process -FilePath $executable -Arguments $arguments -WorkingDirectory $repo -TimeoutSeconds $timeout
    if ($result.Stdout) { Write-Output $result.Stdout.TrimEnd() }
    if ($result.Stderr) { [Console]::Error.WriteLine($result.Stderr.TrimEnd()) }
    $outcome = if ($result.ExitCode -eq 0) { 'succeeded' } else { 'failed' }
    Write-AuditEvent -ActionName $Action -Outcome $outcome -ExitCode $result.ExitCode -DurationMs $result.DurationMs
    if ($result.ExitCode -ne 0) { throw "Action '$Action' failed with exit code $($result.ExitCode)." }
    Write-Host "Completed '$Action' in $($result.DurationMs) ms."
}
catch {
    $elapsed = [long](([DateTime]::UtcNow - $started).TotalMilliseconds)
    try { Write-AuditEvent -ActionName $Action -Outcome 'error' -ExitCode 1 -DurationMs $elapsed } catch {}
    throw
}
