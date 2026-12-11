#requires -Version 7.5
param([Parameter(Mandatory)][string]$ResultPath,[ValidateSet('Observe','Apply')][string]$Mode='Observe',
 [ValidateSet('67c3f9ca864e47c5bd3dfbaf8b1169af','cf37f016912546b38eaf240fa8886314')][string]$Batch='cf37f016912546b38eaf240fa8886314')
$ErrorActionPreference='Stop'
function Get-PendingTelegramDelivery([string]$BatchId,[switch]$RequireLockedRoles) {
 if($BatchId -cnotmatch '^[a-f0-9]{32}$'){throw 'DELIVERY_BATCH_ID_INVALID'}
 $docker=@(Get-Command docker.exe -CommandType Application)[0].Source
 $engine=@('--host','npipe:////./pipe/docker_engine')
 $ids=@(& $docker @engine ps --no-trunc -q --filter 'label=com.docker.compose.service=marketbrain-service')
 if($LASTEXITCODE -ne 0 -or $ids.Count -ne 1 -or $ids[0] -cnotmatch '^[a-f0-9]{64}$'){throw 'DELIVERY_CONTAINER_AMBIGUOUS'}
 $id=$ids[0]
 $repo=Join-Path $env:USERPROFILE 'Documents/workspace/marketbrain'
 $dir=& $docker @engine inspect --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' $id
 if($LASTEXITCODE -ne 0 -or [IO.Path]::GetFullPath($dir) -ine [IO.Path]::GetFullPath($repo)){throw 'DELIVERY_WORKSPACE_MISMATCH'}
 foreach($pair in 'MARKETBRAIN_EXECUTION_MODE=PAPER','MARKETBRAIN_DB_URL=jdbc:postgresql://host.docker.internal:5432/marketbrain','MARKETBRAIN_DB_USERNAME=marketbrain_app'){
  $key,$expected=$pair.Split('=',2)
  $value=& $docker @engine exec $id printenv $key
  if($LASTEXITCODE -ne 0 -or $value -cne $expected){throw 'DELIVERY_DATABASE_TARGET_MISMATCH'}
 }
 $roleCheck=if($RequireLockedRoles){"AND (SELECT count(*) FROM pg_catalog.pg_roles WHERE rolname IN ('marketbrain_paper_review_writer','marketbrain-paper-publisher') AND NOT rolcanlogin)=2"}
 $sql=@"
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL row_security=off;
SELECT k.name, p.id IS NOT NULL, coalesce(d.state,'ABSENT'), CASE WHEN p.receipt IS NULL THEN 'NONE'
 WHEN p.receipt::jsonb->>'proposalId'=p.id AND p.receipt::jsonb->>'actionExecutionEnabled'='false'
 THEN coalesce(p.receipt::jsonb->>'status','INVALID') ELSE 'INVALID' END
FROM (VALUES ('ACCEPT',1),('REJECT',2),('EXPIRE',3)) k(name,n)
LEFT JOIN public.paper_approval_proposal p ON p.id='PAYTM_TEST_${BatchId}_'||k.name
LEFT JOIN public.paper_approval_delivery d ON d.proposal_id=p.id
WHERE (SELECT oid FROM pg_database WHERE datname=current_database())=16389
$roleCheck
ORDER BY k.n;
ROLLBACK;
"@
 $p=[Diagnostics.Process]::new()
 try{
  $s=$p.StartInfo
  $s.FileName='C:\Program Files\PostgreSQL\18\bin\psql.exe'
  $s.UseShellExecute=$false
  $s.RedirectStandardOutput=$true
  $s.RedirectStandardError=$true
  foreach($key in @($s.Environment.Keys)){if($key -like 'PG*'){[void]$s.Environment.Remove($key)}}
  $s.Environment['PGPASSWORD']=(& $docker @engine exec $id printenv MARKETBRAIN_DB_PASSWORD)
  if($LASTEXITCODE -ne 0 -or !$s.Environment['PGPASSWORD']){throw 'DELIVERY_DATABASE_ACCESS_UNAVAILABLE'}
  $s.Environment['PGCONNECT_TIMEOUT']='5'
  $s.Environment['PGOPTIONS']='-c statement_timeout=5000 -c lock_timeout=1500'
  foreach($arg in '-X','-w','-qAt','-v','ON_ERROR_STOP=1','-h','127.0.0.1','-p','5432','-U','marketbrain_app','-d','marketbrain','-c',$sql){$s.ArgumentList.Add($arg)}
  [void]$p.Start()
  $out=$p.StandardOutput.ReadToEndAsync()
  $err=$p.StandardError.ReadToEndAsync()
  if(!$p.WaitForExit(15000)){$p.Kill($true);throw 'DELIVERY_QUERY_TIMEOUT'}
  if($p.ExitCode -ne 0){throw 'DELIVERY_QUERY_FAILED'}
  $rows=@($out.Result.Trim() -split '\r?\n')
  if($rows.Count -ne 3){throw 'DELIVERY_RESULT_INCOMPLETE'}
  $cases='ACCEPT','REJECT','EXPIRE'
  for($i=0;$i -lt 3;$i++){
   if($rows[$i] -cnotmatch '^(ACCEPT|REJECT|EXPIRE)\|(t|f)\|(ABSENT|PENDING|SENDING|SENT|UNCERTAIN|EXPIRED|REVOKED|KEY_BLOCKED)\|([A-Z_]{1,64})$' -or $matches[1] -cne $cases[$i]){throw 'DELIVERY_RESULT_INVALID'}
   @{name=$matches[1];proposalPresent=$matches[2] -ceq 't';delivery=$matches[3];receipt=$matches[4]}
  }
 }finally{[void]$p.StartInfo.Environment.Remove('PGPASSWORD');$p.Dispose()}
}

$review='C:\MarketBrainData\Review'
$marker=Join-Path $review 'telegram-review.pending'
$archive=Join-Path $review "telegram-review-$batch.reconciled"
$result=[ordered]@{test='EMPTY_TELEGRAM_BATCH_RECOVERY';batchId=$batch;passed=$false;ordersEnabled=$false;mode=$Mode}
function Assert-Marker([string]$Path){
 $f=Get-Item -LiteralPath $Path
 if($f.Attributes -band [IO.FileAttributes]::ReparsePoint -or $f.Length -gt 128 -or [IO.File]::ReadAllText($Path) -cne "$batch $deadline"){throw 'MARKER_IDENTITY_MISMATCH'}
}
try{
 $file=Get-Item -LiteralPath (Join-Path $review "paytm-supervised-login-$batch.json")
 if($file.Attributes -band [IO.FileAttributes]::ReparsePoint -or $file.Length -gt 16384){throw 'REPORT_FILE_INVALID'}
 $report=[IO.File]::ReadAllText($file.FullName)|ConvertFrom-Json -DateKind String
 $deadline=$report.telegramLeaseDeadline
 $expectedFailure=if($batch -ceq '67c3f9ca864e47c5bd3dfbaf8b1169af'){'SUPERVISED_TELEGRAM_CONTROL_FAILED'}else{'SUPERVISED_TELEGRAM_PUBLISH_PREPARE'}
 if($report.runId -cne $batch -or $deadline -cnotmatch '^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{6}\+00$' -or
    ($batch -ceq '67c3f9ca864e47c5bd3dfbaf8b1169af' -and $deadline -cne '2026-12-10 08:07:29.726817+00') -or
    $report.stage -cne 'TELEGRAM_REVIEW' -or $report.failure -cne $expectedFailure -or
    $report.status -cne 'REVIEW_REQUIRED' -or $report.ordersEnabled -isnot [bool] -or $report.ordersEnabled -or
    ($report.cleanup -join ',') -cne 'TELEGRAM_CONTROLS_AND_ROLES_LOCKED,APPLICATION_LOCKED,GATEWAY_STOPPED_DISABLED'){throw 'ORIGINAL_REPORT_MISMATCH'}
 $archived=Test-Path -LiteralPath $archive
 if($archived){Assert-Marker $archive}else{Assert-Marker $marker}
 $rows=@(Get-PendingTelegramDelivery $batch -RequireLockedRoles)
 if(($rows.name -join ',') -cne 'ACCEPT,REJECT,EXPIRE'){throw 'CASE_SET_INCOMPLETE'}
 foreach($row in $rows){
  if($row.proposalPresent -isnot [bool] -or $row.proposalPresent -or $row.delivery -cne 'ABSENT' -or $row.receipt -cne 'NONE'){throw 'BATCH_HAS_DATABASE_EVIDENCE'}
 }
 $result.deliveries=$rows
 $result.rolesLocked=$true
 if(!$archived -and $Mode -ceq 'Apply'){
  Assert-Marker $marker
  [IO.File]::Move($marker,$archive,$false)
  Assert-Marker $archive
  $archived=$true
 }
 $result.archiveVerified=$archived
 $result.pendingMarkerPresent=Test-Path -LiteralPath $marker
 if($archived -and $result.pendingMarkerPresent){throw 'ANOTHER_PENDING_MARKER_REQUIRES_REVIEW'}
 $result.passed=$true
}catch{$result.failure=if($_.Exception.Message -cmatch '^[A-Z_]{1,80}$'){$_.Exception.Message}else{'RECOVERY_FILES_OR_DATABASE_UNAVAILABLE'}}
[IO.File]::WriteAllText($ResultPath,($result|ConvertTo-Json -Depth 5))
if(!$result.passed){exit 1}
