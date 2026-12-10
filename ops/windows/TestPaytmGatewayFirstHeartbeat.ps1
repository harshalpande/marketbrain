#Requires -Version 7.2
#Requires -RunAsAdministrator
$ErrorActionPreference='Stop'
. "$PSScriptRoot/../automation/SupervisedGatewayObservation.ps1"
. "$PSScriptRoot/../automation/SupervisedGatewayStartupProbe.ps1"
. "$PSScriptRoot/NumericalHistoryEvidence.ps1"
$id=[guid]::NewGuid().ToString('N')
$file="C:\MarketBrainData\Review\gateway-heartbeat-$id.json"
$work='C:\ProgramData\MarketBrainPaytmGateway\supervisor-work-v1'
$summary=[ordered]@{version=1;id=$id;status='STARTING';samples=0;hostSamples=0;agentSamples=0;sshSamples=0;curlSamples=0;listenerSamples=0;freshSamples=0;observationErrors=0;startupFailure='';failure='';cleanup=$false;started=$false}
function Save {Save-NumericalHistoryReport $summary $file -Compact}
Save
Write-Host '[0%] Checking the installed task. Watching its exact PowerShell action for up to 120 seconds.'
try{
 $probe=Invoke-SupervisedGatewayStartupProbe -WaitSeconds 120 -ObserveSample {
  param($sample,$expected)
  $summary.samples++
  if($sample.newInstance){$summary.freshSamples++}
  try{
   $processes=@(Get-CimInstance Win32_Process -Filter "SessionId=0 AND (Name='powershell.exe' OR Name='ssh-add.exe' OR Name='ssh.exe' OR Name='curl.exe')" -Property Name,ProcessId,ParentProcessId,CommandLine -OperationTimeoutSec 3 -ErrorAction Stop)
   $hosts=@($processes|Where-Object {$_.Name -ieq 'powershell.exe' -and $_.CommandLine -and $_.CommandLine.TrimEnd().EndsWith($expected,[StringComparison]::Ordinal)})
   if($hosts.Count -eq 1){
    $summary.hostSamples++
    $children=@($processes|Where-Object ParentProcessId -EQ $hosts[0].ProcessId)
    foreach($pair in @('ssh-add.exe=agentSamples','ssh.exe=sshSamples','curl.exe=curlSamples')){
     $name,$field=$pair.Split('=')
     if(@($children|Where-Object Name -EQ $name).Count){$summary[$field]++}
    }
   }
   if(@([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()|Where-Object Port -EQ 18889).Count){$summary.listenerSamples++}
  }catch{$summary.observationErrors++}
  $percent=[Math]::Min(95,[int](100*$sample.seconds/120))
  Write-Progress -Activity 'First gateway heartbeat' -PercentComplete $percent -Status "$($sample.seconds)s, fresh samples $($summary.freshSamples)"
  if($summary.samples % 5 -eq 1){Write-Host "[$percent%] $($sample.seconds)s; host samples $($summary.hostSamples), fresh samples $($summary.freshSamples)."}
 }
 $summary.started=$probe.started;$summary.cleanup=$probe.cleanupPassed
 $summary.failure=[string]$probe.failure
 $summary.status=if($probe.passed -and $probe.cleanupPassed){'GATEWAY_VERIFIED'}else{'REVIEW_REQUIRED'}
 $failureFile=Join-Path $work 'startup-failure.json'
 if(Test-Path -LiteralPath $failureFile){
  $f=Get-Item -LiteralPath $failureFile
  if($f.Length -le 16384 -and !($f.Attributes -band [IO.FileAttributes]::ReparsePoint)){
   $failure=(Get-Content -LiteralPath $failureFile -Raw|ConvertFrom-Json).failure
   if($failure -cmatch '^(HOST|TRANSPORT|GATEWAY)_[A-Z_]{1,80}$'){$summary.startupFailure=$failure}
  }
 }
}catch{$summary.status='REVIEW_REQUIRED';if(!$summary.failure){$summary.failure='DIAGNOSTIC_ERROR'}}
finally{Save;Write-Progress -Activity 'First gateway heartbeat' -Completed;Write-Host "[100%] $($summary.status). Report saved: $file"}
