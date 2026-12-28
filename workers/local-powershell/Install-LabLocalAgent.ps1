[CmdletBinding()]
param(
    [string]$RepositoryPath = (Join-Path $PSScriptRoot '../..'),
    [switch]$ConfigureChatGPTDesktop,
    [switch]$RunTests
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repo = [IO.Path]::GetFullPath($RepositoryPath)
$expectedBranch = 'project-orchestrator-dev'

function Invoke-Git {
    param([string[]]$Arguments)

    $git = Get-Command git -CommandType Application -ErrorAction Stop |
        Select-Object -First 1
    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $git.Source
    $startInfo.WorkingDirectory = $repo
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true

    foreach ($argument in $Arguments) {
        [void]$startInfo.ArgumentList.Add($argument)
    }

    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $startInfo

    try {
        $null = $process.Start()
        $stdout = $process.StandardOutput.ReadToEnd()
        $stderr = $process.StandardError.ReadToEnd()
        $process.WaitForExit()

        if ($process.ExitCode -ne 0) {
            throw "git $($Arguments -join ' ') failed: $stderr"
        }

        return $stdout.Trim()
    }
    finally {
        $process.Dispose()
    }
}

if (-not (Test-Path -LiteralPath (Join-Path $repo '.git'))) {
    throw "Not a Git working tree: $repo"
}

$pwsh = Get-Command pwsh -CommandType Application -ErrorAction Stop |
    Select-Object -First 1
$node = Get-Command node -CommandType Application -ErrorAction Stop |
    Select-Object -First 1

$powerShellVersion = $PSVersionTable.PSVersion
if ($powerShellVersion.Major -lt 7 -or
    ($powerShellVersion.Major -eq 7 -and $powerShellVersion.Minor -lt 2)) {
    throw 'PowerShell 7.2 or newer is required.'
}

$nodeVersionText = & $node.Source --version
if ($LASTEXITCODE -ne 0) {
    throw 'Could not read Node.js version.'
}

$nodeVersion = [version]($nodeVersionText.TrimStart('v'))
if ($nodeVersion.Major -lt 20) {
    throw 'Node.js 20 or newer is required.'
}

$origin = Invoke-Git -Arguments @('remote', 'get-url', 'origin')
if ($origin -notmatch '(?i)github\.com[:/]alexandruPescaru/personal-ai-builder-lab(?:\.git)?$') {
    throw "Unexpected origin URL: $origin. No synchronization was attempted."
}

$branch = Invoke-Git -Arguments @('branch', '--show-current')
if ($branch -ne $expectedBranch) {
    throw "Expected branch '$expectedBranch'; found '$branch'. No branch switch was attempted."
}

# Preserve the known local backup directory. Stop on every other tracked or untracked change.
$statusLines = (Invoke-Git -Arguments @('status', '--porcelain', '--untracked-files=all')) -split '\r?\n' |
    Where-Object { $_.Trim() }

$unexpectedChanges = @()
foreach ($line in $statusLines) {
    $trimmedLine = $line.TrimEnd()
    if ($trimmedLine.StartsWith('?? .local-backups/') -or
        $trimmedLine -eq '?? .local-backups') {
        continue
    }

    $unexpectedChanges += $trimmedLine
}

if ($unexpectedChanges.Count -gt 0) {
    throw "Working tree has changes outside .local-backups. Nothing was changed: $($unexpectedChanges -join '; ')"
}

Write-Host 'Fetching origin/project-orchestrator-dev...'
Invoke-Git -Arguments @('fetch', 'origin') | Out-Null

Write-Host 'Fast-forwarding local project-orchestrator-dev...'
Invoke-Git -Arguments @('merge', '--ff-only', 'origin/project-orchestrator-dev') | Out-Null

Write-Host 'Repository synchronized. .local-backups was not read, moved or modified.'

$server = Join-Path $repo 'workers/local-powershell/mcp/server.mjs'
$helper = Join-Path $repo 'workers/local-powershell/Invoke-LabLocalAction.ps1'
if (-not (Test-Path -LiteralPath $server -PathType Leaf)) {
    throw 'MCP server file is missing after synchronization.'
}
if (-not (Test-Path -LiteralPath $helper -PathType Leaf)) {
    throw 'PowerShell action runner is missing after synchronization.'
}

if ($RunTests) {
    $syntaxTest = Join-Path $repo 'workers/local-powershell/tests/Test-PowerShellSyntax.ps1'
    $smokeTest = Join-Path $repo 'workers/local-powershell/tests/Invoke-LocalAgent.Tests.ps1'

    Write-Host 'Checking Node MCP server syntax...'
    & $node.Source --check $server
    if ($LASTEXITCODE -ne 0) {
        throw 'Node MCP server syntax check failed.'
    }

    Write-Host 'Running Node MCP protocol tests...'
    Push-Location (Join-Path $repo 'workers/local-powershell/mcp')
    try {
        & $node.Source --test server.test.mjs
        if ($LASTEXITCODE -ne 0) {
            throw 'Node MCP protocol tests failed.'
        }
    }
    finally {
        Pop-Location
    }

    Write-Host 'Validating PowerShell syntax...'
    & $pwsh.Source -NoLogo -NoProfile -ExecutionPolicy Bypass -File $syntaxTest -RepositoryPath $repo
    if ($LASTEXITCODE -ne 0) {
        throw 'PowerShell parser validation failed.'
    }

    Write-Host 'Running local-agent smoke tests...'
    & $pwsh.Source -NoLogo -NoProfile -ExecutionPolicy Bypass -File $smokeTest -RepositoryPath $repo
    if ($LASTEXITCODE -ne 0) {
        throw "Local-agent smoke tests failed with exit code $LASTEXITCODE."
    }
}

if ($ConfigureChatGPTDesktop) {
    $configDirectory = Join-Path $HOME '.codex'
    $configPath = Join-Path $configDirectory 'config.toml'
    New-Item -ItemType Directory -Path $configDirectory -Force | Out-Null

    $existingConfig = if (Test-Path -LiteralPath $configPath) {
        Get-Content -LiteralPath $configPath -Raw
    }
    else {
        ''
    }

    if ($existingConfig -match '(?m)^\[mcp_servers\.ai_builder_lab_local\]\s*$') {
        Write-Warning "MCP configuration already contains ai_builder_lab_local. It was not overwritten: $configPath"
    }
    else {
        if (Test-Path -LiteralPath $configPath) {
            $backupPath = $configPath + '.bak-' +
                (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' +
                [guid]::NewGuid().ToString('N').Substring(0, 8)
            Copy-Item -LiteralPath $configPath -Destination $backupPath
            Write-Host "Existing Codex configuration backed up to $backupPath"
        }

        $nodeLiteral = ConvertTo-Json -InputObject $node.Source -Compress
        $powerShellLiteral = ConvertTo-Json -InputObject $pwsh.Source -Compress
        $serverLiteral = ConvertTo-Json -InputObject $server -Compress
        $repositoryLiteral = ConvertTo-Json -InputObject $repo -Compress
        $newline = [Environment]::NewLine

        $configBlock = $newline + '[mcp_servers.ai_builder_lab_local]' + $newline +
            "command = $nodeLiteral" + $newline +
            "args = [$serverLiteral]" + $newline +
            "cwd = $repositoryLiteral" + $newline +
            "env = { LAB_POWERSHELL = $powerShellLiteral }" + $newline +
            'startup_timeout_sec = 10' + $newline +
            'tool_timeout_sec = 210' + $newline +
            'enabled = true' + $newline

        Add-Content -LiteralPath $configPath -Value $configBlock -Encoding utf8
        Write-Host "Configured ai_builder_lab_local in $configPath"
    }
}

Write-Host ''
Write-Host 'Local agent installation checks completed.'
Write-Host "PowerShell: $($powerShellVersion.ToString())"
Write-Host "Node.js: $nodeVersionText"
Write-Host "Repository: $repo"

if ($ConfigureChatGPTDesktop) {
    Write-Host 'Restart the ChatGPT desktop app or Codex host, then inspect /mcp.'
}
else {
    Write-Host 'To configure ChatGPT desktop, rerun with -ConfigureChatGPTDesktop.'
}
