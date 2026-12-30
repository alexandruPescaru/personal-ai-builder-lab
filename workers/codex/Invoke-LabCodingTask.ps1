[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Preview','Approve','Execute')][string]$Mode,
    [Parameter(Mandatory)][guid]$TaskId,
    [ValidatePattern('^[0-9a-f]{64}$')][string]$Digest,
    [long]$Expiry
)
$ErrorActionPreference = 'Stop'
$arguments = @((Join-Path $PSScriptRoot 'index.mjs'), $Mode, $TaskId.ToString())
if ($Mode -ne 'Preview') {
    if (-not $Digest) { throw 'Supply the reviewed digest.' }
    if ($Mode -eq 'Approve' -and $Expiry -le 0) { throw 'Supply the preview expiry.' }
    $confirmation = "$Mode $TaskId"
    if ((Read-Host "Digest $Digest. Type $confirmation to continue") -cne $confirmation) {
        throw 'Cancelled.'
    }
    $arguments += $Digest
    if ($Mode -eq 'Approve') { $arguments += $Expiry }
}
& node @arguments
if ($LASTEXITCODE -ne 0) { throw 'Local task did not succeed.' }
