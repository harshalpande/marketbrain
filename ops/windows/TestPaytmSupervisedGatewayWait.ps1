#requires -Version 7.2
$ErrorActionPreference='Stop'
. "$PSScriptRoot/PaytmSupervisedGatewayStartup.ps1"
$source=[IO.File]::ReadAllText("$PSScriptRoot/StartPaytmSupervisedLogin.ps1")
$start=$source.IndexOf(' $startupLimit=')
$end=$source.IndexOf(' $report.gatewayStartup.ready=$true',$start)
$body=$source.Substring($start,$end-$start).Replace('[Diagnostics.Stopwatch]::StartNew()','$fakeClock')
$waitLoop=[scriptblock]::Create($body)
$previous='a'*32
$task=@{Actions=@(@{Arguments='fixture-runner'})}
$gatewayWork='fixture'
& {
 $dir=New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N')))
 $lockPath=Join-Path $dir.FullName 'instance.lock'
 $statusPath=Join-Path $dir.FullName 'status.json'
 function Get-CimInstance {if($workerPresent){@{CommandLine='powershell fixture-runner'}}}
 try{
  . "$PSScriptRoot/PaytmGatewayAccount.ps1"
  . "$PSScriptRoot/PaytmSupervisorHost.ps1"
  . "$PSScriptRoot/PaytmGatewayFailureEvidence.ps1"
  $startupFile=Join-Path $dir.FullName 'startup-failure.json'
  $blockedFile=Join-Path $dir.FullName 'blocked.json'
  [IO.File]::WriteAllText($startupFile,'{"stage":"OBSERVATION_LOOP","failure":"HOST_SIGNING_FAILED","agentProbe":{"classification":"TIMEOUT"},"private":"DO_NOT_COPY"}')
  [IO.File]::WriteAllText($blockedFile,'{"failure":"HOST_SIGNING_FAILED"}')
  [IO.File]::WriteAllText($statusPath,'{"phase":"BLOCKED"}')
  $capture=@{}
  if(!(Copy-SupervisedFailureEvidence $dir.FullName $capture) -or $capture.gatewayTrace -notcontains '0_0_STARTUP_FAILURE_AGENT_RESULT_TIMEOUT' -or ($capture.gatewayTrace -join ',').Contains('DO_NOT_COPY')){throw 'Saved cause capture failed'}
  [IO.File]::Delete($startupFile)
  if(Copy-SupervisedFailureEvidence $dir.FullName $capture){throw 'Missing causal record accepted'}
  [IO.File]::Delete($blockedFile)
  [IO.File]::WriteAllText($lockPath,'')
  [IO.File]::WriteAllText($statusPath,(@{instanceId=$previous}|ConvertTo-Json))
  $workerPresent=$false
  if(!(Test-SupervisedGatewayRetryBaseline $dir.FullName $previous 'fixture-runner')){throw 'Clean baseline rejected'}
  [IO.File]::SetAttributes($lockPath,'ReadOnly')
  try{
   if(!(Test-SupervisedGatewayRetryBaseline $dir.FullName $previous 'fixture-runner')){throw 'Read-only exclusive probe failed'}
  }finally{[IO.File]::SetAttributes($lockPath,'Normal')}
  $workerPresent=$true
  if(Test-SupervisedGatewayRetryBaseline $dir.FullName $previous 'fixture-runner'){throw 'Live worker accepted'}
  $workerPresent=$false
  if(Test-SupervisedGatewayRetryBaseline $dir.FullName ('b'*32) 'fixture-runner'){throw 'Changed instance accepted'}
  $held=[IO.File]::Open($lockPath,'Open','ReadWrite','None')
  try{
   $accepted=$false
   $observation=@{}
   $accepted=Test-SupervisedGatewayRetryBaseline $dir.FullName $previous 'fixture-runner' $observation
   if($accepted -or $observation.reason -notmatch '^LOCK_HRESULT_'){throw 'Held lock reason missing'}
  }finally{$held.Dispose()}
  [IO.File]::WriteAllText((Join-Path $dir.FullName 'blocked.json'),'{}')
  if(Test-SupervisedGatewayRetryBaseline $dir.FullName $previous 'fixture-runner'){throw 'Blocked instance accepted'}
 }finally{
  foreach($name in 'instance.lock','status.json','blocked.json','startup-failure.json'){[IO.File]::Delete((Join-Path $dir.FullName $name))}
  [IO.Directory]::Delete($dir.FullName)
 }
}
function Enable-ScheduledTask {}
function Copy-SupervisedFailureEvidence {return $true}
function Start-ScheduledTask {$script:starts++;$fakeClock.Elapsed.TotalSeconds=0}
function Stop-SupervisedGateway {$scenario -ne 'stopfailed'}
function Test-SupervisedGatewayRetryBaseline($Work,$Previous,$ActionArguments,$Observation){$Observation.reason=if($scenario -eq 'baselinefailed'){'WORKER_STILL_PRESENT'}else{'BASELINE_VERIFIED'};$scenario -ne 'baselinefailed'}
function Get-ScheduledTask {@{State='Running'}}
function Get-ScheduledTaskInfo {@{LastTaskResult=267009}}
function Save-SupervisedReport {}
function Start-Sleep {$fakeClock.Elapsed.TotalSeconds+=5}
function Get-Process {
 $cpu=switch($scenario){
  'cold' {$fakeClock.Elapsed.TotalSeconds}
  'cap' {$fakeClock.Elapsed.TotalSeconds}
  'stalled' {[Math]::Min(95,$fakeClock.Elapsed.TotalSeconds)}
  default {0}
 }
 [pscustomobject]@{Id=55;Modules=@();TotalProcessorTime=[timespan]::FromMilliseconds($cpu)}
}
function Get-CimInstance {
 if($scenario -in 'retry','twice','stopfailed','baselinefailed'){return [pscustomobject]@{Name='powershell.exe';CommandLine='powershell fixture-runner';ProcessId=55}}
 @([pscustomobject]@{Name='powershell.exe';CommandLine='powershell fixture-runner';ProcessId=55},
   [pscustomobject]@{Name='ssh-add.exe';ParentProcessId=55})
}
function Get-Content {
 $fresh=(($scenario -in 'slow','blocked','unsafe' -or ($scenario -eq 'retry' -and $starts -eq 2)) -and $fakeClock.Elapsed.TotalSeconds -ge 75) -or ($scenario -eq 'cold' -and $fakeClock.Elapsed.TotalSeconds -ge 150)
 @{instanceId=if($fresh){'b'*32}else{$previous};sequence=389;phase=if($fresh -and $scenario -eq 'blocked'){'BLOCKED'}else{'TRANSPORT_READY'};
   brokerReady=$false;ordersEnabled=($scenario -eq 'unsafe')}|ConvertTo-Json
}
foreach($scenario in 'slow','stale','blocked','unsafe','retry','twice','stopfailed','baselinefailed','cold','stalled','cap'){
 $script:starts=0
 $fakeClock=@{Elapsed=@{TotalSeconds=0}}
 $report=@{}
 $failure=''
 try{& $waitLoop}catch{$failure=$_.Exception.Message}
 $expected=@{slow='';stale='SUPERVISED_NO_HEARTBEAT_DURING_SIGNING';blocked='SUPERVISED_GATEWAY_BLOCKED';unsafe='SUPERVISED_FRESH_GATEWAY_TRANSPORT_TIMEOUT';retry='';twice='SUPERVISED_NO_HEARTBEAT_HOST_OBSERVED';stopfailed='SUPERVISED_GATEWAY_RETRY_STOP_FAILED';baselinefailed='SUPERVISED_RETRY_WORKER_STILL_PRESENT'}
 $expected.cold='';$expected.stalled=$expected.stale;$expected.cap=$expected.stale
 if($failure -cne $expected[$scenario]){throw "Unexpected $scenario outcome: $failure"}
 if($scenario -eq 'twice' -and ($report.gatewayTrace -notcontains '1_0_START_REQUEST' -or $report.gatewayTrace -notcontains '2_0_START_REQUEST')){throw 'Lost attempt trace'}
 if($starts -ne $(if($scenario -in 'retry','twice'){2}else{1})){throw 'Unexpected start count'}
 $seconds=switch($scenario){cold{150} stalled{180} cap{300} default{if($scenario -in 'slow','blocked','retry'){75}else{120}}}
 if($scenario -ne 'baselinefailed' -and $fakeClock.Elapsed.TotalSeconds -ne $seconds){throw "Unexpected startup wait in $scenario"}
}
Write-Host 'PASS: delayed readiness, stale heartbeat, blocked instance and unsafe ready state.'
