[CmdletBinding()]
param([string]$RepositoryPath=(Join-Path $PSScriptRoot '../../..'))
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath($RepositoryPath)
$files=@(
 'workers/local-powershell/Invoke-LabLocalAction.ps1',
 'workers/local-powershell/Install-LabLocalAgent.ps1',
 'workers/local-powershell/tests/Invoke-LocalAgent.Tests.ps1',
 'workers/local-powershell/tests/Test-PowerShellSyntax.ps1'
)
$errors=@()
foreach($relative in $files){
 $path=Join-Path $root $relative
 if(-not(Test-Path -LiteralPath $path)){throw "Missing PowerShell file: $relative"}
 $tokens=$null;$parseErrors=$null
 [void][System.Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$parseErrors)
 if($parseErrors.Count -gt 0){$errors+=($parseErrors|ForEach-Object{"$($relative): $($_.Message) at line $($_.Extent.StartLineNumber)"})}
}
if($errors.Count -gt 0){$errors|ForEach-Object{Write-Error $_};exit 1}
Write-Host "PowerShell parser validation passed for $($files.Count) files."
