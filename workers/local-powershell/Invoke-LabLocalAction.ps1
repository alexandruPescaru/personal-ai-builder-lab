[CmdletBinding()]
param(
 [Parameter(Mandatory)]
 [ValidateSet('git-status','git-log','git-branch','git-diff-check','git-fetch','git-pull-ff','docker-ps','docker-container-status','azure-account','azure-resource-group','file-list','file-read','test-local-agent')]
 [string]$Action,
 [string]$RepositoryPath=(Join-Path $PSScriptRoot '../..'),
 [string]$RelativePath,
 [string]$ResourceGroup,
 [string]$ContainerName,
 [string]$RequestId=([guid]::NewGuid().ToString()),
 [switch]$RequireInteractiveApproval
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repo=[IO.Path]::GetFullPath($RepositoryPath)
$historyRoot=Join-Path $env:LOCALAPPDATA 'AIBuilderLab/local-agent'
$resultsRoot=Join-Path $historyRoot 'results'

function Protect-Output([AllowEmptyString()][string]$Value) {
 if ($null -eq $Value) { return '' }
 $safe=$Value
 $safe=[regex]::Replace($safe,'(?i)(authorization\s*[:=]\s*bearer\s+)[^\s,;]+','$1[REDACTED]')
 $safe=[regex]::Replace($safe,'(?i)(bearer\s+)[A-Za-z0-9._~+/-]+=*','$1[REDACTED]')
 $safe=[regex]::Replace($safe,'(?i)(["'']?(?:password|passwd|pwd|secret(?:_key|accesskey)?|secretaccesskey|private[_-]?key|client[_-]?secret|connection[_-]?string|access[_-]?token|refresh[_-]?token|access[_-]?key|api[_-]?key|account[_-]?key|shared[_-]?access[_-]?signature|token)["'']?\s*[:=]\s*)("[^"]*"|''[^'']*''|[^\s,;]+)','$1[REDACTED]')
 $safe=[regex]::Replace($safe,'(?i)(AccountKey|SharedAccessSignature|pwd|password)=([^;''"\s]+)','$1=[REDACTED]')
 if ($safe.Length -gt 16000) { $safe=$safe.Substring(0,16000)+([Environment]::NewLine+'[TRUNCATED]') }
 return $safe
}
function Save-ExecutionResult([string]$ToolAction,[string]$Status,[int]$ExitCode,[long]$DurationMs,[string]$Stdout,[string]$Stderr) {
 New-Item -ItemType Directory -Path $resultsRoot -Force | Out-Null
 $result=[ordered]@{timestamp_utc=[DateTime]::UtcNow.ToString('o');request_id=$RequestId;action=$ToolAction;status=$Status;exit_code=$ExitCode;duration_ms=$DurationMs;stdout=(Protect-Output $Stdout);stderr=(Protect-Output $Stderr)}
 $resultPath=Join-Path $resultsRoot ($RequestId+'.json')
 ($result|ConvertTo-Json -Depth 5)|Set-Content -LiteralPath $resultPath -Encoding utf8
 $event=[ordered]@{timestamp_utc=[DateTime]::UtcNow.ToString('o');request_id=$RequestId;action=$ToolAction;status=$Status;exit_code=$ExitCode;duration_ms=$DurationMs;result_file=$resultPath}
 ($event|ConvertTo-Json -Compress)|Add-Content -LiteralPath (Join-Path $historyRoot 'history.jsonl') -Encoding utf8
}
function Confirm-LocalAction([string]$Title,[string]$Message) {
 if (-not $RequireInteractiveApproval) { throw 'Action requires local interactive approval.' }
 if (-not $IsWindows) { throw 'Interactive approval is Windows-only. Action denied.' }
 try {
  Add-Type -AssemblyName System.Windows.Forms
  $choice=[System.Windows.Forms.MessageBox]::Show($Message,$Title,[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning,[System.Windows.Forms.MessageBoxDefaultButton]::Button2)
  if ($choice -ne [System.Windows.Forms.DialogResult]::Yes) { throw 'Local operator denied the action.' }
 } catch {
  if ($_.Exception.Message -eq 'Local operator denied the action.') { throw }
  throw "Could not display approval dialog. Action denied. $($_.Exception.Message)"
 }
}
function Invoke-Process([string]$FilePath,[string[]]$Arguments,[string]$WorkingDirectory,[int]$TimeoutSeconds=30) {
 $si=[Diagnostics.ProcessStartInfo]::new()
 $si.FileName=$FilePath;$si.WorkingDirectory=$WorkingDirectory;$si.UseShellExecute=$false;$si.CreateNoWindow=$true;$si.RedirectStandardOutput=$true;$si.RedirectStandardError=$true
 foreach($arg in $Arguments){[void]$si.ArgumentList.Add($arg)}
 $p=[Diagnostics.Process]::new();$p.StartInfo=$si;$clock=[Diagnostics.Stopwatch]::StartNew()
 try {
  if(-not $p.Start()){throw "Could not start '$FilePath'."}
  $outTask=$p.StandardOutput.ReadToEndAsync();$errTask=$p.StandardError.ReadToEndAsync()
  if(-not $p.WaitForExit($TimeoutSeconds*1000)){try{$p.Kill($true)}catch{};throw "Action timed out after $TimeoutSeconds seconds."}
  $o=$outTask.GetAwaiter().GetResult();$e=$errTask.GetAwaiter().GetResult();$clock.Stop()
  return [pscustomobject]@{ExitCode=$p.ExitCode;DurationMs=$clock.ElapsedMilliseconds;Stdout=$o;Stderr=$e}
 } finally {$p.Dispose()}
}
function Get-Executable([string]$Name) {
 $c=Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue|Select-Object -First 1
 if(-not $c){throw "Required executable '$Name' was not found on PATH."}
 return $c.Source
}
function Get-SafeRepoPath([string]$PathValue) {
 if([string]::IsNullOrWhiteSpace($PathValue)){$PathValue='.'}
 if([IO.Path]::IsPathRooted($PathValue)){throw 'Only repository-relative paths are accepted.'}
 $candidate=[IO.Path]::GetFullPath((Join-Path $repo $PathValue))
 $prefix=$repo.TrimEnd([IO.Path]::DirectorySeparatorChar)+[IO.Path]::DirectorySeparatorChar
 if(-not $candidate.Equals($repo,[StringComparison]::OrdinalIgnoreCase)-and -not $candidate.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)){throw 'Path escapes repository root.'}
 $relative=[IO.Path]::GetRelativePath($repo,$candidate).Replace('\','/')
 if($relative -match '(^|/)\.git(/|$)|(^|/)\.local-backups(/|$)|(^|/)\.(azure|aws|kube|ssh)(/|$)|(^|/)\.(env($|\.)|npmrc$|pypirc$|netrc$|git-credentials$)|(^|/)(secrets?|credentials?)(/|$)|\.(pem|pfx|p12|key|kdbx|tfstate)$'){throw 'Path excluded from inspection.'}
 $cursor=$repo
 foreach($part in ($relative -split '/')){
  if($part -eq '.'){continue};$cursor=Join-Path $cursor $part
  if(Test-Path -LiteralPath $cursor){$item=Get-Item -LiteralPath $cursor -Force;if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint)-ne 0){throw 'Symbolic links and reparse points are excluded.'}}
 }
 return $candidate
}
if(-not(Test-Path -LiteralPath (Join-Path $repo '.git'))){throw "Not a Git working tree: $repo"}
if($RequestId -notmatch '^[a-fA-F0-9-]{36}$'){throw 'RequestId must be a GUID.'}
$started=[DateTime]::UtcNow;$status='failed';$exitCode=1;$duration=0;$stdout='';$stderr=''
try {
 switch($Action){
  'git-status' {$r=Invoke-Process (Get-Executable 'git') @('-C',$repo,'status','--short','--branch') $repo}
  'git-log' {$r=Invoke-Process (Get-Executable 'git') @('-C',$repo,'log','-5','--oneline','--decorate') $repo}
  'git-branch' {$r=Invoke-Process (Get-Executable 'git') @('-C',$repo,'branch','--show-current') $repo}
  'git-diff-check' {$r=Invoke-Process (Get-Executable 'git') @('-C',$repo,'diff','--check') $repo}
  'git-fetch' {Confirm-LocalAction 'AI Builder Lab approval' 'Approve git fetch from origin? Only local remote-tracking refs are updated.';$r=Invoke-Process (Get-Executable 'git') @('-C',$repo,'fetch','origin') $repo 120}
  'git-pull-ff' {Confirm-LocalAction 'AI Builder Lab approval' 'Approve fast-forward-only pull? It will not merge divergent history.';$check=Invoke-Process (Get-Executable 'git') @('-C',$repo,'status','--porcelain') $repo;if($check.ExitCode-ne 0){throw 'Could not verify worktree.'};if(-not[string]::IsNullOrWhiteSpace($check.Stdout)){throw 'Refusing pull: working tree is not clean.'};$r=Invoke-Process (Get-Executable 'git') @('-C',$repo,'pull','--ff-only') $repo 120}
  'docker-ps' {$r=Invoke-Process (Get-Executable 'docker') @('ps','--format','table {{.Names}}  {{.Image}}  {{.Status}}  {{.Ports}}') $repo 30}
  'docker-container-status' {if($ContainerName-notmatch '^[A-Za-z0-9_.-]{1,128}$'){throw 'Invalid container name.'};$fmt='{{.Name}} {{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}no-healthcheck{{end}}';$r=Invoke-Process (Get-Executable 'docker') @('inspect','--format',$fmt,$ContainerName) $repo 30}
  'azure-account' {$r=Invoke-Process (Get-Executable 'az') @('account','show','--query','{name:name,id:id,tenantId:tenantId,user:user.name,state:state}','--output','json') $repo 30}
  'azure-resource-group' {if($ResourceGroup-notmatch '^[A-Za-z0-9_.()\-]{1,90}$'){throw 'Invalid resource group name.'};$r=Invoke-Process (Get-Executable 'az') @('group','show','--name',$ResourceGroup,'--query','{name:name,location:location,id:id,provisioningState:properties.provisioningState}','--output','json') $repo 30}
  'file-list' {$target=Get-SafeRepoPath $RelativePath;if(-not(Test-Path -LiteralPath $target -PathType Container)){throw 'Directory does not exist.'};$items=Get-ChildItem -LiteralPath $target -File -Force|Where-Object{$_.Name-notmatch '(^\.env($|\.)|secret|credential|token|\.pem$|\.pfx$|\.key$)'}|Select-Object -First 200 @{n='name';e={$_.Name}},@{n='size_bytes';e={$_.Length}},@{n='last_write_utc';e={$_.LastWriteTimeUtc.ToString('o')}};$stdout=$items|ConvertTo-Json -Depth 4;$exitCode=0;$duration=([DateTime]::UtcNow-$started).TotalMilliseconds}
  'file-read' {$target=Get-SafeRepoPath $RelativePath;if(-not(Test-Path -LiteralPath $target -PathType Leaf)){throw 'File does not exist.'};$item=Get-Item -LiteralPath $target -Force;if($item.Length-gt 65536){throw 'File exceeds 64 KiB limit.'};$bytes=[IO.File]::ReadAllBytes($target);if($bytes-contains 0){throw 'Binary files cannot be inspected.'};$stdout=[Text.Encoding]::UTF8.GetString($bytes);$exitCode=0;$duration=([DateTime]::UtcNow-$started).TotalMilliseconds}
  'test-local-agent' {
   Confirm-LocalAction 'AI Builder Lab test execution' 'Run the local-agent validation suite? This runs checked-in PowerShell and Node tests.'
   $syntaxPath=Join-Path $repo 'workers/local-powershell/tests/Test-PowerShellSyntax.ps1'
   $smokePath=Join-Path $repo 'workers/local-powershell/tests/Invoke-LocalAgent.Tests.ps1'
   $syntax=Invoke-Process (Get-Executable 'pwsh') @('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-File',$syntaxPath,'-RepositoryPath',$repo) $repo 60
   $nodeTest=Invoke-Process (Get-Executable 'node') @('--test','server.test.mjs') (Join-Path $PSScriptRoot 'mcp') 60
   $smoke=Invoke-Process (Get-Executable 'pwsh') @('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-File',$smokePath,'-RepositoryPath',$repo) $repo 180
   $stdout=$syntax.Stdout+[Environment]::NewLine+$nodeTest.Stdout+[Environment]::NewLine+$smoke.Stdout
   $stderr=$syntax.Stderr+[Environment]::NewLine+$nodeTest.Stderr+[Environment]::NewLine+$smoke.Stderr
   $exitCode=if($syntax.ExitCode-ne 0){$syntax.ExitCode}elseif($nodeTest.ExitCode-ne 0){$nodeTest.ExitCode}else{$smoke.ExitCode}
   $duration=$syntax.DurationMs+$nodeTest.DurationMs+$smoke.DurationMs
  }
 }
 if($Action -in @('git-status','git-log','git-branch','git-diff-check','git-fetch','git-pull-ff','docker-ps','docker-container-status','azure-account','azure-resource-group','test-local-agent')){$stdout=$r.Stdout;$stderr=$r.Stderr;$exitCode=$r.ExitCode;$duration=$r.DurationMs}
 $status=if($exitCode-eq 0){'succeeded'}else{'failed'}
 Save-ExecutionResult $Action $status $exitCode $duration $stdout $stderr
 $safeOut=Protect-Output $stdout;$safeErr=Protect-Output $stderr
 if($safeOut){Write-Output $safeOut};if($safeErr){[Console]::Error.WriteLine($safeErr)}
 if($exitCode-ne 0){exit $exitCode}
} catch {
 $stderr=$_.Exception.Message;$duration=[long](([DateTime]::UtcNow-$started).TotalMilliseconds)
 try{Save-ExecutionResult $Action 'error' 1 $duration $stdout $stderr}catch{}
 [Console]::Error.WriteLine((Protect-Output $stderr));exit 1
}
