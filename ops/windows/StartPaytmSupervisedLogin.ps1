#Requires -Version 7.2
#Requires -RunAsAdministrator
[CmdletBinding()]param(
 [switch]$TestQuotes,
 [switch]$GatewayOnly,
 [switch]$UsePersistentGateway,
 [switch]$StopPersistentGateway,
 [switch]$RecoverReviewedAgentTimeout,
 [switch]$ReadGatewayFailure,
 [switch]$RequireFreshQuotes,
 [switch]$TestSessionExpiry,
 [switch]$TestSessionRestart,
 [switch]$TestCallbackReplay,
 [switch]$TestTransportFailure,
 [switch]$BindReviewIdentity,
 [switch]$TelegramPaperPilot,
 [switch]$TestTelegramReview,
 [switch]$ResumeTelegramExpiry,
 [switch]$TestTelegramReplay,
 [ValidatePattern('^[A-Z]{2}[A-Z0-9]{9}[0-9]$')][string]$ExpectedPilotIsin,
 [ValidatePattern('^[A-Z0-9][A-Z0-9&-]{0,29}$')][string]$QuoteSymbol,
 [ValidateRange(1,99999999)][int]$QuoteSecurityId=3456,
 [string]$ClockKeyPath,
 [string]$OutputDirectory='C:\MarketBrainData\Review')
$ErrorActionPreference='Stop'
. "$PSScriptRoot/PaytmClockLogin.ps1"
. "$PSScriptRoot/PaytmGatewayKeyCustody.ps1"
. "$PSScriptRoot/PaytmQuoteMapping.ps1"
. "$PSScriptRoot/PaytmQuoteBatch.ps1"
. "$PSScriptRoot/PaytmAuthenticatedExpiry.ps1"
. "$PSScriptRoot/PaytmAuthenticatedRestart.ps1"
. "$PSScriptRoot/PaytmTransportFailure.ps1"
. "$PSScriptRoot/PaytmSupervisedGatewayStartup.ps1"
. "$PSScriptRoot/PaytmGatewayAccount.ps1"
. "$PSScriptRoot/PaytmSupervisorHost.ps1"
. "$PSScriptRoot/PaytmGatewayFailureEvidence.ps1"
$id=[guid]::NewGuid().ToString('N');$timer=[Diagnostics.Stopwatch]::StartNew()
$null=New-Item -ItemType Directory -Force -Path $OutputDirectory
$path=Join-Path $OutputDirectory "paytm-supervised-login-$id.json"
$report=[ordered]@{version=1;runId=$id;status='REVIEW_REQUIRED';stage='PREPARATION';failure=$null;cleanup=@();elapsedSeconds=0;clockSource='VPS_ANCHORED_MONOTONIC';vpsAccuracyAssumed=$true;windowsClockGate=$false;readAccessVerified=$false;quotesTested=$false;ordersEnabled=$false}
$taskName='MarketBrain-Gateway-Supervisor-v1';$gatewayStarted=$false;$headers=$null;$loginStarted=$false
$persistentVerified=$false;$operationLease=$null
function Save-SupervisedReport {
 $report.elapsedSeconds=$timer.Elapsed.TotalSeconds
 [IO.File]::WriteAllText(($path+'.tmp'),($report|ConvertTo-Json -Depth 6 -Compress))
 [IO.File]::Move(($path+'.tmp'),$path,$true)
}
function Read-LocalSecret([string]$Prompt) { $s=Read-Host $Prompt -AsSecureString;try{[Net.NetworkCredential]::new('',$s).Password}finally{$s.Dispose()} }
function Stop-SupervisedGateway {
 # Final cleanup may follow an already successful fault-test stop.
 $current=Get-ScheduledTask -TaskName $taskName
 if($current.State -ne 'Disabled'){Stop-ScheduledTask -TaskName $taskName;$null=Disable-ScheduledTask -TaskName $taskName}
 $stop=[Diagnostics.Stopwatch]::StartNew()
 do{
  $listeners=@([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()|Where-Object Port -EQ 18889)
  if((Get-ScheduledTask -TaskName $taskName).State -eq 'Disabled' -and -not $listeners.Count){return $true}
  Start-Sleep -Seconds 1
 }while($stop.Elapsed.TotalSeconds -lt 30)
 return $false
}
function Invoke-LocalSupervised([string]$Command,$Body=$null) {
 $p=@{Uri="http://127.0.0.1:8080/api/v1/paytm/supervised/$Command";Method='Post';Headers=$headers;NoProxy=$true;TimeoutSec=40}
 if($Command -eq 'review-quote' -or $Command -like 'pilot-*'){$p.TimeoutSec=60}
 if($null -ne $Body){$p.ContentType='application/json';$p.Body=($Body|ConvertTo-Json -Compress)}
 Invoke-RestMethod @p
}
try {
 Save-SupervisedReport
 $gatewayWork='C:\ProgramData\MarketBrainPaytmGateway\supervisor-work-v1'
 if($ReadGatewayFailure){
  if(@($PSBoundParameters.Keys|Where-Object {$_ -notin 'ReadGatewayFailure','OutputDirectory'}).Count){throw 'SUPERVISED_GATEWAY_ONLY_ARGUMENT_CONFLICT'}
  $report.stage='GATEWAY_FAILURE_EVIDENCE'
  Write-Host '[20%] Reading the saved gateway failure, block marker and status.'
  if(!(Copy-SupervisedFailureEvidence $gatewayWork $report)){throw 'SUPERVISED_FAILURE_EVIDENCE_INCOMPLETE'}
  $report.gatewayTrace|Where-Object {$_ -like '0_0_STARTUP_FAILURE_*'}|ForEach-Object {Write-Host $_.Substring(4)}
  $report.status='GATEWAY_FAILURE_EVIDENCE_CAPTURED'
  return
 }
 $gatewayRoot='C:\ProgramData\MarketBrainPaytmGateway\supervisor-v1'
 $lockPath=Assert-PaytmAccountPath (Join-Path $gatewayRoot 'supervised-operation.lock')
 try{$operationLease=[IO.File]::Open($lockPath,'OpenOrCreate','ReadWrite','None')}catch [IO.IOException]{throw 'SUPERVISED_OPERATION_LOCK_UNAVAILABLE'}
 if($StopPersistentGateway){
  if(@($PSBoundParameters.Keys|Where-Object {$_ -notin 'StopPersistentGateway','OutputDirectory'}).Count){throw 'SUPERVISED_GATEWAY_ONLY_ARGUMENT_CONFLICT'}
  . "$PSScriptRoot/PaytmSupervisorInstallation.ps1"
  $task=Get-ScheduledTask -TaskName $taskName -TaskPath '\'
  Assert-PaytmHostTask $task 'ea8b91471cf048aa97a0f6b939b355c7' ([bool]$task.Settings.Enabled)
  if(!(Stop-SupervisedGateway)){throw 'SUPERVISED_PERSISTENT_STOP_FAILED'}
  $report.stage='GATEWAY';$report.status='GATEWAY_STOPPED_DISABLED';return
 }
 if(!$PSBoundParameters.ContainsKey('UsePersistentGateway') -and !$GatewayOnly -and !$TestTransportFailure -and !$TestSessionExpiry -and !$TestSessionRestart -and !$TestCallbackReplay -and !$TestTelegramReview -and !$ResumeTelegramExpiry -and !$TestTelegramReplay){
  $UsePersistentGateway=$true
 }
 if($UsePersistentGateway -and $TestTransportFailure){throw 'SUPERVISED_PERSISTENT_FAULT_TEST_CONFLICT'}
 if($RecoverReviewedAgentTimeout -and !$GatewayOnly){throw 'SUPERVISED_GATEWAY_ONLY_REQUIRED'}
 if($GatewayOnly -and @($PSBoundParameters.Keys|Where-Object {$_ -notin 'GatewayOnly','UsePersistentGateway','RecoverReviewedAgentTimeout','OutputDirectory'}).Count){throw 'SUPERVISED_GATEWAY_ONLY_ARGUMENT_CONFLICT'}
 if($TelegramPaperPilot){
  $allowed=@('TelegramPaperPilot','BindReviewIdentity','TestQuotes','QuoteSymbol','ExpectedPilotIsin','RequireFreshQuotes','UsePersistentGateway','OutputDirectory','ClockKeyPath')
  if(!$ExpectedPilotIsin -or !$BindReviewIdentity -or @($PSBoundParameters.Keys|Where-Object {$_ -notin $allowed}).Count){throw 'PILOT_ARGUMENT_CONFLICT'}
 }
 if($ExpectedPilotIsin -and (!$BindReviewIdentity -or !$QuoteSymbol)){throw 'SUPERVISED_PILOT_IDENTITY_REQUIRED'}
 if($TestTelegramReplay){if($ResumeTelegramExpiry){throw 'SUPERVISED_EXPIRY_MODE_CONFLICT'};$ResumeTelegramExpiry=$true}
 if($ResumeTelegramExpiry -and ($TestTelegramReview -or $TestQuotes -or $TestCallbackReplay -or $TestSessionRestart -or $TestSessionExpiry -or $TestTransportFailure -or $BindReviewIdentity -or $QuoteSymbol)){throw 'SUPERVISED_EXPIRY_MODE_CONFLICT'}
 if($TestTelegramReview){
  if($TestCallbackReplay -or ($QuoteSymbol -and $QuoteSymbol -cne 'RELIANCE')){throw 'SUPERVISED_TELEGRAM_ARGUMENT_CONFLICT'}
  $TestQuotes=$true;$RequireFreshQuotes=$true;$BindReviewIdentity=$true;$QuoteSymbol='RELIANCE'
  if(Test-Path -LiteralPath 'C:\MarketBrainData\Review\telegram-review.pending'){throw 'SUPERVISED_PREVIOUS_BATCH_RECONCILIATION_REQUIRED'}
 }
 if($BindReviewIdentity -and (-not $TestQuotes -or -not $QuoteSymbol -or -not $RequireFreshQuotes -or $TestTransportFailure -or $TestSessionExpiry -or $TestSessionRestart)){throw 'SUPERVISED_IDENTITY_ARGUMENT_CONFLICT'}
 if($TestTransportFailure -and (-not $TestQuotes -or -not $QuoteSymbol -or $RequireFreshQuotes -or $TestSessionExpiry -or $TestSessionRestart)){throw 'SUPERVISED_TRANSPORT_ARGUMENT_CONFLICT'}
 if($RequireFreshQuotes -and (-not $TestQuotes -or -not $QuoteSymbol)){throw 'SUPERVISED_FRESH_REQUIRES_MAPPED_QUOTES'}
 if($TestSessionExpiry -and (-not $TestQuotes -or -not $QuoteSymbol)){throw 'SUPERVISED_EXPIRY_REQUIRES_MAPPED_QUOTES'}
 if($TestSessionRestart -and ($TestSessionExpiry -or -not $TestQuotes -or -not $QuoteSymbol)){throw 'SUPERVISED_RESTART_REQUIRES_MAPPED_QUOTES_NO_EXPIRY'}
 if($QuoteSymbol){
  if(-not $TestQuotes -or $PSBoundParameters.ContainsKey('QuoteSecurityId')){throw 'SUPERVISED_MAPPING_ARGUMENT_CONFLICT'}
  $report.stage='INSTRUMENT_MAPPING';Save-SupervisedReport
  Write-Host '[5%] Resolving the selected NSE EQ symbol from the public Paytm master (25-second limit).'
  $report.quoteMapping=Get-PaytmQuoteMapping -Symbol $QuoteSymbol
  $QuoteSecurityId=$report.quoteMapping.securityId
  Write-Host "Provider mapping: $QuoteSymbol -> NSE:$QuoteSecurityId`:EQUITY. Local Nifty universe match remains pending."
  Save-SupervisedReport
 }
 if(!$GatewayOnly){
 Write-Host '[10%] Supervised PAPER login. App credentials stay on this laptop; no order operations.'
 $report.stage='APPLICATION';Save-SupervisedReport
 $headers=@{'X-MarketBrain-Paper-Read-Token'=(Read-LocalSecret 'Existing private paper read token');'X-MarketBrain-Paytm-Supervised'='supervised-paper'}
 $initial=Invoke-LocalSupervised 'status'
 if($initial.ordersEnabled -ne $false -or $initial.status -ne 'LOCKED'){throw 'SUPERVISED_EXISTING_SESSION_OR_SCOPE'}
 if($QuoteSymbol){
  $report.stage='LOCAL_UNIVERSE';Save-SupervisedReport
  $report.universeMatch=Invoke-LocalSupervised 'universe-match' @{symbol=$QuoteSymbol}
  Save-SupervisedReport
  if($report.universeMatch.status -ne 'LOCAL_SNAPSHOT_SYMBOL_ISIN_MATCHED' -or $report.universeMatch.snapshotMatched -ne $true -or $report.universeMatch.symbol -cne $QuoteSymbol -or $report.universeMatch.ordersEnabled -ne $false){throw 'SUPERVISED_LOCAL_UNIVERSE_NOT_MATCHED'}
  if($ExpectedPilotIsin -and $report.universeMatch.isin -cne $ExpectedPilotIsin){throw 'SUPERVISED_PILOT_ISIN_CHANGED'}
  Write-Host "Local snapshot match: $QuoteSymbol; snapshot dated $($report.universeMatch.observedOn). Current membership and provider ISIN are not asserted."
 }
 }
 $report.stage='GATEWAY';Save-SupervisedReport
 $collector=Get-ScheduledTask -TaskName 'MarketBrain-Health-Collector-v1' -ErrorAction SilentlyContinue
 if($collector -and ($collector.State -ne 'Disabled')){throw 'SUPERVISED_COLLECTOR_MUST_BE_DISABLED'}
 $task=Get-ScheduledTask -TaskName $taskName -TaskPath '\'
 . "$PSScriptRoot/PaytmSupervisorInstallation.ps1"
 Assert-PaytmHostTask $task 'ea8b91471cf048aa97a0f6b939b355c7' ([bool]$task.Settings.Enabled)
 $reuse=$UsePersistentGateway -and $task.State -eq 'Running'
 if(!$reuse -and $task.State -ne 'Disabled' -and !($UsePersistentGateway -and $task.State -eq 'Ready')){throw 'SUPERVISED_GATEWAY_MUST_BE_STOPPED_DISABLED'}
 if((Get-Content "$gatewayRoot/control.json" -Raw|ConvertFrom-Json).mode -ne 'LOCKED' -or (Get-Content "$gatewayRoot/transport-control.json" -Raw|ConvertFrom-Json).mode -ne 'ENABLED'){throw 'SUPERVISED_GATEWAY_CONTROL'}
 if($RecoverReviewedAgentTimeout -and !$reuse){
  . "$PSScriptRoot/PaytmGatewayScheduledProbe.ps1"
  Assert-PaytmHostTask $task 'ea8b91471cf048aa97a0f6b939b355c7' $false
  $receiptPath=Join-Path $OutputDirectory 'paytm-scheduled-signing-20261215-125405-2325490e5c904675aadea5dcf87d9442.json'
  $proof=Read-PaytmHostJson (Assert-PaytmAccountPath $receiptPath) 65536
  if($proof.runId -cne '2325490e5c904675aadea5dcf87d9442' -or $proof.stage -cne 'COMPLETE' -or
     $proof.status -cne 'SCHEDULED_SIGNING_PASSED_SUPERVISOR_INSTALLATION_PENDING' -or $proof.failure -or $proof.cleanupFailure -or
     $proof.taskRemoved -ne $true -or $proof.taskStarted -ne $true -or $proof.lastTaskResult -ne 0 -or $proof.ordersEnabled -ne $false){throw 'SUPERVISED_SIGNING_PROOF_CHANGED'}
  Assert-PaytmScheduledWorker $proof.worker $proof.runId
  if(@([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()|Where-Object Port -EQ 18889).Count){throw 'SUPERVISED_GATEWAY_LISTENER_PRESENT'}
  Move-SupervisedReviewedAgentMarkers $gatewayWork
  Add-SupervisedGatewayTrace $report 0 0 'REVIEWED_AGENT_TIMEOUT_ARCHIVED'
  Save-SupervisedReport
 }
 if(Test-Path "$gatewayWork/blocked.json"){
  $null=Copy-SupervisedFailureEvidence $gatewayWork $report
  throw 'SUPERVISED_GATEWAY_EXISTING_FAILURE'
 }
 $previous=(Get-Content "$gatewayWork/status.json" -Raw|ConvertFrom-Json).instanceId
 if($previous -cnotmatch '^[a-f0-9]{32}$'){throw 'SUPERVISED_GATEWAY_BASELINE_INVALID'}
 if($reuse){
  $wait=[Diagnostics.Stopwatch]::StartNew()
  $report.gatewayStartup=@{samples=@();ready=$false}
  Add-SupervisedGatewayTrace $report 0 0 'RUNNING_INSTANCE_OBSERVED'
 }else{
 $startupLimit=120
 $sawFresh=$false
 $gatewayStarted=$true
 for($attempt=1;$attempt -le 2;$attempt++){
 Add-SupervisedGatewayTrace $report $attempt 0 'START_REQUEST'
 $nextInspection=0
 $deadline=$startupLimit
 $lastCpu=$null
 $lastPid=0
 $lastAdvance=-1000
 $null=Enable-ScheduledTask -TaskName $taskName
 Start-ScheduledTask -TaskName $taskName
 $wait=[Diagnostics.Stopwatch]::StartNew();$ready=$false
 $report.gatewayStartup=@{samples=@();ready=$false}
 do {
  Start-Sleep -Seconds 1
  $v=Get-Content "$gatewayWork/status.json" -Raw|ConvertFrom-Json
  $taskState=[string](Get-ScheduledTask -TaskName $taskName).State
  $taskResult=[long](Get-ScheduledTaskInfo -TaskName $taskName).LastTaskResult
  $phase=if([string]$v.phase -cmatch '^[A-Z_]{1,60}$'){[string]$v.phase}else{'INVALID'}
  $report.gatewayStartup.samples=@($report.gatewayStartup.samples|Select-Object -Last 19)+@(@{seconds=[math]::Round($wait.Elapsed.TotalSeconds,2);newInstance=($v.instanceId -ne $previous);phase=$phase;sequence=[long]$v.sequence;taskState=$taskState;taskResult=$taskResult})
  Save-SupervisedReport
  $decision=Get-SupervisedGatewayStartupDecision $v $previous $taskState
  if($decision -ceq 'PREVIOUS' -and $wait.Elapsed.TotalSeconds -ge $nextInspection){
   $inspection=@{}
   $observed=Get-SupervisedPreHeartbeatFailure $task.Actions[0].Arguments $inspection
   if($inspection.pid -and $null -ne $inspection.cpuMs){
    if($lastPid -eq $inspection.pid -and $inspection.cpuMs -gt $lastCpu){$lastAdvance=$wait.Elapsed.TotalSeconds}
    if($lastPid -ne $inspection.pid){$lastAdvance=-1000}
    $lastCpu=$inspection.cpuMs
    $lastPid=$inspection.pid
   }
   $detail=($observed,$inspection.stage,$inspection.pid,$inspection.cpuMs|Where-Object {$null -ne $_}) -join '_'
   Add-SupervisedGatewayTrace $report $attempt $wait.Elapsed.TotalSeconds $detail
   if($inspection.priority){
    Add-SupervisedGatewayTrace $report $attempt $wait.Elapsed.TotalSeconds ("PRIORITY_{0}_WORKING_SET_MIB_{1}" -f $inspection.priority,$inspection.workingSetMiB)
   }
   $nextInspection=$wait.Elapsed.TotalSeconds+15
  }
  if($decision -ne 'PREVIOUS'){$sawFresh=$true}
  if($decision -ceq 'BLOCKED'){
   $null=Copy-SupervisedFailureEvidence $gatewayWork $report
   throw 'SUPERVISED_GATEWAY_BLOCKED'
  }
  if($decision -ceq 'READY'){$ready=$true;break}
  if($decision -ceq 'PREVIOUS' -and $taskState -eq 'Running' -and $wait.Elapsed.TotalSeconds -ge $deadline -and
     $wait.Elapsed.TotalSeconds-$lastAdvance -le 60 -and $deadline -lt 300){
   $deadline=[Math]::Min(300,$deadline+60)
   Add-SupervisedGatewayTrace $report $attempt $wait.Elapsed.TotalSeconds 'COLD_START_EXTENSION'
   Write-Host "[20%] The gateway worker is using CPU. Keeping this instance until the next check (limit $deadline seconds)."
  }
  Write-Progress -Activity 'Supervised Paytm login' -PercentComplete 20 -Status "Starting gateway: $([int]$wait.Elapsed.TotalSeconds)/$deadline seconds"
 }while($wait.Elapsed.TotalSeconds -lt $deadline)
 if($ready){break}
  if($sawFresh){throw 'SUPERVISED_FRESH_GATEWAY_TRANSPORT_TIMEOUT'}
  $reason=Get-SupervisedPreHeartbeatFailure $task.Actions[0].Arguments
  Add-SupervisedGatewayTrace $report $attempt $wait.Elapsed.TotalSeconds $reason
  if($UsePersistentGateway -or $reason -cne 'SUPERVISED_NO_HEARTBEAT_HOST_OBSERVED' -or $attempt -ne 1){throw $reason}
  $report.applicationState='GATEWAY_FIRST_HOST_NO_HEARTBEAT';Save-SupervisedReport
  if(!(Stop-SupervisedGateway)){throw 'SUPERVISED_GATEWAY_RETRY_STOP_FAILED'}
  Add-SupervisedGatewayTrace $report $attempt $wait.Elapsed.TotalSeconds 'STOP_VERIFIED'
  $baselineOK=$false
  $observation=@{}
  for($i=0;$i -lt 5 -and !$baselineOK;$i++){
   $baselineOK=Test-SupervisedGatewayRetryBaseline $gatewayWork $previous $task.Actions[0].Arguments $observation
   Add-SupervisedGatewayTrace $report $attempt $wait.Elapsed.TotalSeconds $observation.reason
   Save-SupervisedReport
   if(!$baselineOK){Start-Sleep -Seconds 1}
  }
  if(!$baselineOK){throw ('SUPERVISED_RETRY_'+$observation.reason)}
  Write-Host 'No fresh gateway heartbeat. The first worker is now stopped. Retrying once.'
  $report.applicationState='GATEWAY_SECOND_START_AFTER_VERIFIED_STOP';Save-SupervisedReport
 }
 } # cold startup
 if($UsePersistentGateway){
  try{Wait-SupervisedPersistentRoute $gatewayWork $taskName}catch{
   if(Test-Path -LiteralPath (Join-Path $gatewayWork 'blocked.json')){$null=Copy-SupervisedFailureEvidence $gatewayWork $report}
   throw
  }
  Add-SupervisedGatewayTrace $report 0 0 'FRESH_PROXY_TLS_HEALTH_AND_LISTENER_VERIFIED'
  $persistentVerified=$true
 }
 $report.gatewayStartup.ready=$true;Save-SupervisedReport
 if($GatewayOnly){
  $report.status='GATEWAY_HEARTBEAT_VERIFIED'
 }else{
 Write-Host '[35%] Enter app credentials locally, then read VPS time over pinned SSH.'
 $apiKey=Read-LocalSecret 'Paytm developer app API key'
 $apiSecret=Read-LocalSecret 'Paytm developer app API secret'
 if(-not $ClockKeyPath){$ClockKeyPath=(Read-Host 'Full path to encrypted OpenSSH CLOCK key (not gateway key)').Trim().Trim('"').Trim("'")}
 if(-not (Test-Path -LiteralPath $ClockKeyPath -PathType Leaf)){throw 'SUPERVISED_CLOCK_KEY_NOT_FOUND'}
 $pins=ConvertFrom-PaytmHostPublicKey ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'paytm-vps-host-rsa.pub')).Trim())
 $known=Join-Path $OutputDirectory "supervised-known-host-$id.txt"
 [IO.File]::WriteAllText($known,$pins.knownHost)
 $report.stage='VPS_TIME';Save-SupervisedReport
 $nonce=[guid]::NewGuid().ToString('N')
 $args=Get-ClockLoginSshArguments $known $ClockKeyPath
 Write-Host 'Enter the CLOCK KEY passphrase if SSH requests it. No Windows time comparison is performed.'
 $reply=Invoke-ClockLoginNative "$env:WINDIR/System32/OpenSSH/ssh.exe" ($args+@("marketbrain-clock $nonce")) 180 -TimeReply
 $clock=Assert-ClockLoginReply $reply $nonce $true
 $report.vpsNtpReported=$clock.ntpSynchronized
 # User accepts VPS accuracy for this supervised prototype. NTP flag is recorded, not a gate.
 $report.stage='LOGIN';Save-SupervisedReport
 $loginStarted=$true
 $handoffMs=$reply.sinceReply.ElapsedMilliseconds
 Write-Host "Applying $handoffMs ms of measured time since receiving the VPS timestamp."
 $report.clockHandoffMilliseconds=$handoffMs
 $loginBody=@{apiKey=$apiKey;apiSecret=$apiSecret;vpsEpochMilliseconds=($clock.epochMilliseconds+$handoffMs);verifyCallbackReplay=[bool]$TestCallbackReplay}
 if($TelegramPaperPilot){$loginBody.paperPilot=@{run=$id;symbol=$QuoteSymbol;isin=$ExpectedPilotIsin;securityId=$QuoteSecurityId}}
 try{$start=Invoke-LocalSupervised 'start' $loginBody}finally{$loginBody.Clear()}
 $apiKey=$null;$apiSecret=$null
 if($start.browserUrl -cnotmatch '^http://127\.0\.0\.1:8080/paytm/supervised/browser\?code=[A-Za-z0-9_-]{43}$'){throw 'SUPERVISED_BROWSER_URL_REJECTED'}
 Start-Process $start.browserUrl
 Write-Host '[60%] Complete Paytm login/OTP in the browser on THIS laptop. Waiting up to 10 minutes.'
 $wait.Restart()
 do {
  Start-Sleep -Seconds 2
  $state=Invoke-LocalSupervised 'status'
  $report.applicationState=[string]$state.status
  $report.providerFailure=[string]$state.failure
  Save-SupervisedReport
  Write-Progress -Activity 'Supervised Paytm login' -PercentComplete 60 -Status "$($state.status): $([int]$wait.Elapsed.TotalSeconds)/600 seconds"
  if($state.readAccessVerified -eq $true){$report.readAccessVerified=$true;break}
  if($state.status -eq 'LOCKED'){$report.providerFailure=[string]$state.failure;throw 'SUPERVISED_PROVIDER_OR_SESSION_FAILURE'}
 }while($wait.Elapsed.TotalSeconds -lt 600)
 if(-not $report.readAccessVerified){throw 'SUPERVISED_LOGIN_TIMEOUT'}
 if($TestCallbackReplay){
  $v=$state.callbackReplay
  if($v.requested -ne $true -or $v.verified -ne $true -or $v.exchangeAttempts -ne 1){throw 'SUPERVISED_REPLAY_VERIFICATION_FAILED'}
  $report.callbackReplay=@{requested=$true;verified=$true;exchangeAttempts=1};Save-SupervisedReport
  Write-Host '[70%] Same callback rejected on repeated handler consumption; exactly one token exchange attempted.'
 }
 $report.status='SUPERVISED_LOGIN_READ_PASSED_QUOTES_PENDING'
 if($TelegramPaperPilot){
  $report.stage='SINGLE_SHARE_PAPER'
  $terms=@{run=$id;symbol=$QuoteSymbol;isin=$ExpectedPilotIsin;securityId=$QuoteSecurityId}
  $report.pilotReceipts=@()
  $action='begin'
  $watch=[Diagnostics.Stopwatch]::StartNew()
  $lastPhase=''
  do {
   try {$result=Invoke-LocalSupervised "pilot-$action" $terms}
   catch {
    # Same run and action: server returns the saved phase after a lost response.
    Start-Sleep -Seconds 2
    $result=Invoke-LocalSupervised "pilot-$action" $terms
   }
   if($result.run -cne $id -or $result.ordersEnabled -ne $false){throw 'PILOT_UNEXPECTED_RESPONSE'}
   if($result.phase -cne $lastPhase){
    if($result.observedEpochMilliseconds -gt 0){$report.quotesTested=$true}
    $report.pilotReceipts+= $result
    Save-SupervisedReport
    Write-Host "[85%] Paper pilot: $($result.phase) | holding $($result.holding) | simulated buy/sell paise $($result.buyPaise)/$($result.sellPaise)"
    $lastPhase=$result.phase
   }
   Write-Progress -Activity 'One-share Telegram paper rehearsal' -Status "$lastPhase, $([int]$watch.Elapsed.TotalSeconds)s" -PercentComplete 85
   if($result.phase -ceq 'RECONCILED'){break}
   if($result.phase -ceq 'BOUGHT'){$action='sell';continue}
   if($result.phase -cnotin 'BUY_PENDING','SELL_PENDING'){throw "PILOT_$lastPhase"}
   $action='poll'
   Start-Sleep -Seconds 2
  }while($watch.Elapsed.TotalSeconds -lt 260)
  if($lastPhase -cne 'RECONCILED' -or $result.holding -ne 0 -or $result.feesPaise -ne 4 -or $result.cashChangePaise -ne ($result.sellPaise-$result.buyPaise-4)){throw 'PILOT_RECONCILIATION_INCOMPLETE'}
  $report.status='SINGLE_SHARE_TELEGRAM_PAPER_RECONCILED'
 }elseif($TestQuotes){
  $report.stage='QUOTES';$report.quoteSamples=@();Save-SupervisedReport
  $sampleCount=if($TestTransportFailure){2}else{3}
  Write-Host "[80%] Reading $sampleCount NSE EQUITY quote samples, five seconds apart. Diagnostic only; current membership remains unverified."
  for($sample=1;$sample -le $sampleCount;$sample++){
   if($sample -gt 1){Start-Sleep -Seconds 5}
   if($BindReviewIdentity){
    Write-Host "  Resolving server identity and quote $sample (up to 60 seconds)."
    $bound=Invoke-LocalSupervised 'review-quote' @{symbol=$QuoteSymbol}
    if($sample -gt 1 -and $bound.identity -and $report.identityBinding.identity){
     foreach($field in @('symbol','securityId','instrumentId','isin','snapshotId','snapshotDate','providerSha256','constituentSha256')){
      if([string]$bound.identity.$field -cne [string]$report.identityBinding.identity.$field){throw 'SUPERVISED_IDENTITY_CHANGED_DURING_BATCH'}
     }
    }
    $report.identityBinding=$bound;Save-SupervisedReport
    if($ExpectedPilotIsin -and $bound.identity.isin -cne $ExpectedPilotIsin){throw 'SUPERVISED_PILOT_ISIN_UNCONFIRMED'}
    if($bound.status -ne 'IDENTITY_BOUND_FRESH_QUOTE' -or $bound.reviewEligible -ne $true -or $bound.ordersEnabled -ne $false -or $bound.identity.symbol -cne $QuoteSymbol -or $bound.identity.securityId -ne $QuoteSecurityId){
     if($bound.quote){$report.quoteSamples+=$bound.quote;$report.quotesTested=$true;Save-SupervisedReport}
     throw 'SUPERVISED_IDENTITY_QUOTE_NOT_ELIGIBLE'
    }
    $quote=$bound.quote
   }else{$quote=Invoke-LocalSupervised 'quote' @{securityId=$QuoteSecurityId}}
   if($quote.ordersEnabled -ne $false -or $quote.status -cnotmatch '^[A-Z0-9_]{1,100}$'){throw 'SUPERVISED_QUOTE_RESPONSE_INVALID'}
   $report.quoteSamples+= $quote;$report.quotesTested=$true;Save-SupervisedReport
   Write-Host "  Quote $sample/${sampleCount}: $($quote.status)"
   Write-Progress -Activity 'Supervised Paytm login' -PercentComplete (80+5*$sample) -Status "Quote $sample/${sampleCount}: $($quote.status)"
   if($quote.status -notin @('FRESH_QUOTE_OBSERVED','STALE_QUOTE','NO_QUOTE')){throw 'SUPERVISED_QUOTE_REVIEW_REQUIRED'}
  }
  $fresh=@($report.quoteSamples|Where-Object fresh -EQ $true).Count
  if(-not $TestTransportFailure){$report.quoteBatch=Get-PaytmQuoteBatchAssessment -Samples $report.quoteSamples -SecurityId $QuoteSecurityId -RequireFresh:$RequireFreshQuotes}
  Save-SupervisedReport
  if($RequireFreshQuotes -and -not $report.quoteBatch.passed){throw 'SUPERVISED_FRESH_QUOTES_NOT_OBSERVED'}
  $report.status=if($fresh -eq 3 -and $BindReviewIdentity){'SUPERVISED_IDENTITY_BOUND_FRESH_QUOTES_PASSED'}elseif($fresh -eq 3){'SUPERVISED_QUOTE_READ_PASSED_MAPPING_PENDING'}else{'SUPERVISED_QUOTE_CAPTURED_FRESHNESS_PENDING'}
 }
 if($TestTelegramReview){
  $report.stage='TELEGRAM_REVIEW';$report.status='TELEGRAM_REVIEW_IN_PROGRESS';Save-SupervisedReport
  & "$PSScriptRoot/InvokePaperTelegramBatch.ps1" -BatchId $id -Report $report -Checkpoint {Save-SupervisedReport}
  $report.status='SUPERVISED_TELEGRAM_THREE_RECEIPTS_VERIFIED';Save-SupervisedReport
 }
 if($ResumeTelegramExpiry){
  $report.stage='TELEGRAM_REVIEW';$report.status='TELEGRAM_EXPIRY_RECOVERY_IN_PROGRESS'
  $report.recoveryBatchId='d842f865078146839d9206da1a15f76d';Save-SupervisedReport
  & "$PSScriptRoot/InvokePaperTelegramBatch.ps1" -BatchId $report.recoveryBatchId -Report $report -Checkpoint {Save-SupervisedReport} -ResumeExpiry -Replay:$TestTelegramReplay
  $report.status=if($TestTelegramReplay){'SUPERVISED_TELEGRAM_REPLAY_VERIFIED'}else{'SUPERVISED_TELEGRAM_EXPIRY_RECOVERY_VERIFIED'};Save-SupervisedReport
 }
 if($TestTransportFailure){
  $report.stage='TRANSPORT_FAILURE';Save-SupervisedReport
  Write-Host '[95%] Stopping the gateway deliberately; checking transport failure, session lock and subsequent read denial.'
  $result=Test-PaytmTransportFailure -SecurityId $QuoteSecurityId -Request {param($command,$body) Invoke-LocalSupervised $command $body} -StopGateway {Stop-SupervisedGateway} -Checkpoint {param($progress) $report.transportFailure=$progress;Save-SupervisedReport}
  if(-not $result.passed){throw $result.failure}
  $report.status=$result.status;Save-SupervisedReport
 }
 if($TestSessionExpiry){
  $report.stage='AUTHENTICATED_EXPIRY';Save-SupervisedReport
  $result=Test-PaytmAuthenticatedExpiry -SecurityId $QuoteSecurityId -Request {param($command,$body) Invoke-LocalSupervised $command $body} -Checkpoint {param($progress) $report.sessionExpiry=$progress;Save-SupervisedReport}
  if(-not $result.passed){throw $result.failure}
  # Preserve quote freshness status separately from expiry acceptance.
  $report.sessionExpiry=$result;Save-SupervisedReport
 }
 if($TestSessionRestart){
  $report.stage='AUTHENTICATED_RESTART';Save-SupervisedReport
  $result=Test-PaytmAuthenticatedRestart -SecurityId $QuoteSecurityId -Request {param($command,$body) Invoke-LocalSupervised $command $body} -Checkpoint {param($progress) $report.sessionRestart=$progress;Save-SupervisedReport}
  if(-not $result.passed){throw $result.failure}
  $report.sessionRestart=$result;Save-SupervisedReport
 }
 }
}catch{
 $report.status='REVIEW_REQUIRED'
 # Do not retain HTTP bodies, exception dumps, API keys or callback URLs in shareable evidence.
 $report.failure=if($_.Exception.Message -cmatch '^(SUPERVISED|CLOCK_LOGIN|PILOT)_[A-Z0-9_]{1,85}$'){$_.Exception.Message}else{'SUPERVISED_STEP_FAILED'}
}finally{
 if($loginStarted){try{$locked=Invoke-LocalSupervised 'lock';if($locked.status -ne 'LOCKED'){throw 'lock'};$report.cleanup+='APPLICATION_LOCKED'}catch{$report.cleanup+='APPLICATION_LOCK_FAILED'}}
 if($persistentVerified -and $report.cleanup -notcontains 'APPLICATION_LOCK_FAILED'){
  $report.cleanup+='GATEWAY_LEFT_ENABLED'
 }elseif($gatewayStarted -or $persistentVerified){try{
  if(-not (Stop-SupervisedGateway)){throw 'cleanup'}
  $report.cleanup+='GATEWAY_STOPPED_DISABLED'
 }catch{$report.cleanup+='GATEWAY_STOP_FAILED'}}
 if($known -and (Test-Path -LiteralPath $known)){Remove-Item -LiteralPath $known -Force}
 if($operationLease){$operationLease.Dispose()}
 $apiKey=$null;$apiSecret=$null;$headers=$null;$reply=$null
 if(@($report.cleanup|Where-Object {$_ -like '*FAILED'}).Count){$report.failure='SUPERVISED_CLEANUP_FAILED';$report.status='REVIEW_REQUIRED'}
 Save-SupervisedReport;Write-Progress -Activity 'Supervised Paytm login' -Completed
 Write-Host "[100%] $($report.status). Result: $path"
}
if($report.failure){throw "Supervised check stopped at $($report.stage): $($report.failure). Report: $path"}
