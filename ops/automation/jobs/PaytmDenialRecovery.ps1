#requires -Version 7.5
param([string]$ResultPath,[ValidateSet('Observe')][string]$Mode)
$ErrorActionPreference='Stop'
$r=[ordered]@{passed=$false;ordersEnabled=$false}
try{
 $base='http://127.0.0.1:8080/api/v1'
 $a=Invoke-RestMethod "$base/features/daily-automation/status?targetDate=2026-12-22" -NoProxy -TimeoutSec 20
 $r.feature=$a|Select-Object targetDate,status,dailyRunId,lastErrorCode
 $id=[guid]::Parse($a.dailyRunId)
 $j=Invoke-RestMethod "$base/market-data/daily-enrichment/runs/status?runId=$id" -NoProxy -TimeoutSec 30
 if(([string]$j.targetDate) -ne '2026-12-22'){throw 'DATE_MISMATCH'}
 $r.collection=$j|Select-Object targetDate,status,completedChunks,totalChunks,failedChunks,rejectedRows
 $q=Invoke-RestMethod "$base/market-data/backfills/quality?jobId=$id&providerSpotCheck=false" -NoProxy -TimeoutSec 180
 $r.audit=$q|Select-Object qualityStatus,blockingInstrumentCount,missingProviderDataInstrumentCount,reviewInstrumentCount,duplicateRows,invalidRows,unresolvedFindingCount,truncatedFindingCount
 $r.findings=@($q.qualityFindings|Sort-Object @{Expression={$_.reviewStatus -eq 'UNRESOLVED'};Descending=$true}|Select-Object -First 15 symbol,findingDate,findingType,reviewStatus)
 $r.passed=$true
}catch{$r.errorType=$_.Exception.GetType().Name}
finally{[IO.File]::WriteAllText($ResultPath,($r|ConvertTo-Json -Depth 6))}
if(!$r.passed){exit 1}
