function Get-SupervisedGatewayStartupDecision($Status,[string]$Previous,[string]$TaskState) {
 if($Status.instanceId -cnotmatch '^[a-f0-9]{32}$' -or $Status.instanceId -ceq $Previous){return 'PREVIOUS'}
 if($Status.phase -ceq 'BLOCKED'){return 'BLOCKED'}
 if($TaskState -ceq 'Running' -and $Status.phase -ceq 'TRANSPORT_READY' -and
    $Status.ordersEnabled -is [bool] -and !$Status.ordersEnabled -and
    $Status.brokerReady -is [bool] -and !$Status.brokerReady){return 'READY'}
 return 'STARTING'
}

function Get-SupervisedPreHeartbeatFailure([string]$ActionArguments,[hashtable]$Inspection) {
 try{
  $processes=@(Get-CimInstance Win32_Process -Filter "SessionId=0 AND (Name='powershell.exe' OR Name='ssh-add.exe' OR Name='ssh.exe' OR Name='curl.exe')" -Property Name,ProcessId,ParentProcessId,CommandLine -OperationTimeoutSec 3 -ErrorAction Stop)
  $workers=@($processes|Where-Object {$_.Name -ieq 'powershell.exe' -and $_.CommandLine -and $_.CommandLine.TrimEnd().EndsWith($ActionArguments,[StringComparison]::Ordinal)})
  if($workers.Count -eq 0){return 'SUPERVISED_NO_HEARTBEAT_NO_HOST_OBSERVED'}
  if($workers.Count -eq 1){
   if($null -ne $Inspection){
    try{
     $process=Get-Process -Id $workers[0].ProcessId -ErrorAction Stop
     $names=@($process.Modules|ForEach-Object ModuleName)
     $Inspection.stage=if($names -contains 'transport.dll'){'TRANSPORT_MODULE_LOADED'}elseif($names -contains 'native.dll'){'NATIVE_MODULE_LOADED'}else{'HELPER_MODULES_UNOBSERVED'}
     $Inspection.pid=[int]$process.Id
     $Inspection.cpuMs=[long]$process.TotalProcessorTime.TotalMilliseconds
     $priority=[string]$process.PriorityClass
     if($priority -in 'Idle','BelowNormal','Normal','AboveNormal','High','RealTime'){
      $Inspection.priority=$priority.ToUpperInvariant()
     }
     $Inspection.workingSetMiB=[int]($process.WorkingSet64/1MB)
    }catch{$Inspection.stage='MODULE_QUERY_UNAVAILABLE'}
   }
   $children=@($processes|Where-Object ParentProcessId -EQ $workers[0].ProcessId)
   foreach($pair in 'ssh-add.exe=SIGNING','ssh.exe=SSH','curl.exe=PROXY_CHECK'){
    $name,$stage=$pair.Split('=')
    if($children.Name -contains $name){return "SUPERVISED_NO_HEARTBEAT_DURING_$stage"}
   }
   return 'SUPERVISED_NO_HEARTBEAT_HOST_OBSERVED'
  }
 }catch{}
 return 'SUPERVISED_NO_HEARTBEAT_HOST_UNKNOWN'
}

function Test-SupervisedGatewayRetryBaseline([string]$Work,[string]$Previous,[string]$ActionArguments,[hashtable]$Observation=@{}){
 $step='ACTION'
 try{
  if(!$ActionArguments){$Observation.reason='ACTION_MISSING';return $false}
  foreach($file in 'blocked','startup-failure'){
   $step=$file.Replace('-','_').ToUpperInvariant()
   if(Test-Path -LiteralPath (Join-Path $Work "$file.json") -ErrorAction Stop){$Observation.reason=$step+'_LATCH';return $false}
  }
  $step='STATUS'
  $status=Get-Content -LiteralPath (Join-Path $Work 'status.json') -Raw -ErrorAction Stop|ConvertFrom-Json -ErrorAction Stop
  if($status.instanceId -cne $Previous){$Observation.reason='INSTANCE_CHANGED';return $false}
  $step='PROCESS_QUERY'
  $hosts=@(Get-CimInstance Win32_Process -Filter "SessionId=0 AND Name='powershell.exe'" -Property CommandLine -OperationTimeoutSec 3 -ErrorAction Stop)
  foreach($hostProcess in $hosts){
   if(!$hostProcess.CommandLine){$Observation.reason='PROCESS_IDENTITY_UNREADABLE';return $false}
   if($hostProcess.CommandLine.TrimEnd().EndsWith($ActionArguments,[StringComparison]::Ordinal)){$Observation.reason='WORKER_STILL_PRESENT';return $false}
  }
  $step='LOCK'
  # A read-only exclusive open also conflicts with the worker's exclusive lease.
  $lock=[IO.File]::Open((Join-Path $Work 'instance.lock'),'Open','Read','None')
  $lock.Dispose()
  $Observation.reason='BASELINE_VERIFIED'
  return $true
 }catch{
  $cause=$_.Exception.GetBaseException()
  $Observation.reason=$step+'_HRESULT_'+$cause.HResult.ToString('X8')
  return $false
 }
}

function Add-SupervisedGatewayTrace($Report,[int]$Attempt,[int]$Seconds,[string]$Reason){
 $entry="${Attempt}_${Seconds}_${Reason}"
 $Report.gatewayTrace=@($Report.gatewayTrace|Where-Object {$_}|Select-Object -Last 39)+@($entry)
}
