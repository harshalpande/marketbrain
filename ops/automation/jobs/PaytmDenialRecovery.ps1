#requires -Version 7.5
param([string]$ResultPath,[ValidateSet('Apply','Observe')][string]$Mode)
$ErrorActionPreference='Stop'
$name='MarketBrain-Marketaux-Free-Coverage'
$r=@{passed=$false;ordersEnabled=$false;changed=$false;stage='INSPECT'}
try{
 $task=Get-ScheduledTask -TaskName $name -TaskPath '\'
 $action=@($task.Actions)[0]
 $exe=(Get-Process -Id $PID).Path
 if($task.Description -cne 'MarketBrain 14-day Marketaux Free coverage pilot' -or @($task.Actions).Count -ne 1 -or $action.Arguments -notmatch '^-NoProfile -NonInteractive -File "([^"]+\\ops\\windows\\InvokeMarketauxCoverage\.ps1)"$'){throw 'UNEXPECTED_TASK'}
 $scriptPath=$Matches[1]
 if(!(Test-Path -LiteralPath $scriptPath -PathType Leaf)){throw 'COLLECTOR_SCRIPT_MISSING'}
 $r.triggerCount=@($task.Triggers).Count
 $r.state=[string]$task.State
 $r.logon=[string]$task.Principal.LogonType
 $r.elevated=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
 if($Mode -eq 'Apply' -and !(Test-Path -LiteralPath $action.Execute -PathType Leaf)){
  $r.stage='UPDATE_ACTION'
  $action.Execute=$exe
  $null=Set-ScheduledTask -TaskName $name -TaskPath '\' -Action $action
  $r.changed=$true
 }
 $verified=Get-ScheduledTask -TaskName $name -TaskPath '\'
 if(!(Test-Path -LiteralPath $verified.Actions[0].Execute -PathType Leaf) -or $verified.Actions[0].Arguments -cne $action.Arguments -or @($verified.Triggers).Count -ne $r.triggerCount){throw 'ACTION_VERIFICATION_FAILED'}
 $path=Join-Path $env:LOCALAPPDATA 'MarketBrainMarketaux/latest.json'
 if($Mode -eq 'Apply'){
  $r.stage='RUN_SCHEDULED_TASK'
  $before=(Get-Item -LiteralPath $path).LastWriteTimeUtc
  Start-ScheduledTask -TaskName $name -TaskPath '\'
  $watch=[Diagnostics.Stopwatch]::StartNew()
  do{Start-Sleep -Seconds 2;$updated=(Get-Item -LiteralPath $path).LastWriteTimeUtc}while($updated -le $before -and $watch.Elapsed.TotalSeconds -lt 85)
  if($updated -le $before){throw 'NO_NEW_POLL_REPORT'}
 }
 $r.stage='READ_RESULT'
 $report=Get-Content -LiteralPath $path -Raw|ConvertFrom-Json
 $r.day=$report.day
 $r.pollStatus=$report.status
 $r.unique=$report.today.unique
 $r.failures=$report.today.failures
 $r.requestsLast24h=$report.requestsLast24h
 $r.next=(Get-ScheduledTaskInfo -TaskName $name -TaskPath '\').NextRunTime.ToString('o')
 $r.passed=$report.day -eq [DateTimeOffset]::UtcNow.ToOffset([TimeSpan]::FromMinutes(330)).ToString('yyyy-MM-dd') -and $report.status -in 'COLLECTED','RECENT_POLL','BUDGET_REACHED'
}catch{$r.errorType=$_.Exception.GetType().Name;$r.errorId=$_.FullyQualifiedErrorId;$r.hresult=$_.Exception.HResult}
[IO.File]::WriteAllText($ResultPath,($r|ConvertTo-Json))
if(!$r.passed){exit 1}
