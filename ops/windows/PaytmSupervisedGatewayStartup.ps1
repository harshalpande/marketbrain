function Get-SupervisedGatewayStartupDecision($Status,[string]$Previous,[string]$TaskState) {
 if($Status.instanceId -cnotmatch '^[a-f0-9]{32}$' -or $Status.instanceId -ceq $Previous){return 'PREVIOUS'}
 if($Status.phase -ceq 'BLOCKED'){return 'BLOCKED'}
 if($TaskState -ceq 'Running' -and $Status.phase -ceq 'TRANSPORT_READY' -and
    $Status.ordersEnabled -is [bool] -and !$Status.ordersEnabled -and
    $Status.brokerReady -is [bool] -and !$Status.brokerReady){return 'READY'}
 return 'STARTING'
}

function Get-SupervisedPreHeartbeatFailure([string]$ActionArguments) {
 try{
  $processes=@(Get-CimInstance Win32_Process -Filter "SessionId=0 AND (Name='powershell.exe' OR Name='ssh-add.exe' OR Name='ssh.exe' OR Name='curl.exe')" -Property Name,ProcessId,ParentProcessId,CommandLine -OperationTimeoutSec 3 -ErrorAction Stop)
  $workers=@($processes|Where-Object {$_.Name -ieq 'powershell.exe' -and $_.CommandLine -and $_.CommandLine.TrimEnd().EndsWith($ActionArguments,[StringComparison]::Ordinal)})
  if($workers.Count -eq 0){return 'SUPERVISED_NO_HEARTBEAT_NO_HOST_OBSERVED'}
  if($workers.Count -eq 1){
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
