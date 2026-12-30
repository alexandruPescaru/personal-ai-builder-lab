# Exercise the PowerShell interface without starting Node or accessing a database.
$ErrorActionPreference = 'Stop'
$launcher = Join-Path $PSScriptRoot '../Invoke-LabCodingTask.ps1'
$id = [guid]::NewGuid()
$base = 'a' * 40
$digest = 'b' * 64
$mock = @{}
function Read-Host { return $mock.answer }
function node {
    $mock.received = $args[1..($args.Count - 1)] -join ' '
    $global:LASTEXITCODE = 0
}
foreach ($mode in 'Submit','Preview','Approve','Execute') {
    $mock.received = ''
    $mock.answer = "$mode $id"
    $expected = "$mode $id $base"
    $extra = @{}
    if ($mode -in 'Approve','Execute') {
        $extra.Digest = $digest
        $expected += " $digest"
    }
    if ($mode -eq 'Approve') {
        $extra.Expiry = 1900000000
        $expected += ' 1900000000'
    }
    & $launcher -Mode $mode -TaskId $id -ReviewedBase $base @extra
    if ($mock.received -cne $expected) { throw 'Incorrect launcher arguments' }
}
$mock.answer = 'no'
$mock.received = ''
try {
    & $launcher -Mode Submit -TaskId $id -ReviewedBase $base
    throw 'Missing confirmation'
} catch {
    if ($_.Exception.Message -cne 'Cancelled.') { throw }
}
if ($mock.received) { throw 'Unexpected invocation' }
'Launcher argument and cancellation checks passed'
