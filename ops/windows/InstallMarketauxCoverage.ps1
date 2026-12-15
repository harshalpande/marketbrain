#Requires -Version 7.2
[CmdletBinding()]param([switch]$RunWhileSignedOut)
$ErrorActionPreference='Stop'
. "$PSScriptRoot/MarketauxCoverage.ps1"
$root=Get-MarketauxRoot
$null=[IO.Directory]::CreateDirectory($root)
$name='MarketBrain-Marketaux-Free-Coverage'
$user=[Security.Principal.WindowsIdentity]::GetCurrent().Name
$exe=(Get-Process -Id $PID).Path
$task=Get-ScheduledTask -TaskName $name -TaskPath '\' -ErrorAction SilentlyContinue
if($task -and ($task.Description -ne 'MarketBrain 14-day Marketaux Free coverage pilot' -or $task.Principal.UserId -ine $user)){throw 'MARKETAUX_TASK_NAME_IN_USE'}
Write-Host '[10%] Preparing the free-plan news collector under the current Windows account.'
$secret=Read-Host 'Marketaux API token (hidden, saved with Windows user encryption)' -AsSecureString
try{
 if(!$secret.Length){throw 'MARKETAUX_TOKEN_EMPTY'}
 $lock=[IO.File]::Open((Join-Path $root 'coverage.lock'),'OpenOrCreate','ReadWrite','None')
 try{
  $now=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  $s=Get-MarketauxState $root $now
  if(!$s.pilotStart){$s.pilotStart=$now}
  if($now -ge $s.pilotStart+14*86400){throw 'MARKETAUX_PILOT_ALREADY_ENDED'}
  if($s.pauseReason -in 'MARKETAUX_HTTP_401','MARKETAUX_HTTP_403'){$s.pausedUntil=0;$s.pauseReason=$null}
  Write-MarketauxJson (Join-Path $root 'coverage.json') $s
  $tmp=Join-Path $root 'token.dpapi.tmp'
  [IO.File]::WriteAllText($tmp,($secret|ConvertFrom-SecureString))
  [IO.File]::Move($tmp,(Join-Path $root 'token.dpapi'),$true)
 }finally{$lock.Dispose()}
}finally{$secret.Dispose()}
$action=New-ScheduledTaskAction -Execute $exe -Argument ('-NoProfile -NonInteractive -File "'+(Join-Path $PSScriptRoot 'InvokeMarketauxCoverage.ps1')+'"')
$end=[DateTimeOffset]::FromUnixTimeSeconds($s.pilotStart+14*86400)
$india=[TimeZoneInfo]::FindSystemTimeZoneById('India Standard Time')
$today=[TimeZoneInfo]::ConvertTime([DateTimeOffset]::UtcNow,$india).Date
# Daily triggers are presented to Windows in local time. Explicit offsets keep the intended IST times.
$minutes=@(0..22|ForEach-Object {500+20*$_})+@(1140)
$triggers=foreach($minute in $minutes){
 $instant=[DateTimeOffset]::new($today.AddMinutes($minute),[TimeSpan]::FromMinutes(330))
 $trigger=New-ScheduledTaskTrigger -Daily -At $instant.LocalDateTime
 $trigger.StartBoundary=$instant.ToString('yyyy-MM-ddTHH:mm:sszzz')
 $trigger.EndBoundary=$end.ToString('yyyy-MM-ddTHH:mm:sszzz')
 $trigger
}
$settings=New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 2)
$registration=@{TaskName=$name;TaskPath='\';Description='MarketBrain 14-day Marketaux Free coverage pilot';Action=$action;Trigger=$triggers;Settings=$settings;Force=$true}
Write-Host '[50%] Registering limited scheduled polls and starting the first check.'
if($RunWhileSignedOut){
 $password=Read-Host "Windows password for $user (hidden)" -AsSecureString
 try{$null=Register-ScheduledTask @registration -User $user -Password ([Net.NetworkCredential]::new('',$password).Password) -RunLevel Limited}finally{$password.Dispose()}
}else{
 $principal=New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
 $null=Register-ScheduledTask @registration -Principal $principal
}
$reportPath=Join-Path $root 'latest.json'
$before=if(Test-Path -LiteralPath $reportPath){(Get-Item -LiteralPath $reportPath).LastWriteTimeUtc.Ticks}else{0}
Start-ScheduledTask -TaskName $name -TaskPath '\'
$timer=[Diagnostics.Stopwatch]::StartNew()
do{
 Start-Sleep -Seconds 2
 Write-Progress -Activity 'Marketaux setup' -Status 'Waiting for scheduled collector report' -PercentComplete 75
 if((Test-Path -LiteralPath $reportPath) -and (Get-Item -LiteralPath $reportPath).LastWriteTimeUtc.Ticks -gt $before){
  $report=Get-Content -LiteralPath $reportPath -Raw|ConvertFrom-Json
  if($report.status -notin 'COLLECTED','RECENT_POLL','BUDGET_REACHED'){throw "MARKETAUX_SETUP_$($report.status)"}
  Write-Progress -Activity 'Marketaux setup' -Completed
  Write-Host "[100%] MARKETAUX_SCHEDULE_VERIFIED | $($report.status) | daily report: $root\day-$($report.day).json"
  return
 }
}while($timer.Elapsed.TotalSeconds -lt 75)
$code=(Get-ScheduledTaskInfo -TaskName $name -TaskPath '\').LastTaskResult
throw "MARKETAUX_SETUP_NO_REPORT (Task Scheduler result $code)"
