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

function Wait-SupervisedPersistentRoute([string]$Work,[string]$TaskName){
 $path=Join-Path $Work 'status.json'
 $first=Read-PaytmHostJson $path
 $watch=[Diagnostics.Stopwatch]::StartNew()
 do{
  Start-Sleep -Seconds 2
  if(Test-Path -LiteralPath (Join-Path $Work 'blocked.json')){throw 'SUPERVISED_GATEWAY_BLOCKED'}
  if((Get-ScheduledTask -TaskName $TaskName -TaskPath '\').State -ne 'Running'){throw 'SUPERVISED_PERSISTENT_TASK_STOPPED'}
  $v=Read-PaytmHostJson $path
  if($v.instanceId -cne $first.instanceId){$first=$v;continue}
  if($v.installationId -cne 'ea8b91471cf048aa97a0f6b939b355c7' -or $v.instanceId -cnotmatch '^[a-f0-9]{32}$'){throw 'SUPERVISED_PERSISTENT_IDENTITY_CHANGED'}
  if($v.phase -ceq 'BLOCKED'){throw 'SUPERVISED_GATEWAY_BLOCKED'}
  if((Get-SupervisedGatewayStartupDecision $v '' 'Running') -cne 'READY' -or
     $v.denialsVerified -ne $true -or $v.childProcessId -le 0 -or $v.sequence -le $first.sequence -or
     $null -eq $v.transportState.lastHealthSeconds -or $v.transportState.lastHealthSeconds -le $first.elapsedSeconds){continue}
  $rows=@(Get-NetTCPConnection -State Listen -LocalPort 18889 -ErrorAction Stop)
  if($rows.Count -ne 1 -or $rows[0].LocalAddress -cne '127.0.0.1' -or $rows[0].OwningProcess -ne $v.childProcessId){throw 'SUPERVISED_PERSISTENT_LISTENER_CHANGED'}
  return
 }while($watch.Elapsed.TotalSeconds -lt 60)
 throw 'SUPERVISED_PERSISTENT_ROUTE_NOT_VERIFIED'
}

function Add-SupervisedGatewayTrace($Report,[int]$Attempt,[int]$Seconds,[string]$Reason){
 $entry="${Attempt}_${Seconds}_${Reason}"
 $Report.gatewayTrace=@($Report.gatewayTrace|Where-Object {$_}|Select-Object -Last 39)+@($entry)
}

function Move-SupervisedReviewedAgentMarkers([string]$Work){
 $reviewed=@{'c04ec8b977c04dcbbfc83ac53395db02'=12581;'c664f1f438da44d9b1162e369a3bef3b'=16043}
 $installation='ea8b91471cf048aa97a0f6b939b355c7'
 $lease=[IO.File]::Open((Assert-PaytmAccountPath (Join-Path $Work 'instance.lock')),'Open','Read','None')
 try{
  $instance=(Read-PaytmHostJson (Assert-PaytmAccountPath (Join-Path $Work 'status.json'))).instanceId
  if(!$instance -or !$reviewed.ContainsKey($instance)){throw 'SUPERVISED_AGENT_INCIDENT_CHANGED'}
  $moves=[ordered]@{}
  foreach($name in 'status','startup-failure','blocked'){
   $path=Assert-PaytmAccountPath (Join-Path $Work "$name.json")
   $source=$path
   if($name -ne 'status'){
    $archive=Assert-PaytmAccountPath (Join-Path $Work "$name.$instance.archived.json")
    if([IO.File]::Exists($archive)){
     if([IO.File]::Exists($path)){throw 'SUPERVISED_AGENT_ARCHIVE_CONFLICT'}
     $source=$archive
    }else{$moves[$path]=$archive}
   }
   if(![IO.File]::Exists($source)){throw 'SUPERVISED_AGENT_EVIDENCE_MISSING'}
   $v=Read-PaytmHostJson $source
   if($v.instanceId -cne $instance -or $v.failure -cne 'HOST_AGENT_UNAVAILABLE'){throw 'SUPERVISED_AGENT_INCIDENT_CHANGED'}
   if($name -ne 'blocked' -and ($v.installationId -cne $installation -or $v.ordersEnabled -ne $false -or
      $v.agentProbe.operation -cne 'LIST_IDENTITIES' -or $v.agentProbe.classification -cne 'TIMEOUT' -or
      $v.agentProbe.elapsedMilliseconds -ne $reviewed[$instance])){throw 'SUPERVISED_AGENT_INCIDENT_CHANGED'}
   if($name -eq 'status' -and $v.phase -cne 'BLOCKED'){throw 'SUPERVISED_AGENT_INCIDENT_CHANGED'}
  }
  # Same-directory renames preserve the originals. Move the blocking marker last.
  foreach($path in $moves.Keys){[IO.File]::Move($path,$moves[$path])}
 }finally{$lease.Dispose()}
}

function Copy-SupervisedFailureEvidence([string]$Work,$Report){
 $complete=$true
 foreach($name in 'startup-failure','blocked','status'){
  $file=Get-PaytmWorkerEvidenceFile (Join-Path $Work "$name.json")
  $prefix=$name.Replace('-','_').ToUpperInvariant()
  if(!$file.readSucceeded){
   $reason=if($file.errorType){$file.errorType.ToUpperInvariant()}else{'MISSING'}
   Add-SupervisedGatewayTrace $Report 0 0 ("${prefix}_"+$reason)
   $complete=$false
   continue
  }
  $v=$file.value
  if($name -eq 'startup-failure' -and (!$v.failure -or $v.failure -eq 'UNRECOGNIZED_VALUE_REDACTED')){$complete=$false}
  $fields=[ordered]@{INSTANCE='instanceId';STAGE='stage';PHASE='phase';FAILURE='failure';LINE='details.line';
   TYPE='details.type';OP='details.nativeOperation';HRESULT='details.hresult';NATIVE='details.nativeErrorCode';
   AGENT_OP='agentProbe.operation';AGENT_RESULT='agentProbe.classification';AGENT_MS='agentProbe.elapsedMilliseconds';
   AGENT_EXIT='agentProbe.exitCode';SSH='lastSshObservation.reason';TLS='lastTlsFailure.nativeErrorCategory'}
  foreach($key in $fields.Keys){
   $field=$v
   foreach($part in $fields[$key].Split('.')){$field=Get-PaytmEvidenceProperty $field $part}
   if($null -eq $field){continue}
   $value=([string]$field).ToUpperInvariant().Replace('-','NEG').Replace('.','_')
   if($value -cmatch '^[A-Z0-9_]{1,95}$'){Add-SupervisedGatewayTrace $Report 0 0 ("${prefix}_${key}_"+$value)}
  }
 }
 return $complete
}
