#Requires -Version 7.2
[CmdletBinding()]
param([switch]$Deploy, [string]$OutputDirectory = 'C:\MarketBrainData\Review')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$runId = '186755f6-e553-44d8-b792-1594a56c82b2'
$date = '2026-12-24'
$api = 'http://127.0.0.1:8080/api/v1/market-data'
$id = [guid]::NewGuid().ToString('N')
$null = New-Item -ItemType Directory -Force -Path $OutputDirectory
$path = Join-Path $OutputDirectory "daily-bosch-repair-$id.json"
$r = [ordered]@{status='REVIEW_REQUIRED'; stage='OBSERVE'; runId=$runId; targetDate=$date; failure=$null}
function Read-Run {
    $state = Invoke-RestMethod "$api/daily-enrichment/runs/status?runId=$runId" -NoProxy -TimeoutSec 30
    if ($state.runId -ne $runId -or $state.targetDate -ne $date -or $state.totalChunks -ne 500) {
        throw 'Unexpected run, date or chunk count.'
    }
    $state
}
function Read-Chunks([string]$stage) {
    $file = Join-Path $OutputDirectory "daily-chunks-$id-$stage.json"
    $json = & "$PSScriptRoot/GetDailyChunkObservation.ps1" -TradingDate $date -ResultPath $file
    $data = $json | ConvertFrom-Json
    if ($data.runId -ne $runId -or $data.targetDate -ne $date -or $data.memberCount -ne 500) {
        throw 'Chunk evidence belongs to a different run or universe.'
    }
    $data
}
try {
    $r.before = Read-Run
    if ($r.before.status -eq 'PARTIAL_FAILED') {
        $r.chunksBefore = Read-Chunks 'before'
        $issues = @($r.chunksBefore.issues)
        if ($r.chunksBefore.completed -ne 499 -or $r.chunksBefore.rejectedRows -ne 0 -or
            $r.chunksBefore.failedChunks -ne 1 -or $issues.Count -ne 1 -or
            $issues[0].symbol -cne 'BOSCHLTD' -or $issues[0].key -cne 'NSE_EQ|INE323A01026' -or
            $issues[0].error -cne 'PROVIDER_ERROR') { throw 'Current failure differs from the reviewed Bosch incident.' }
        if ($Deploy) {
            $r.stage = 'DEPLOY'
            & "$PSScriptRoot/DeployPaytmSupervised.ps1" -OutputDirectory $OutputDirectory
        }
        $r.stage = 'RETRY'
        Write-Host '[35%] Requesting one Bosch chunk for December 24.'
        $r.retry = Invoke-RestMethod -Method Post "$api/backfills/retry-split-chunk?jobId=$runId&targetDate=$date&symbol=BOSCHLTD" -NoProxy -TimeoutSec 30
        if ($r.retry.jobId -ne $runId -or $r.retry.retriedChunks -ne 1) { throw 'Unexpected retry response.' }
    }
    $r.stage = 'WAIT_FOR_WORKER'
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        $state = Read-Run
        $r.latest = $state
        if ($state.status -notin 'RUNNING','WAITING_FOR_CONNECTIVITY') { break }
        $pct = 40 + [int][math]::Min(50,$clock.Elapsed.TotalSeconds/6)
        Write-Progress -Activity 'Bosch daily repair' -Status $state.status -PercentComplete $pct
        Write-Host "[$pct%] $($state.status) | $($state.completedChunks)/500 completed"
        Start-Sleep -Seconds 5
    } while ($clock.Elapsed.TotalSeconds -lt 300)
    $r.stage = 'VERIFY_CANDLES'
    $r.after = Read-Chunks 'after'
    if ($r.after.status -ne 'COMPLETED' -or $r.after.completed -ne 500 -or $r.after.total -ne 500 -or
        $r.after.targetDateCandleCount -ne 500 -or $r.after.failedChunks -ne 0 -or $r.after.rejectedRows -ne 0) {
        throw "Coverage still incomplete. Inspect after.issues in $path."
    }
    $r.status = 'DAILY_500_CANDLES_VERIFIED'
} catch {
    $r.failure = $_.Exception.Message
    if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $r.detail = $_.ErrorDetails.Message }
    throw
} finally {
    $r | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath $path -Encoding utf8
    Write-Progress -Activity 'Bosch daily repair' -Completed
    Write-Host "[100%] $($r.status) | $path"
}
