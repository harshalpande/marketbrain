# Counts for today's immutable paper report. Per-instrument facts stay on the spare laptop.
function Get-DailySwingCounts([string]$Directory='C:\MarketBrainData\Review\daily-swing-shadow',
                             [DateTimeOffset]$Now=[DateTimeOffset]::UtcNow){
 $day=$Now.ToOffset([TimeSpan]::FromMinutes(330)).ToString('yyyy-MM-dd',[cultureinfo]::InvariantCulture)
 $invalid=@{day=$day;status='REPORT_UNAVAILABLE'}
 try{
  foreach($path in @($Directory,(Join-Path $Directory "$day.json"))){
   $item=Get-Item -LiteralPath $path -ErrorAction Stop
   if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){return $invalid}
  }
  if($item.PSIsContainer -or $item.Length -gt 8MB){return $invalid}
  $report=[IO.File]::ReadAllText($item.FullName)|ConvertFrom-Json -AsHashtable -ErrorAction Stop
  if($report.version -cne 'DAILY_SMA20_SHADOW_V1' -or $report.day -cne $day -or
     $report.ordersEnabled -isnot [bool] -or $report.ordersEnabled -or
     $report.items -isnot [Collections.IDictionary] -or $report.items.Count -lt 500){return $invalid}
  $counts=@{BUY=0;SELL=0;HOLD=0;EXCLUDED=0}
  foreach($row in $report.items.Values){
   $decision=$row.assessment.decision
   if($decision -isnot [string] -or $decision -cnotin 'BUY','SELL','HOLD','EXCLUDED'){return $invalid}
   $counts[$decision]++
  }
  return @{day=$day;status='ASSESSED';total=$report.items.Count;decisions=$counts}
 }catch [Management.Automation.ItemNotFoundException]{
  $pending=@{day=$day;status='AWAITING_REPORT';featureStatus='UNAVAILABLE'}
  try{
   $feature=Invoke-RestMethod -Uri "http://127.0.0.1:8080/api/v1/features/daily-automation/status?targetDate=$day" -NoProxy -MaximumRedirection 0 -TimeoutSec 5 -ErrorAction Stop
   if($feature.targetDate -ceq $day -and $feature.status -cmatch '^[A-Z_]{1,40}$'){
    $pending.featureStatus=$feature.status
    if($feature.lastErrorCode -cmatch '^[A-Z0-9_]{1,64}$'){$pending.featureError=$feature.lastErrorCode}
   }
  }catch{}
  if($pending.featureStatus -eq 'NOT_SCHEDULED'){
   $pending.enrichment=Get-DailyEnrichmentObservation $day
  }
  return $pending
 }
 catch{return $invalid}
}

function Get-DailyEnrichmentObservation([string]$Day){
 $base='http://127.0.0.1:8080/api/v1/market-data/daily-enrichment'
 $result=@{latestStatus='UNAVAILABLE';logStatus='UNAVAILABLE'}
 try{
  $run=Invoke-RestMethod -Uri "$base/runs/latest" -NoProxy -MaximumRedirection 0 -TimeoutSec 5 -ErrorAction Stop
  if($run.targetDate -cmatch '^\d{4}-\d{2}-\d{2}$' -and $run.status -cmatch '^[A-Z_]{1,40}$'){
   $result.latestDay=$run.targetDate
   $result.latestStatus=$run.status
   $result.completedChunks=[int]$run.completedChunks
   $result.failedChunks=[int]$run.failedChunks
   $result.schedulerEnabled=$run.schedulerEnabled
   $result.workerEnabled=$run.workerEnabled
   if($run.targetDate -ceq $Day -and $run.failedChunks -gt 0 -and $run.runId -as [guid]){
    $rows=Invoke-RestMethod -Uri "http://127.0.0.1:8080/api/v1/market-data/backfills/instruments?jobId=$($run.runId)" -NoProxy -MaximumRedirection 0 -TimeoutSec 5 -ErrorAction Stop
    $result.failedSymbols=@($rows | Where-Object {$_.failedChunks -gt 0 -and $_.symbol -cmatch '^[A-Z0-9&.-]{1,30}$'} | Select-Object -First 10 -ExpandProperty symbol)
   }
  }
 }catch{}
 try{
  $ids=@(docker.exe ps -q --filter 'label=com.docker.compose.service=marketbrain-service' 2>$null)
  if($LASTEXITCODE -ne 0 -or $ids.Count -ne 1 -or $ids[0] -cnotmatch '^[a-f0-9]{12}$'){return $result}
  $events=@{}
  docker.exe logs --since "${Day}T15:55:00+05:30" --until "${Day}T18:15:00+05:30" --tail 3000 $ids[0] 2>&1 | ForEach-Object {
   $line=[string]$_
   $reason=switch -Regex ($line){
    "Daily enrichment is waiting for provider readiness for ${Day}: (READY|WAITING_FOR_TARGET_DATE|PROVIDER_CHECK_FAILED)" {$Matches[1];break}
    'Daily enrichment scheduling stopped safely:' {'SCHEDULER_EXCEPTION';break}
    'Daily enrichment was not created because .* instruments are blocked' {'INSTRUMENTS_BLOCKED';break}
    'Daily enrichment scheduler is enabled but .* worker is disabled' {'WORKER_DISABLED';break}
    "Daily enrichment is already current through ${Day}" {'ALREADY_CURRENT';break}
   }
   if($reason){$events[$reason]=1+[int]$events[$reason]}
  }
  if($LASTEXITCODE -eq 0){$result.logStatus='CHECKED';$result.events=$events}
 }catch{}
 return $result
}
