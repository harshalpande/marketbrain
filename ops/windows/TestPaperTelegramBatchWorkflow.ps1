# Isolate external boundaries. Exercise the actual orchestration, durable marker and cleanup.
$ErrorActionPreference='Stop'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'InvokePaperTelegramBatch.ps1'))
$entry=$source.IndexOf("try{`n "+'$psql=',[StringComparison]::Ordinal)
if($entry -lt 0){$source=$source.Replace("`r`n","`n");$entry=$source.IndexOf("try{`n "+'$psql=',[StringComparison]::Ordinal)}
$run=$source.IndexOf(' $deadline=Db ',[StringComparison]::Ordinal)
if($entry -lt 0 -or $run -lt $entry){throw 'Fixture initialization boundary changed.'}
$fixture=@'
$marker=$fixtureMarker;$roles=@('writer','publisher');$hashes=@('w','p')
$keys=@{};$locks=@();$attempted=@();$credential=$null;$dbAttempt=$false
$published=$false;$verified=$false;$markerCreated=$false;$cleanupOK=$true
$gate=$fixtureGuard
function Db($sql){
 if($sql -like 'SELECT encode(sha256*'){if($scenario -eq 'changed-replay' -and $trace.Contains('REMINDER')){return 'b'*64};return 'a'*64}
 if($sql -match 'SELECT to_char'){return '2026-12-09 08:00:00.123456+00'}
 if($sql -match "SELECT 'OPEN'"){
  if($ResumeExpiry -and $sql.Contains('ALTER ROLE "marketbrain-paper-publisher" LOGIN')){throw 'Publisher opened during recovery'}
  if(!$sql.Contains($gate) -or !$sql.Contains('DO $lease$') -or !$sql.Contains('COMMIT;')){throw 'Fixture SQL scope'}
  $trace.Add('OPEN');if($scenario -eq 'open-uncertain'){throw 'Lost acknowledgement'};return 'OPEN'
 }
 if($sql -match "SELECT 'CLOSED'"){$trace.Add('READBACK');return 'CLOSED'}
 if($sql -match 'Lease ownership uncertain'){$trace.Add('REVOKE');if($scenario -eq 'revoke-failure'){throw 'Simulated failure'};return ''}
 if($sql -like 'SELECT count(*) FROM public.paper_approval_delivery*'){return '1'}
 if($sql -like 'SELECT next_update_offset*'){
  if($trace.Contains('CURSOR') -and $scenario -eq 'unrelated-update'){return '43'}
  $trace.Add('CURSOR');return '42'
 }
 throw 'Unexpected SQL'
}
function Ledger {if(($scenario -eq 'ledger-change' -and $published) -or ($scenario -eq 'expiry-ledger-change' -and $dbAttempt)){return 'different'};return 'baseline'}
function Send-ExpiryReminder {$trace.Add('REMINDER');if($scenario -eq 'send-uncertain'){throw 'SUPERVISED_EXPIRY_REMINDER_UNCONFIRMED'}}
function Control($command,$suffix,$expected,$bytes){
 $trace.Add("$command/$suffix")
 if($command -eq 'PUBLISH' -and $scenario -eq 'unknown-send'){throw 'Uncertain acknowledgement'}
}
function LocalDocker($commands){
 if($commands[0] -eq 'exec'){return '2026-12-11T09:00:00.000000001Z'}
 if($commands[0] -eq 'logs'){return ($scenario -ne 'missing-replay')}
 return ''
}
function Get-Receipts {return @{ACCEPT=if($scenario -eq 'stale'){'QUOTE_TIME_INVALID'}else{'ACCEPTED_EXECUTION_BLOCKED'};REJECT='REJECTED';EXPIRE=if(!$Replay -and $ResumeExpiry -and (!$dbAttempt -or $scenario -in 'no-update','unrelated-update')){'PENDING'}else{'EXPIRED'}}}
try{
'@
$body=[scriptblock]::Create($fixture+"`n"+$source.Substring($run))
$fixtureGuard=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'PaperReviewWindowGuard.sql'))
foreach($scenario in 'ok','open-uncertain','unknown-send','stale','ledger-change','revoke-failure'){
 $BatchId=[guid]::NewGuid().ToString('N')
 $fixtureMarker=Join-Path ([IO.Path]::GetTempPath()) ("mb-telegram-fixture-"+$BatchId)
 $Report=@{cleanup=@()};$Checkpoint={};$trace=[Collections.Generic.List[string]]::new()
 $failed=$false
 try{
  try{& $body}catch{$failed=$true}
  $keep=$scenario -cin @('unknown-send','stale','ledger-change','revoke-failure')
  if($failed -ne ($scenario -ne 'ok') -or [IO.File]::Exists($fixtureMarker) -ne $keep){throw "Fixture outcome failed for $scenario"}
  $sends=@($trace|Where-Object {$_ -eq 'PUBLISH/--operator'}).Count
  if($sends -ne [int]($scenario -ne 'open-uncertain') -or !$trace.Contains('REVOKE')){throw "Fixture dispatch failed for $scenario"}
  if($sends -and (!$trace.Contains('LOCK/') -or !$trace.Contains('LOCK/--publisher'))){throw "Fixture lock failed for $scenario"}
  if($scenario -eq 'ok' -and ($Report.applicationState -ne 'ACCEPT_REJECT_EXPIRY_LEDGER_VERIFIED' -or !$trace.Contains('READBACK'))){throw 'Receipt or readback missing'}
 }finally{if([IO.File]::Exists($fixtureMarker)){[IO.File]::Delete($fixtureMarker)}}
}
Write-Host 'PASS: six paper Telegram batch workflow scenarios.'

$ResumeExpiry=$true
$review=[IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('mb-expiry-'+[guid]::NewGuid().ToString('N')))).FullName
$BatchId='d842f865078146839d9206da1a15f76d'
$fixtureMarker=Join-Path $review 'telegram-review.pending'
$archive=Join-Path $review "telegram-review-$BatchId.reconciled"
$original=Join-Path $review "paytm-supervised-login-$BatchId.json"
$markerCheck=$source.IndexOf('function Assert-RecoveryMarker')
. ([scriptblock]::Create($source.Substring($markerCheck,$entry-$markerCheck)))
$oldDeadline='2026-12-11 07:00:00.000001+00'
try{
 [IO.File]::WriteAllText($original,(@{runId=$BatchId;failure='SUPERVISED_TELEGRAM_RECEIPTS_INCOMPLETE';telegramReceipts=@('ACCEPTED_EXECUTION_BLOCKED','REJECTED','PENDING');telegramLeaseDeadline=$oldDeadline}|ConvertTo-Json))
 $shortBody=[scriptblock]::Create($body.ToString().Replace('Start-Sleep -Seconds 3','').Replace('TotalSeconds -lt 165','TotalSeconds -lt 0'))
 foreach($scenario in 'marker-drift','expiry-ledger-change','no-update','unrelated-update','send-uncertain','resume'){
  $Report=@{cleanup=@()};$trace=[Collections.Generic.List[string]]::new()
  [IO.File]::WriteAllText($fixtureMarker,$(if($scenario -eq 'marker-drift'){'wrong'}else{"$BatchId $oldDeadline"}))
  $failed=$false;try{& $shortBody}catch{
   $failed=$true
   $expectedFailure=@{'no-update'='SUPERVISED_EXPIRY_NO_PROCESSED_UPDATE';'unrelated-update'='SUPERVISED_EXPIRY_UPDATE_WITHOUT_RECEIPT';'send-uncertain'='SUPERVISED_EXPIRY_REMINDER_UNCONFIRMED'}[$scenario]
   if($expectedFailure -and $_.Exception.Message -cne $expectedFailure){throw}
  }
  if($failed -ne ($scenario -ne 'resume') -or $trace.Contains('PUBLISH/--operator') -or $trace.Contains('UNLOCK/--publisher')){throw 'RECOVERY_SCOPE_FAILED'}
  if($trace.Contains('OPEN') -ne ($scenario -ne 'marker-drift') -or (Test-Path $archive) -ne ($scenario -eq 'resume')){throw 'RECOVERY_ARCHIVE_FAILED'}
  if(@($trace|Where-Object {$_ -ceq 'REMINDER'}).Count -ne [int]($scenario -ne 'marker-drift')){throw 'RECOVERY_REMINDER_COUNT'}
  if($scenario -eq 'resume' -and ($Report.applicationState -cne 'EXPIRY_RECEIPT_AND_RECOVERY_LEDGER_VERIFIED' -or !$trace.Contains('READBACK'))){throw 'RECOVERY_EVIDENCE_FAILED'}
 }
 $Replay=$true
 $fixtureMarker=$archive
 foreach($scenario in 'missing-replay','changed-replay','observed-replay'){
  $Report=@{cleanup=@()};$trace=[Collections.Generic.List[string]]::new();$code=''
  try{& $shortBody}catch{$code=$_.Exception.Message}
  $expected=@{'missing-replay'='SUPERVISED_REPLAY_NOT_OBSERVED';'changed-replay'='SUPERVISED_REPLAY_RECEIPT_CHANGED';'observed-replay'=''}[$scenario]
  if($code -cne $expected -or !$trace.Contains('READBACK') -or !(Test-Path $archive)){throw "Replay fixture failed: $scenario $code"}
  if($scenario -eq 'observed-replay' -and $Report.applicationState -cne 'REPLAY_OBSERVED_RECEIPT_AND_LEDGER_UNCHANGED'){throw 'REPLAY_VERIFICATION_MISSING'}
 }
 $Replay=$false
}finally{foreach($path in $archive,$fixtureMarker,$original){[IO.File]::Delete($path)};[IO.Directory]::Delete($review)}
Write-Host 'PASS: marker mismatch, changed ledger and writer-only expiry recovery.'

# Exercise the real control parser with the nonzero exit used by the Java client.
. "$PSScriptRoot/PaperRuntimeReview.ps1"
$start=$source.IndexOf('function LocalDocker(')
$end=$source.IndexOf('function Ledger {',$start)
. ([scriptblock]::Create($source.Substring($start,$end-$start)))
function Invoke-PaperRuntimeProcess {
 return @{exitCode=1;stdout=(@{version='PAPER_RUNTIME_CONTROL_V1';state=$wireState;databaseAuthenticationVerified=$false;actionExecutionEnabled=$false}|ConvertTo-Json -Compress)}
}
$Checkpoint={};$Report=@{}
foreach($wireState in 'PUBLISH_OPEN','PUBLISH_PREPARE','PUBLISH_ENQUEUE','PUBLISH_DISPATCH_ACCEPT','PUBLISH_DISPATCH_REJECT','PUBLISH_DISPATCH_EXPIRE'){
 $failure=''
 try{Control PUBLISH '--operator' THREE_SENT}catch{$failure=$_.Exception.Message}
 if($failure -cne "SUPERVISED_TELEGRAM_$wireState" -or $Report.applicationState -cne $wireState){throw 'PUBLISH_STAGE_LOST'}
}
Write-Host 'PASS: six operator failure stages preserved by launcher.'

# Use the production reminder function and stdin helper. Substitute only the database row
# and Docker executable with a synthetic row and a local subprocess.
. "$PSScriptRoot/PaperRuntimeReview.ps1"
$realProcess=${function:Invoke-PaperRuntimeProcess}
$start=$source.IndexOf('function Send-ExpiryReminder')
$end=$source.IndexOf('function Get-Receipts',$start)
. ([scriptblock]::Create($source.Substring($start,$end-$start)))
$fixtureRow=@{proposal="PAYTM_TEST_${BatchId}_EXPIRE";sealed='x'*240;chat=42;rejectHash='a'*64}|ConvertTo-Json -Compress
function Db($sql){return $fixtureRow}
$pwsh=(Get-Process -Id $PID).Path
$repo=$PSScriptRoot
function Invoke-PaperRuntimeProcess($Executable,$Arguments,$Directory,$LimitSeconds,$InputBytes,[switch]$ExpiryReminderJson){
 if($Arguments -notcontains '-i' -or $Arguments -notcontains '-Dloader.main=in.marketbrain.paper.PaperExpiryReminder'){throw 'Invalid reminder command'}
 $child='if(([Console]::In.ReadToEnd() | ConvertFrom-Json).sealed.Length -ne 240){exit 2};'+$childResult
 & $realProcess $pwsh @('-NoProfile','-NonInteractive','-Command',$child) $Directory 20 $InputBytes -ExpiryReminderJson:$ExpiryReminderJson
}
foreach($length in 0,65,8193){
 $code=''
 try{& $realProcess $pwsh @() $repo 5 ([byte[]]::new($length)) -ExpiryReminderJson:($length -ne 65)}catch{$code=$_.Exception.Message}
 if($code -cne 'RUNTIME_INVALID_INPUT'){throw 'INPUT_BOUNDARY_FAILED'}
}
$childResult="Write-Output 'EXPIRY_REMINDER_SENT'"
Send-ExpiryReminder
if($Report.applicationState -cne 'EXPIRY_REMINDER_DELIVERED'){throw 'REMINDER_ACK_LOST'}
$childResult="[Console]::Error.WriteLine('EXPIRY_REMINDER_KEY');exit 1"
$code=''
try{Send-ExpiryReminder}catch{$code=$_.Exception.Message}
if($code -cne 'SUPERVISED_EXPIRY_REMINDER_KEY'){throw 'REMINDER_STAGE_LOST'}
Write-Host 'PASS: variable-length reminder JSON, credential frame separation, delivery acknowledgement and sanitized failure through a real subprocess.'
