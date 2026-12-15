#Requires -Version 7.2
$ErrorActionPreference='Stop'
. "$PSScriptRoot/PaytmSupervisedGatewayStartup.ps1"
function Start-Sleep {}
function Test-Path {return $scenario -eq 'blocked'}
function Get-ScheduledTask {return @{State=if($scenario -eq 'stopped'){'Ready'}else{'Running'}}}
function Get-NetTCPConnection {return @{LocalAddress='127.0.0.1';OwningProcess=if($scenario -eq 'wrongOwner'){99}else{55}}}
function Read-PaytmHostJson {
 $script:reads++
 if($reads -gt 5){throw 'FIXTURE_UNEXPECTED_POLL'}
 $id=if($scenario -eq 'replaced' -and $reads -gt 1){'b'*32}else{'a'*32}
 $health=if($reads -eq 1 -or ($scenario -eq 'stale' -and $reads -eq 2)){90}else{100+$reads}
 return @{instanceId=$id;installationId='ea8b91471cf048aa97a0f6b939b355c7';phase='TRANSPORT_READY';
  brokerReady=$false;ordersEnabled=$false;childProcessId=55;denialsVerified=$true;sequence=$reads;elapsedSeconds=100+$reads;
  transportState=@{lastHealthSeconds=$health}}
}
foreach($scenario in 'healthy','stale','replaced','wrongOwner','blocked','stopped'){
 $script:reads=0
 $errorCode=''
 try{Wait-SupervisedPersistentRoute $PSScriptRoot fixture}catch{$errorCode=$_.Exception.Message}
 $expected=switch($scenario){wrongOwner{'SUPERVISED_PERSISTENT_LISTENER_CHANGED'} blocked{'SUPERVISED_GATEWAY_BLOCKED'} stopped{'SUPERVISED_PERSISTENT_TASK_STOPPED'} default{''}}
 if($errorCode -cne $expected){throw "Unexpected $scenario result: $errorCode"}
 if($scenario -in 'stale','replaced' -and $reads -ne 3){throw 'Previously observed route accepted'}
}
Write-Host 'PASS: fresh route, stale route, changed instance, listener ownership, blocked and stopped supervisor.'
