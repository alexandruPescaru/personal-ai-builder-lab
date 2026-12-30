# Windows-only. JSON protocol over private pipes. No payloads on the command line.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Add-Type -AssemblyName System.Security
function Require($condition) { if (!$condition) { throw 'Vault check failed' } }
$utf8 = [Text.UTF8Encoding]::new($false,$true)
$owner = [Security.Principal.WindowsIdentity]::GetCurrent().User
$root = [Environment]::GetFolderPath('LocalApplicationData')
$inputData = [Console]::In.ReadToEnd() | ConvertFrom-Json
$op = $inputData.op
$leaf = 'AIBuilderLabArtifacts-v1'
if ($inputData.fixture) {
    Require ($inputData.fixture -cmatch '^[0-9a-f]{32}$')
    $leaf = 'AIBuilderLabTest-' + $inputData.fixture
}
$dir = Join-Path $root $leaf
$now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$uuid = '[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}'
function Assert-Private($file) {
    $item = Get-Item -Force -LiteralPath $file
    Require (!($item.Attributes -band [IO.FileAttributes]::ReparsePoint))
    Require (!$item.LinkType)
    $acl = Get-Acl -LiteralPath $file
    Require ($acl.GetOwner([Security.Principal.SecurityIdentifier]) -eq $owner)
    $rules = $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])
    Require ($rules.Count -eq 1 -and $rules[0].IdentityReference -eq $owner -and
             $rules[0].AccessControlType -eq 'Allow')
}
function Protect([byte[]]$bytes, [string]$name) {
    return ,([Security.Cryptography.ProtectedData]::Protect($bytes,$utf8.GetBytes($name),'CurrentUser'))
}
function Unseal([byte[]]$bytes, [string]$name) {
    return ,([Security.Cryptography.ProtectedData]::Unprotect($bytes,$utf8.GetBytes($name),'CurrentUser'))
}
function Store-Once([string]$name,[byte[]]$bytes) {
    $file = Join-Path $dir $name
    $temp = $file + '.tmp'
    $stream = [IO.File]::Open($temp,'CreateNew','Write','None')
    try {
        $stream.Write($bytes,0,$bytes.Length)
        $stream.Flush($true)
    } finally { $stream.Dispose() }
    Assert-Private $temp
    [IO.File]::Move($temp,$file)
}
function Load-Bytes($name) {
    $path = Join-Path $dir $name
    Assert-Private $path
    Require ((Get-Item -LiteralPath $path).Length -le 270336)
    return ,([IO.File]::ReadAllBytes($path))
}
function Store-Record($name,$record) {
    $json = ConvertTo-Json -InputObject $record -Compress -Depth 6
    Store-Once $name (Protect $utf8.GetBytes($json) $name)
}
function Read-Record($name) {
    return ($utf8.GetString((Unseal (Load-Bytes $name) $name)) | ConvertFrom-Json)
}
function Drop-File($name) {
    $path = Join-Path $dir $name
    if (Test-Path -LiteralPath $path) {
        Assert-Private $path
        [IO.File]::Delete($path)
    }
}
function Write-Result($result) {
    [Console]::Out.Write((ConvertTo-Json -InputObject $result -Depth 8 -Compress))
}
function Get-Hash([byte[]]$bytes) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Expire {
    # Never follow links, recurse, or delete an unknown file. Pending writes
    # are invisible. A crashed writer cannot hold the exclusive handle.
    $removed = 0
    foreach($item in Get-ChildItem -LiteralPath $dir -Force) {
        if ($item.Name -cnotmatch ('^(' + $uuid + ')\.(package|receipt|decision)(\.tmp)?$')) { continue }
        $key = $Matches[1]
        $kind = $Matches[2]
        $partial = $item.Name.EndsWith('.tmp')
        Require (!$item.PSIsContainer)
        Assert-Private $item.FullName
        $age = ([DateTime]::UtcNow - $item.CreationTimeUtc).TotalSeconds
        $expired = $age -ge 86400
        if ($kind -eq 'decision') { $expired = $age -ge 2592000 }
        if ($kind -eq 'package' -and !$partial) {
            $decision = Join-Path $dir "$key.decision"
            if (Test-Path -LiteralPath $decision) {
                $expired = $expired -or ((Read-Record "$key.decision").action -ne 'accept')
            }
            if (!$expired) {
                try { $expired = (Read-Record $item.Name).expires -le $now }
                catch { $expired = $false } # Deny on read; corrupt data ages out by file creation.
            }
        }
        if ($partial -or $expired) { Drop-File $item.Name; $removed++ }
    }
    return $removed
}
try {
    Require ($op -in @('prepare','stage','confirm','read','decide','discard','sweep'))
    Require ([IO.Path]::IsPathRooted($root) -and !$root.StartsWith('\\'))
    for ($cursor = Get-Item -Force -LiteralPath $root; $cursor; $cursor = $cursor.Parent) {
        Require (!($cursor.Attributes -band [IO.FileAttributes]::ReparsePoint))
    }
    if (!(Test-Path -LiteralPath $dir)) {
        Require ($op -in @('stage','sweep','prepare'))
        $acl = [Security.AccessControl.DirectorySecurity]::new()
        $acl.SetOwner($owner)
        $acl.SetAccessRuleProtection($true,$false)
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($owner,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
        [IO.FileSystemAclExtensions]::Create([IO.DirectoryInfo]::new($dir),$acl)
    }
    Assert-Private $dir
    $lockPath = Join-Path $dir 'access.lock'
    if (Test-Path -LiteralPath $lockPath) { Assert-Private $lockPath }
    $lock = [IO.File]::Open($lockPath,'OpenOrCreate','ReadWrite','None')
    try {
        if ($op -in @('stage','sweep','prepare')) {
            $removed = Expire
            if ($op -eq 'sweep') { Write-Result @{removed=$removed}; return }
            if ($op -eq 'prepare') {
                $used = (Get-ChildItem -Force -File -LiteralPath $dir | Measure-Object -Property Length -Sum).Sum
                Require ($used + 274432 -le 16777216)
                $probe = Protect ($utf8.GetBytes('probe')) 'self-test'
                Require ($utf8.GetString((Unseal $probe 'self-test')) -ceq 'probe')
                Write-Result @{ready=$true}
                return
            }
        }
        $id = $inputData.id
        Require ($id -cmatch ('^'+$uuid+'$'))
        $name = "$id.package"
        $receipt = "$id.receipt"
        $decision = "$id.decision"
        if ($op -eq 'stage') {
            $raw = [Convert]::FromBase64String($inputData.payload)
            Require ($raw.Length -le 262144)
            $package = $utf8.GetString($raw) | ConvertFrom-Json
            Require ($package.id -ceq $id -and $package.created -le $now -and $package.expires -gt $now -and
                     $package.expires -eq $package.created+86400)
            $bytes = Protect $raw $name
            $used = (Get-ChildItem -Force -File -LiteralPath $dir | Measure-Object -Property Length -Sum).Sum
            Require ($used + $bytes.Length + 4096 -le 16777216)
            Store-Once $name $bytes
            Write-Result @{sha256=(Get-Hash $bytes);size_bytes=$bytes.Length}
            return
        }
        $sha = $inputData.sha256
        Require ($sha -cmatch '^[0-9a-f]{64}$')
        $bytes = Load-Bytes $name
        Require ((Get-Hash $bytes) -ceq $sha)
        if ($op -eq 'discard') {
            Require (!(Test-Path -LiteralPath (Join-Path $dir $receipt)))
            Drop-File $name
            Write-Result @{discarded=$true}
            return
        }
        $raw = Unseal $bytes $name
        $package = $utf8.GetString($raw) | ConvertFrom-Json
        Require ($package.id -ceq $id -and $package.created -le $now -and $package.expires -eq $package.created+86400)
        if ($package.expires -le $now) { Drop-File $name; throw 'Expired' }
        if ($op -eq 'confirm') {
            Require ($package.task -ceq $inputData.task -and $package.approval -ceq $inputData.approval -and
                     $package.fence -ceq $inputData.fence -and $bytes.Length -eq $inputData.size_bytes)
            Store-Record $receipt @{sha256=$sha;task=$package.task;approval=$package.approval;fence=$package.fence;expires=$package.expires}
            Write-Result @{confirmed=$true}
            return
        }
        $anchor = Read-Record $receipt
        Require ($anchor.sha256 -ceq $sha -and $anchor.task -ceq $package.task -and
                 $anchor.approval -ceq $package.approval -and $anchor.fence -ceq $package.fence -and
                 $anchor.expires -eq $package.expires)
        $state = 'pending'
        if (Test-Path -LiteralPath (Join-Path $dir $decision)) {
            $audit = Read-Record $decision
            Require ($audit.sha256 -ceq $sha -and $audit.action -eq 'accept')
            $state = 'accept'
        }
        if ($op -eq 'read') {
            Write-Result @{payload=[Convert]::ToBase64String($raw);state=$state}
            return
        }
        Require ($state -eq 'pending' -and $inputData.action -cin @('accept','reject','revise'))
        $reasons = @{accept='review-passed';reject='unsuitable';revise='changes-requested'}
        Store-Record $decision @{id=$id;sha256=$sha;action=$inputData.action;at=$now;task=$package.task;reason=$reasons[$inputData.action]}
        if ($inputData.action -ne 'accept') { Drop-File $name; Drop-File $receipt }
        Write-Result @{decision=$inputData.action}
    } finally { $lock.Dispose() }
} catch {
    [Console]::Error.WriteLine('Vault operation refused.')
    exit 1
}
