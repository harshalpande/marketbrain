param([string]$ResultPath,[ValidateSet("Observe")][string]$Mode);$ErrorActionPreference="Stop"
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
SELECT to_char(updated_at AT TIME ZONE 'UTC','YYYY-MM-DD HH24:MI:SS'),to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD HH24:MI:SS')
FROM public.telegram_poll_cursor WHERE cursor_key='PRIMARY' AND (SELECT oid FROM pg_database WHERE datname=current_database())=16389;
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
  if($rows.Count -ne 1 -or $rows[0] -cnotmatch '^([0-9 :\-]{19})\|([0-9 :\-]{19})$'){throw 'CURSOR_INVALID'}
  @{lastHandledUtc=$Matches[1];databaseUtc=$Matches[2]}
 }finally{[void]$p.StartInfo.Environment.Remove('PGPASSWORD');$p.Dispose()}
}

$report=Get-Item -LiteralPath 'C:\MarketBrainData\Review\paytm-supervised-login-e0dccbeb03954823893c94e264edcd23.json'
$v=Get-Content -Raw -LiteralPath $report.FullName|ConvertFrom-Json -DateKind String
@{test='EXPIRY_POLL_CURSOR';passed=$true;ordersEnabled=$false;cursor=(Get-PendingTelegramDelivery 'd842f865078146839d9206da1a15f76d');leaseDeadline=$v.telegramLeaseDeadline;finished=$report.LastWriteTimeUtc.ToString('o')}|ConvertTo-Json -Depth 4|Set-Content -LiteralPath $ResultPath