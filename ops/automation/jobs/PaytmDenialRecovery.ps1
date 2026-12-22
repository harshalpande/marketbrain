#requires -Version 7.5
param([string]$ResultPath,[ValidateSet('Observe')][string]$Mode)
$ErrorActionPreference='Stop'
$r=[ordered]@{passed=$false;ordersEnabled=$false}
try{
 $ids=@(docker.exe ps -aq --filter 'label=com.docker.compose.service=marketbrain-service')
 if($LASTEXITCODE -ne 0 -or $ids.Count -ne 1){throw 'CONTAINER_LOOKUP'}
 $id=$ids[0]
 $r.container=(docker.exe inspect --format '{{.State.Status}} {{.State.StartedAt}}' $id)
 $lines=@(docker.exe logs --since '2026-12-22T15:50:00+05:30' --until '2026-12-22T18:27:00+05:30' $id 2>&1)
 if($LASTEXITCODE -ne 0){throw 'LOG_READ_FAILED'}
 $r.windowLogCount=$lines.Count
 $r.scheduler=@($lines | ForEach-Object { if ([string]$_ -match '(Daily enrichment (?:is waiting for provider readiness|was not created|is already current|scheduling stopped safely|scheduler is enabled|run )[^\r\n]{0,160})'){ $Matches[1] } } | Select-Object -Last 12)
 $base='http://127.0.0.1:8080/api/v1/market-data/daily-enrichment'
 $r.latest=Invoke-RestMethod "$base/runs/latest" -NoProxy -TimeoutSec 20 | Select-Object targetDate,status,completedChunks,failedChunks
 $r.readinessNow=Invoke-RestMethod "$base/provider-readiness?targetDate=2026-12-22" -NoProxy -TimeoutSec 90 | Select-Object targetDate,status,checks
 $r.passed=$true
} catch {$r.errorType=$_.Exception.GetType().Name}
finally{[IO.File]::WriteAllText($ResultPath,($r|ConvertTo-Json -Depth 6))}
if(!$r.passed){exit 1}
