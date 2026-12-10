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
function Enable-ScheduledTask {}
function Start-ScheduledTask {}
function Get-ScheduledTask {@{State='Running'}}
function Get-ScheduledTaskInfo {@{LastTaskResult=267009}}
function Save-SupervisedReport {}
function Start-Sleep {$fakeClock.Elapsed.TotalSeconds+=5}
function Get-CimInstance {
 @([pscustomobject]@{Name='powershell.exe';CommandLine='powershell fixture-runner';ProcessId=55},
   [pscustomobject]@{Name='ssh-add.exe';ParentProcessId=55})
}
function Get-Content {
 $fresh=$scenario -ne 'stale' -and $fakeClock.Elapsed.TotalSeconds -ge 75
 @{instanceId=if($fresh){'b'*32}else{$previous};sequence=389;phase=if($fresh -and $scenario -eq 'blocked'){'BLOCKED'}else{'TRANSPORT_READY'};
   brokerReady=$false;ordersEnabled=($scenario -eq 'unsafe')}|ConvertTo-Json
}
foreach($scenario in 'slow','stale','blocked','unsafe'){
 $fakeClock=@{Elapsed=@{TotalSeconds=0}}
 $report=@{}
 $failure=''
 try{& $waitLoop}catch{$failure=$_.Exception.Message}
 $expected=@{slow='';stale='SUPERVISED_NO_HEARTBEAT_DURING_SIGNING';blocked='SUPERVISED_GATEWAY_BLOCKED';unsafe='SUPERVISED_FRESH_GATEWAY_TRANSPORT_TIMEOUT'}
 if($failure -cne $expected[$scenario]){throw "Unexpected $scenario outcome: $failure"}
 if($fakeClock.Elapsed.TotalSeconds -ne $(if($scenario -in 'slow','blocked'){75}else{120})){throw 'Unexpected startup wait'}
}
Write-Host 'PASS: delayed readiness, stale heartbeat, blocked instance and unsafe ready state.'
