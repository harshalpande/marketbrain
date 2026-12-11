param([string]$ResultPath,[ValidateSet('Observe')][string]$Mode)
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
AND p.portfolio_id=1 AND p.receipt::jsonb->>'policyId'='PAPER_PAYTM_TEST_100S_V1'
AND (p.payload::jsonb->'terms'->>'expiresAt')::timestamptz-(p.payload::jsonb->'terms'->>'createdAt')::timestamptz=interval '100 seconds'
AND (k.name<>'EXPIRE' OR (p.receipt::jsonb->>'assessedAt')::timestamptz >= (p.payload::jsonb->'terms'->>'expiresAt')::timestamptz)
AND (k.name<>'ACCEPT' OR p.receipt::jsonb->>'quoteHash' ~ '^[a-f0-9]{64}$')
AND EXISTS(SELECT FROM public.paper_ledger_account a WHERE a.portfolio_id=1 AND a.revision=0 AND a.reserved=0 AND a.cash=a.opening_cash)
AND NOT EXISTS(SELECT FROM public.paper_order WHERE paper_portfolio_id=1)
AND NOT EXISTS(SELECT FROM public.paper_fill f JOIN public.paper_order o ON o.id=f.paper_order_id WHERE o.paper_portfolio_id=1)
AND NOT EXISTS(SELECT FROM public.paper_ledger_order WHERE portfolio_id=1)
AND NOT EXISTS(SELECT FROM public.paper_ledger_fill WHERE portfolio_id=1)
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

$rows=@(Get-PendingTelegramDelivery 'd842f865078146839d9206da1a15f76d' -RequireLockedRoles)
if(($rows.receipt -join '/') -cne 'ACCEPTED_EXECUTION_BLOCKED/REJECTED/EXPIRED' -or ($rows.delivery -join '/') -cne 'SENT/SENT/SENT'){throw 'RECEIPT_MISMATCH'}
$d=@(Get-Command docker.exe -CommandType Application)[0].Source
$engine=@('--host','npipe:////./pipe/docker_engine')
$id=@(& $d @engine ps -q --filter 'label=com.docker.compose.service=marketbrain-service')
if($LASTEXITCODE -or $id.Count -ne 1){throw 'IMAGE_IDENTITY'}
$image=& $d @engine inspect --format '{{.Image}}' $id[0]
if($LASTEXITCODE -or $image -cnotmatch '^sha256:[0-9a-f]{64}$'){throw 'IMAGE_IDENTITY'}
$file=Join-Path $env:TEMP ('mb-review-probe-'+[guid]::NewGuid().ToString('N')+'.jar')
try{
 [IO.File]::WriteAllBytes($file,[Convert]::FromBase64String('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'))
 $out=& $d @engine run --rm --pull never --network none --read-only --mount "type=bind,source=$file,target=/probe.jar,readonly" --entrypoint java $image '-Dloader.path=/probe.jar' '-Dloader.main=in.marketbrain.paper.PaytmReviewBoundaryProbe' -cp /app/app.jar org.springframework.boot.loader.launch.PropertiesLauncher
 if($LASTEXITCODE -or $out -cnotcontains 'FOUR_REVIEW_BOUNDARIES_PASSED'){throw 'DEPLOYED_POLICY_FAILED'}
}finally{[IO.File]::Delete($file)}
@{passed=$true;test='PAPER_RECEIPTS_LEDGER_AND_POLICY';ordersEnabled=$false;receipts=$rows;ledgerRevision=0;reservedCash=0;orders=0;fills=0;rolesLocked=$true;policyCases=@('valid','stale','zone','expiry');image=$image}|ConvertTo-Json -Depth 5|Set-Content -LiteralPath $ResultPath