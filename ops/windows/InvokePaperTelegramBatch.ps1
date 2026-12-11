# Called from the active supervised Paytm session. No scheduler or order endpoint.
[CmdletBinding()]param(
 [Parameter(Mandatory)][ValidatePattern('^[a-f0-9]{32}$')][string]$BatchId,
 [Parameter(Mandatory)][Collections.IDictionary]$Report,
 [Parameter(Mandatory)][scriptblock]$Checkpoint,[switch]$ResumeExpiry,[switch]$Replay)
$ErrorActionPreference='Stop'
if($ResumeExpiry){
 if($BatchId -cne 'd842f865078146839d9206da1a15f76d' -or $Report.recoveryBatchId -cne $BatchId -or $Report.status -cne 'TELEGRAM_EXPIRY_RECOVERY_IN_PROGRESS' -or $Report.readAccessVerified -ne $true -or $Report.ordersEnabled -isnot [bool] -or $Report.ordersEnabled){throw 'SUPERVISED_EXPIRY_SCOPE_INVALID'}
}elseif($Report.runId -cne $BatchId -or $Report.status -cne 'TELEGRAM_REVIEW_IN_PROGRESS' -or
   $Report.ordersEnabled -isnot [bool] -or $Report.ordersEnabled -or
   $Report.quoteBatch.passed -ne $true -or $Report.identityBinding.status -cne 'IDENTITY_BOUND_FRESH_QUOTE' -or
   $Report.identityBinding.identity.symbol -cne 'RELIANCE'){
 throw 'SUPERVISED_TELEGRAM_FRESH_SESSION_REQUIRED'
}
. "$PSScriptRoot/PaperPublisherCustody.ps1"
. "$PSScriptRoot/PaperRuntimeReview.ps1"
$repo=(Resolve-Path "$PSScriptRoot/../..").Path
$review='C:\MarketBrainData\Review'
$marker=Join-Path $review 'telegram-review.pending'
if($Replay){
 if(!$ResumeExpiry -or (Test-Path -LiteralPath $marker)){throw 'SUPERVISED_REPLAY_SCOPE_INVALID'}
 $marker=Join-Path $review "telegram-review-$BatchId.reconciled"
}
$gate=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'PaperReviewWindowGuard.sql'))
$roles=@('marketbrain_paper_review_writer','marketbrain-paper-publisher')
$folders=@('PaperReviewWriter','PaperPublisher')
$names=@('writer','publisher')
$locks=@();$keys=@{};$hashes=@{};$attempted=@();$dbAttempt=$false
$markerCreated=$false;$published=$false;$verified=$false;$cleanupOK=$true;$credential=$null

function Db([string]$sql){
 $result=Invoke-PaperInstallerPsql $psql marketbrain 5432 $admin ([Net.NetworkCredential]::new('',$credential).Password) $sql
 if($result.exitCode -ne 0 -or $result.timedOut){throw 'SUPERVISED_TELEGRAM_DATABASE_CHECK_FAILED'}
 return $result.stdout.Trim()
}
function LocalDocker([string[]]$commands,[byte[]]$bytes=$null,[switch]$Publishing){
 $result=Invoke-PaperRuntimeProcess $docker (@('--host','npipe:////./pipe/docker_engine')+$commands) $repo 160 $bytes
 if($result.exitCode -ne 0){
  if($Publishing){
   $reply=$result.stdout | ConvertFrom-Json -ErrorAction SilentlyContinue
   if($reply.state -cin @('PUBLISH_OPEN','PUBLISH_PREPARE','PUBLISH_ENQUEUE','PUBLISH_DISPATCH_ACCEPT','PUBLISH_DISPATCH_REJECT','PUBLISH_DISPATCH_EXPIRE','LOCKED')){
    Assert-PaperRuntimeControl $reply $reply.state
    $Report.applicationState=$reply.state
    & $Checkpoint
    throw "SUPERVISED_TELEGRAM_$($reply.state)"
   }
  }
  throw 'SUPERVISED_TELEGRAM_CONTROL_FAILED'
 }
 if($commands[0] -ceq 'logs'){
  return (($result.stdout + [Environment]::NewLine + $result.stderr) -cmatch '(?m)PAPER_EXPIRED_FIXTURE_RECEIPT_REPLAYED\s*$')
 }
 return $result.stdout.Trim()
}
function Control($command,$suffix,$expected,[byte[]]$bytes=$null){
 $argsList=@('exec');if($null -ne $bytes){$argsList+='-i'}
 $argsList+=@($container,'java','-cp','/app/control','in.marketbrain.paper.PaperRuntimeControl',$command)
 if($command -ceq 'PUBLISH'){$argsList+=$BatchId}
 if($suffix){$argsList+=$suffix}
 Assert-PaperRuntimeControl ((LocalDocker $argsList $bytes -Publishing:($command -ceq 'PUBLISH'))|ConvertFrom-Json) $expected
}
function Ledger {
 $row=Db @'
SELECT jsonb_build_array(a.cash,a.reserved,a.revision,a.tail,p.current_cash,
 (SELECT count(*) FROM public.paper_ledger_order WHERE portfolio_id=1),
 (SELECT count(*) FROM public.paper_ledger_fill WHERE portfolio_id=1),
 (SELECT count(*) FROM public.paper_order WHERE paper_portfolio_id=1),
 (SELECT count(*) FROM public.paper_fill f JOIN public.paper_order o ON o.id=f.paper_order_id WHERE o.paper_portfolio_id=1))
FROM public.paper_ledger_account a JOIN public.paper_portfolio p ON p.id=a.portfolio_id
WHERE p.id=1 AND p.active AND p.execution_mode='PAPER';
'@
 if(!$row){throw 'SUPERVISED_TELEGRAM_ACCOUNT_UNAVAILABLE'}
 return $row
}
function Send-ExpiryReminder {
 $receiptCondition=if($Replay){"p.receipt::jsonb->>'status'='EXPIRED'"}else{'p.receipt IS NULL'}
 $Report.applicationState='EXPIRY_REMINDER_LOOKUP';& $Checkpoint
 $row=Db @"
SELECT jsonb_build_object('proposal',p.id,'sealed',d.encrypted_tokens,'rejectHash',t.token_hash,'chat',b.telegram_chat_id)
FROM public.paper_approval_proposal p
JOIN public.paper_approval_delivery d ON d.proposal_id=p.id AND d.state='SENT'
JOIN public.paper_approval_token t ON t.proposal_id=p.id AND t.action='REJECT'
JOIN public.telegram_binding b ON b.binding_key='PRIMARY' AND b.active
 AND b.telegram_chat_id=(p.payload::jsonb->>'chatId')::bigint AND b.telegram_user_id=(p.payload::jsonb->>'userId')::bigint
WHERE p.id='PAYTM_TEST_${BatchId}_EXPIRE' AND p.portfolio_id=1 AND $receiptCondition
 AND p.payload::jsonb->>'policyId'='PAPER_PAYTM_TEST_100S_V1'
 AND (p.payload::jsonb->'terms'->>'expiresAt')::timestamptz < clock_timestamp();
"@
 if(!$row){throw 'SUPERVISED_EXPIRY_REMINDER_SCOPE_INVALID'}
 $bytes=[Text.Encoding]::UTF8.GetBytes($row)
 try{
  $Report.applicationState='EXPIRY_REMINDER_LAUNCH';& $Checkpoint
  $arguments=@('--host','npipe:////./pipe/docker_engine','exec','-i',$container,'java','-Dloader.main=in.marketbrain.paper.PaperExpiryReminder','-cp','/app/app.jar','org.springframework.boot.loader.launch.PropertiesLauncher')
  try{$result=Invoke-PaperRuntimeProcess $docker $arguments $repo 45 $bytes -ExpiryReminderJson}
  catch{
   if($_.Exception.Message -cin @('RUNTIME_INVALID_INPUT','RUNTIME_START_FAILED','RUNTIME_STDIN_TIMEOUT','RUNTIME_PROCESS_TIMEOUT','RUNTIME_OUTPUT_TIMEOUT')){throw "SUPERVISED_EXPIRY_$($_.Exception.Message)"}
   throw 'SUPERVISED_EXPIRY_REMINDER_PROCESS_FAILED'
  }
  if($result.exitCode -ne 0){
   $label=$result.stderr.Trim()
   if($label -cmatch '^EXPIRY_REMINDER_(MODE|INPUT|KEY|TOKEN|BOT|TRANSPORT|HTTP_CLIENT|HTTP_SERVER|RESPONSE|ACK)$'){throw "SUPERVISED_$label"}
   throw 'SUPERVISED_EXPIRY_REMINDER_PROCESS_FAILED'
  }
  if($result.stdout.Trim() -cne 'EXPIRY_REMINDER_SENT'){throw 'SUPERVISED_EXPIRY_REMINDER_ACK'}
  $Report.applicationState='EXPIRY_REMINDER_DELIVERED';& $Checkpoint
 }finally{[Array]::Clear($bytes,0,$bytes.Length)}
}
function Get-Receipts {
 Db @"
SELECT jsonb_object_agg(c.name,CASE WHEN p.receipt IS NULL THEN 'PENDING'
 WHEN d.state='SENT' AND p.portfolio_id=1 AND r->>'version'='PAPER_APPROVAL_REVIEW_V1'
 AND r->>'policyId'='PAPER_PAYTM_TEST_100S_V1' AND r->>'proposalId'=p.id
 AND r->'actionExecutionEnabled'='false'::jsonb AND (r->>'status'<>'ACCEPTED_EXECUTION_BLOCKED' OR r->>'quoteHash' ~ '^[a-f0-9]{64}$')
 THEN r->>'status' ELSE 'INVALID' END)
FROM (VALUES ('ACCEPT'),('REJECT'),('EXPIRE')) c(name)
LEFT JOIN public.paper_approval_proposal p ON p.id='PAYTM_TEST_${BatchId}_'||c.name
LEFT JOIN public.paper_approval_delivery d ON d.proposal_id=p.id
CROSS JOIN LATERAL (SELECT p.receipt::jsonb AS r) parsed;
"@ | ConvertFrom-Json
}
function Assert-RecoveryMarker {
 $source=Get-Content -LiteralPath (Join-Path $review "paytm-supervised-login-$BatchId.json") -Raw|ConvertFrom-Json
 if($source.runId -cne $BatchId -or $source.failure -cne 'SUPERVISED_TELEGRAM_RECEIPTS_INCOMPLETE' -or ($source.telegramReceipts -join '/') -cne 'ACCEPTED_EXECUTION_BLOCKED/REJECTED/PENDING' -or $source.telegramLeaseDeadline -cnotmatch '^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{6}\+00$' -or [IO.File]::ReadAllText($marker) -cne "$BatchId $($source.telegramLeaseDeadline)"){throw 'SUPERVISED_EXPIRY_MARKER_MISMATCH'}
}
try{
 $psql=(Get-Item -LiteralPath 'C:\Program Files\PostgreSQL\18\bin\psql.exe').FullName
 $docker=@(Get-Command docker.exe -CommandType Application)[0].Source
 $container=LocalDocker @('ps','--no-trunc','-q','--filter','label=com.docker.compose.service=marketbrain-service')
 if($container -cnotmatch '^[a-f0-9]{64}$'){throw 'SUPERVISED_TELEGRAM_CONTAINER_AMBIGUOUS'}
 $dir=LocalDocker @('inspect','--format','{{index .Config.Labels "com.docker.compose.project.working_dir"}}',$container)
 if([IO.Path]::GetFullPath($dir) -ine $repo){throw 'SUPERVISED_TELEGRAM_CONTAINER_IDENTITY'}
 foreach($pair in @('EXECUTION_MODE=PAPER','PAPER_REVIEW_ENABLED=true','PAPER_REVIEW_QUOTE_PROVIDER=PAYTM','PAPER_PUBLISHER_ENABLED=true')){
  $k,$v=$pair.Split('=')
  if((LocalDocker @('exec',$container,'printenv',"MARKETBRAIN_$k")) -cne $v){throw 'SUPERVISED_TELEGRAM_CONFIGURATION_DRIFT'}
 }
 $install=Join-Path $review 'paper-writer-install-20261012-151121-ca9707876fe9.json'
 if((Get-FileHash -LiteralPath $install).Hash -cne 'E213A645E4CD39D16E63BA69097E1D32B45E60DC49BF08EBE0B4B52DBD95B33D'){throw 'SUPERVISED_TELEGRAM_WRITER_IDENTITY'}
 for($i=0;$i -lt 2;$i++){
  $folder=Assert-PaperCustodyPath (Join-Path 'C:\MarketBrainData\Secrets' $folders[$i]);Assert-PaperPrivateAcl $folder
  $locks+=[IO.File]::Open((Assert-PaperCustodyPath (Join-Path $folder 'credential.lock')),'Open','ReadWrite','None')
  $entropy=if($i -eq 0){Get-PaperCredentialEntropy (Get-Content -Raw -LiteralPath $install|ConvertFrom-Json)}else{Get-PaperPublisherEntropy '8E0BAD905192D14F9C6E9FC90DA33451C35405E0557EB9AF9AE51545D55BAE1F'}
  $payload=Read-PaperCredential (Join-Path $folder ($names[$i]+'.dpapi')) $entropy
  try{
   $keys[$i]=[Text.Encoding]::ASCII.GetBytes([Convert]::ToHexString($payload,0,32).ToLowerInvariant())
   $hashes[$i]=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::ASCII.GetBytes((New-PaperCredentialVerifier $payload)))).ToLowerInvariant()
  }finally{[Array]::Clear($payload,0,$payload.Length)}
 }
 Control STATUS '' LOCKED
 Control STATUS '--publisher' LOCKED
 Control CHECK '--operator' LOCKED
 $admin=Read-Host 'PostgreSQL administrator username for the five-minute PAPER review window'
 if($admin -cnotmatch '^[A-Za-z_][A-Za-z0-9_]{0,62}$'){throw 'SUPERVISED_TELEGRAM_ADMIN_INVALID'}
 $credential=Read-Host 'Local PostgreSQL administrator password' -AsSecureString
 $deadline=Db "SELECT to_char((clock_timestamp()+interval '5 minutes') AT TIME ZONE 'UTC','YYYY-MM-DD HH24:MI:SS.US')||'+00';"
 if($deadline -cnotmatch '^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{6}\+00$'){throw 'SUPERVISED_TELEGRAM_DEADLINE_INVALID'}
 $before=Ledger
 if($ResumeExpiry){
  Assert-RecoveryMarker
  $prior=Get-Receipts
  if($Replay -and $prior.EXPIRE -cne 'EXPIRED'){throw 'SUPERVISED_REPLAY_RECEIPT_MISSING'}
  if($prior.ACCEPT -cne 'ACCEPTED_EXECUTION_BLOCKED' -or $prior.REJECT -cne 'REJECTED' -or $prior.EXPIRE -cnotin 'PENDING','EXPIRED'){throw 'SUPERVISED_EXPIRY_RECEIPT_MISMATCH'}
  $sent=Db "SELECT count(*) FROM public.paper_approval_delivery d JOIN public.paper_approval_proposal p ON d.proposal_id=p.id WHERE p.id='PAYTM_TEST_${BatchId}_EXPIRE' AND p.portfolio_id=1 AND d.state='SENT' AND (p.payload::jsonb->'terms'->>'expiresAt')::timestamptz < clock_timestamp();"
  if($sent -cne '1'){throw 'SUPERVISED_EXPIRY_DELIVERY_MISMATCH'}
 }else{
 $markerStream=[IO.File]::Open($marker,'CreateNew','Write','None')
 try{$markerCreated=$true;$data=[Text.Encoding]::ASCII.GetBytes("$BatchId $deadline");$markerStream.Write($data,0,$data.Length);$markerStream.Flush($true)}finally{$markerStream.Dispose()}
 }
 $Report.telegramLeaseDeadline=$deadline
 & $Checkpoint
 $roleMatch="(rolname='$($roles[0])' AND encode(sha256(convert_to(rolpassword,'UTF8')),'hex')='$($hashes[0])') OR (rolname='$($roles[1])' AND encode(sha256(convert_to(rolpassword,'UTF8')),'hex')='$($hashes[1])')"
 $publisherLogin=if(!$ResumeExpiry){"ALTER ROLE `"marketbrain-paper-publisher`" LOGIN VALID UNTIL '$deadline';"}
 $open=@"
DO `$lease`$ BEGIN
 IF (SELECT count(*) FROM pg_authid WHERE $roleMatch)<>2 OR '$deadline'::timestamptz-clock_timestamp() NOT BETWEEN interval '4 minutes' AND interval '5 minutes' THEN RAISE EXCEPTION 'Window identity drift'; END IF;
 ALTER ROLE marketbrain_paper_review_writer LOGIN VALID UNTIL '$deadline';
 $publisherLogin
END `$lease`$;
COMMIT;
SELECT 'OPEN';
"@
 $dbAttempt=$true
 if((Db ($gate+[Environment]::NewLine+$open)) -cne 'OPEN'){throw 'SUPERVISED_TELEGRAM_LEASE_UNCERTAIN'}
 $unlockRoles=if($ResumeExpiry){0}else{0,1}
 foreach($i in $unlockRoles){
  $suffix=if($i -eq 1){'--publisher'}else{''}
  $attempted+=@($i);Control UNLOCK $suffix UNLOCKED $keys[$i]
 }
 if($ResumeExpiry){
  Control CHECK '--operator' LOCKED
  if($Replay -or $prior.EXPIRE -ceq 'PENDING'){
   if($Replay){
    $stampSql="SELECT encode(sha256(convert_to(receipt||':'||callback_id||':'||decided_token,'UTF8')),'hex') FROM public.paper_approval_proposal WHERE id='PAYTM_TEST_${BatchId}_EXPIRE';"
    $stamp=Db $stampSql
    if($stamp -cnotmatch '^[a-f0-9]{64}$'){throw 'SUPERVISED_REPLAY_RECEIPT_MISSING'}
    $since=LocalDocker @('exec',$container,'date','-u','+%Y-%m-%dT%H:%M:%S.%NZ')
    if($since -cnotmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{9}Z$'){throw 'SUPERVISED_REPLAY_CLOCK_INVALID'}
   }
   $cursorAtPrompt=Db "SELECT next_update_offset FROM public.telegram_poll_cursor WHERE cursor_key='PRIMARY';"
   if($cursorAtPrompt -cnotmatch '^\d+$'){throw 'SUPERVISED_EXPIRY_CURSOR_UNAVAILABLE'}
   Send-ExpiryReminder
   Write-Host 'Fresh PAPER expiry message delivered. NOW tap REJECT on the new Telegram message. Waiting up to 165 seconds.'
  }
 }else{
 Control CHECK '--operator' UNLOCKED
 Write-Host 'Open your private Telegram chat. Tap ACCEPT on the ACCEPT message and REJECT on the REJECT message immediately. Leave EXPIRE untouched until prompted.'
 $published=$true
 Control PUBLISH '--operator' THREE_SENT
 }
 $watch=[Diagnostics.Stopwatch]::StartNew();$prompted=[bool]$ResumeExpiry;$nextNotice=15;$replayObserved=$false
 do{
  $receipts=Get-Receipts
  $states=@($receipts.ACCEPT,$receipts.REJECT,$receipts.EXPIRE)
  if(@($states|Where-Object {$_ -isnot [string] -or $_ -cnotmatch '^[A-Z_]{1,64}$'}).Count){throw 'SUPERVISED_TELEGRAM_RECEIPT_INVALID'}
  if(($states -join '/') -cne ($Report.telegramReceipts -join '/')){$Report.telegramReceipts=$states;& $Checkpoint}
  foreach($case in 'ACCEPT','REJECT','EXPIRE'){
   $expected=@{ACCEPT='ACCEPTED_EXECUTION_BLOCKED';REJECT='REJECTED';EXPIRE='EXPIRED'}[$case]
   $actual=$receipts.$case
   if($actual -cnotin @('PENDING',$expected)){
    if($actual -cmatch '^[A-Z_]{1,60}$'){$Report.applicationState=$actual}
    throw 'SUPERVISED_TELEGRAM_DECISION_REVIEW_REQUIRED'
   }
  }
  if($Replay){
   $observed=LocalDocker @('logs','--since',$since,'--tail','500',$container)
   if($observed -is [bool] -and $observed){
    if((Db $stampSql) -cne $stamp){throw 'SUPERVISED_REPLAY_RECEIPT_CHANGED'}
    $replayObserved=$true;break
   }
  }elseif($receipts.ACCEPT -ne 'PENDING' -and $receipts.REJECT -ne 'PENDING' -and $receipts.EXPIRE -ne 'PENDING'){break}
  if(!$prompted -and $watch.Elapsed.TotalSeconds -ge 102){Write-Host 'Now tap REJECT on the EXPIRE message to record the expired decision.';$prompted=$true}
  if($ResumeExpiry -and $watch.Elapsed.TotalSeconds -ge $nextNotice){
   Write-Host ("Waiting for EXPIRED receipt: {0}s remaining." -f [Math]::Max(0,165-[int]$watch.Elapsed.TotalSeconds))
   $nextNotice+=15
  }
  Write-Progress -Activity 'Telegram paper review' -Status "$($receipts.ACCEPT) / $($receipts.REJECT) / $($receipts.EXPIRE)" -PercentComplete ([Math]::Min(99,100*$watch.Elapsed.TotalSeconds/165))
  Start-Sleep -Seconds 3
 }while($watch.Elapsed.TotalSeconds -lt 165)
 if($Replay -and !$replayObserved){throw 'SUPERVISED_REPLAY_NOT_OBSERVED'}
 if($ResumeExpiry -and $receipts.EXPIRE -ceq 'PENDING'){
  $cursorAfter=Db "SELECT next_update_offset FROM public.telegram_poll_cursor WHERE cursor_key='PRIMARY';"
  if($cursorAfter -cnotmatch '^\d+$'){throw 'SUPERVISED_EXPIRY_CURSOR_UNAVAILABLE'}
  if($cursorAfter -ceq $cursorAtPrompt){throw 'SUPERVISED_EXPIRY_NO_PROCESSED_UPDATE'}
  throw 'SUPERVISED_EXPIRY_UPDATE_WITHOUT_RECEIPT'
 }
 if($receipts.ACCEPT -cne 'ACCEPTED_EXECUTION_BLOCKED' -or $receipts.REJECT -cne 'REJECTED' -or $receipts.EXPIRE -cne 'EXPIRED'){throw 'SUPERVISED_TELEGRAM_RECEIPTS_INCOMPLETE'}
 if((Ledger) -cne $before){throw 'SUPERVISED_TELEGRAM_LEDGER_CHANGED'}
 $Report.applicationState=if($Replay){'REPLAY_OBSERVED_RECEIPT_AND_LEDGER_UNCHANGED'}elseif($ResumeExpiry){'EXPIRY_RECEIPT_AND_RECOVERY_LEDGER_VERIFIED'}else{'ACCEPT_REJECT_EXPIRY_LEDGER_VERIFIED'};$verified=$true
}finally{
 foreach($i in $attempted){
  $suffix=if($i -eq 1){'--publisher'}else{''}
  try{Control LOCK $suffix LOCKED}catch{$cleanupOK=$false}
 }
 if($dbAttempt){
  try{
   $close=@"
BEGIN;
SET LOCAL search_path=pg_catalog;
DO `$lease`$ BEGIN
 IF current_database()<>'marketbrain' OR (SELECT system_identifier FROM pg_control_system())<>7679149914381758260
 OR NOT pg_try_advisory_xact_lock(1987654321,14) OR NOT pg_try_advisory_xact_lock(1987654321,15)
 OR (SELECT count(*) FROM pg_authid WHERE ($roleMatch) AND (NOT rolcanlogin OR rolvaliduntil='$deadline'::timestamptz))<>2
 THEN RAISE EXCEPTION 'Lease ownership uncertain'; END IF;
 IF EXISTS(SELECT FROM pg_roles WHERE rolname='marketbrain_paper_review_writer' AND rolcanlogin) THEN ALTER ROLE marketbrain_paper_review_writer NOLOGIN VALID UNTIL 'infinity'; END IF;
 IF EXISTS(SELECT FROM pg_roles WHERE rolname='marketbrain-paper-publisher' AND rolcanlogin) THEN ALTER ROLE "marketbrain-paper-publisher" NOLOGIN VALID UNTIL 'infinity'; END IF;
END `$lease`$;
COMMIT;
"@
   $null=Db $close
   if((Db ($gate+[Environment]::NewLine+"ROLLBACK; SELECT 'CLOSED';")) -cne 'CLOSED'){throw 'readback'}
  }catch{$cleanupOK=$false}
 }
 foreach($k in $keys.Values){[Array]::Clear($k,0,$k.Length)}
 foreach($l in $locks){$l.Dispose()}
 if($credential){$credential.Dispose()}
 Write-Progress -Activity 'Telegram paper review' -Completed
 if(!$cleanupOK){$Report.cleanup+='TELEGRAM_CLEANUP_FAILED';throw 'SUPERVISED_TELEGRAM_CLEANUP_FAILED'}
 if($dbAttempt){$Report.cleanup+='TELEGRAM_CONTROLS_AND_ROLES_LOCKED'}
 if($verified){& $Checkpoint}
 if($verified -and $ResumeExpiry -and !$Replay){Assert-RecoveryMarker;[IO.File]::Move($marker,(Join-Path $review "telegram-review-$BatchId.reconciled"),$false)}
 if($markerCreated -and (!$published -or $verified)){[IO.File]::Delete($marker)}
}
