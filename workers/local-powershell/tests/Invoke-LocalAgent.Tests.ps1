[CmdletBinding()]
param([Parameter(Mandatory)][string]$RepositoryPath)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repo=[IO.Path]::GetFullPath($RepositoryPath)
$helper=Join-Path $repo 'workers/local-powershell/Invoke-LabLocalAction.ps1'
$pwsh=(Get-Command pwsh -CommandType Application -ErrorAction Stop|Select-Object -First 1).Source
$passed=0;$failed=0
function Assert([bool]$Condition,[string]$Name) {
 if($Condition){$script:passed++;Write-Host "PASS $Name" -ForegroundColor Green}
 else{$script:failed++;Write-Host "FAIL $Name" -ForegroundColor Red}
}
function Run-Helper([string[]]$Arguments) {
 $si=[Diagnostics.ProcessStartInfo]::new()
 $si.FileName=$pwsh;$si.WorkingDirectory=$repo;$si.UseShellExecute=$false;$si.CreateNoWindow=$true;$si.RedirectStandardOutput=$true;$si.RedirectStandardError=$true
 foreach($a in @('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-File',$helper)+$Arguments){[void]$si.ArgumentList.Add($a)}
 $p=[Diagnostics.Process]::new();$p.StartInfo=$si
 try{$null=$p.Start();$o=$p.StandardOutput.ReadToEnd();$e=$p.StandardError.ReadToEnd();$p.WaitForExit();return [pscustomobject]@{Code=$p.ExitCode;Out=$o;Err=$e}}
 finally{$p.Dispose()}
}

$r=Run-Helper @('-Action','git-status','-RepositoryPath',$repo)
Assert ($r.Code -eq 0 -and $r.Out -match '##') 'git-status succeeds'

$r=Run-Helper @('-Action','file-read','-RepositoryPath',$repo,'-RelativePath','README.md')
Assert ($r.Code -eq 0 -and $r.Out -match 'Personal AI Builder Lab') 'safe repository file can be read'

$r=Run-Helper @('-Action','file-read','-RepositoryPath',$repo,'-RelativePath','../.git/config')
Assert ($r.Code -ne 0) 'path traversal is rejected'

$r=Run-Helper @('-Action','file-read','-RepositoryPath',$repo,'-RelativePath','.local-backups/private.txt')
Assert ($r.Code -ne 0) 'local backup paths are rejected'

$r=Run-Helper @('-Action','git-fetch','-RepositoryPath',$repo)
Assert ($r.Code -ne 0 -and ($r.Err+$r.Out) -match 'approval') 'git-fetch is denied without local approval'

$r=Run-Helper @('-Action','git-pull-ff','-RepositoryPath',$repo)
Assert ($r.Code -ne 0 -and ($r.Err+$r.Out) -match 'approval') 'git-pull-ff is denied without local approval'

$audit=Join-Path $env:LOCALAPPDATA 'AIBuilderLab/local-agent/history.jsonl'
Assert (Test-Path -LiteralPath $audit) 'execution history is persisted locally'

Write-Host ""
Write-Host "Local agent smoke tests: $passed passed; $failed failed."
if($failed -gt 0){exit 1}
exit 0
