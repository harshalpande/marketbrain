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
  return $pending
 }
 catch{return $invalid}
}
