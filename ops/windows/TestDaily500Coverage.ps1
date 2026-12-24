#Requires -Version 7.2
[CmdletBinding()]
param(
    [switch]$Deploy,
    [datetime]$VerifyTradingDate,
    [string]$OutputDirectory = 'C:\MarketBrainData\Review'
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($Deploy -and $PSBoundParameters.ContainsKey('VerifyTradingDate')) {
    throw 'Run deployment before collection, or verify a completed trading date separately.'
}
$base = 'http://127.0.0.1:8080/api/v1'
$clock = [Diagnostics.Stopwatch]::StartNew()
$report = [ordered]@{ status = 'REVIEW_REQUIRED'; stage = 'START'; failure = $null }
$null = New-Item -ItemType Directory -Force -Path $OutputDirectory
$path = Join-Path $OutputDirectory ("daily-500-coverage-{0}.json" -f [guid]::NewGuid().ToString('N'))
function Read-DatedChunkEvidence([string]$TradingDate) {
    $report.chunkReport = Join-Path $OutputDirectory ("daily-chunks-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $json = & "$PSScriptRoot/GetDailyChunkObservation.ps1" -TradingDate $TradingDate -CurrentUniverse -ResultPath $report.chunkReport
    return ($json | ConvertFrom-Json)
}
try {
    if ($Deploy) {
        $report.stage = 'DEPLOY'
        & "$PSScriptRoot/DeployPaytmSupervised.ps1" -OutputDirectory $OutputDirectory
    }
    if ($PSBoundParameters.ContainsKey('VerifyTradingDate')) {
        $date = $VerifyTradingDate.ToString('yyyy-MM-dd')
        $report.targetDate = $date
        $report.stage = 'TARGET_DATE_COVERAGE'
        Write-Host "[50%] Reading completed chunks and distinct target-date candles for $date."
        Write-Progress -Activity 'Daily collection verification' -Status $date -PercentComplete 50
        $chunk = $null
        try {
            $r = Invoke-RestMethod "$base/features/daily-automation-preview?targetDate=$date" -NoProxy -TimeoutSec 900
            $memberCount = $r.featureInstrumentCount
        } catch [Microsoft.PowerShell.Commands.HttpResponseException] {
            $report.previewHttpStatus = [int]$_.Exception.Response.StatusCode
            if ($report.previewHttpStatus -ne 409) { throw }
            $chunk = Read-DatedChunkEvidence $date
            $report.chunk = $chunk
            if ($chunk.status -eq 'NO_DAILY_RUN') {
                $report.status = 'NO_DAILY_RUN_FOR_DATE'
                Write-Warning "No daily job is recorded for $date in the current NIFTY 500 snapshot. Check the daily collection alert."
                return
            }
            # The feature preview can conflict independently of persisted candle coverage.
            $memberCount = $chunk.memberCount
            $r = [pscustomobject]@{
                targetDate=$chunk.targetDate; dailyRunId=$chunk.runId; dailyRunStatus=$chunk.status
                totalChunks=$chunk.total; completedChunks=$chunk.completed; failedChunks=$chunk.failedChunks
                rejectedRows=$chunk.rejectedRows; targetDateCandleCount=$chunk.targetDateCandleCount
                dailyQualityStatus='FEATURE_PREVIEW_UNAVAILABLE'
                eligibleCount=$null; insufficientHistoryCount=$null; failedCheckpoints=@('FEATURE_PREVIEW_HTTP_409')
            }
        }
        $report.result = $r | Select-Object targetDate,dailyRunId,dailyRunStatus,totalChunks,completedChunks,failedChunks,rejectedRows,targetDateCandleCount,dailyQualityStatus,eligibleCount,insufficientHistoryCount,failedCheckpoints
        if ($r.targetDate -eq $date -and $r.dailyRunStatus -in 'CREATED','RUNNING','WAITING_FOR_CONNECTIVITY') {
            $report.status = 'DAILY_COLLECTION_PENDING'
            Write-Warning "$date run is $($r.dailyRunStatus), $($r.completedChunks)/$($r.totalChunks) chunks completed."
            return
        }
        if ($r.targetDate -ne $date -or $r.dailyRunStatus -ne 'COMPLETED' -or $r.totalChunks -lt 1 -or
            $r.completedChunks -ne $r.totalChunks -or $r.failedChunks -ne 0 -or $r.rejectedRows -ne 0 -or
            $r.targetDateCandleCount -ne 500 -or $memberCount -ne 500) {
            if ($null -eq $chunk) { $report.chunk = Read-DatedChunkEvidence $date }
            foreach ($issue in @($report.chunk | Select-Object -ExpandProperty issues -ErrorAction SilentlyContinue | Select-Object -First 10)) {
                Write-Warning "$($issue.symbol): $($issue.status), key=$($issue.key), attempts=$($issue.attempts), error=$($issue.error)"
            }
            throw "Coverage incomplete for $date. See counts and instrument issues in $path."
        }
        $report.status = 'DAILY_500_CANDLES_VERIFIED'
        Write-Host ("Coverage {0}/500 | completed chunks {1}/{2} | database quality {3}" -f
            $r.targetDateCandleCount, $r.completedChunks, $r.totalChunks, $report.result.dailyQualityStatus)
        if ($report.result.failedCheckpoints) {
            Write-Warning ("Downstream checks requiring review: " + ($report.result.failedCheckpoints -join ', '))
        }
    } else {
        $report.stage = 'PLAN'
        Write-Host '[85%] Checking the running application scheduler and the effective JSWDULUX daily key.'
        Write-Progress -Activity 'Daily collection verification' -Status 'Read-only preview' -PercentComplete 85
        $p = Invoke-RestMethod "$base/market-data/daily-enrichment/preview" -NoProxy -TimeoutSec 180
        $rows = @($p.instruments | Where-Object symbol -CEQ 'JSWDULUX')
        $report.plan = $p | Select-Object targetDate,instrumentCount,blockedInstruments,schedulerEnabled,workerEnabled,schedulerCron
        $report.jswDulux = $rows
        if ([datetime]$p.targetDate -ge [datetime]'2026-12-23') {
            $bosch = @($p.instruments | Where-Object symbol -CEQ 'BOSCHLTD')
            $report.bosch = $bosch
            if ($bosch.Count -ne 1 -or $bosch[0].providerInstrumentKey -cne 'NSE_EQ|INE323A01034' -or
                !$bosch[0].requestedFrom -or [datetime]$bosch[0].requestedFrom -lt [datetime]'2026-12-23') {
                throw 'BOSCHLTD successor key or catch-up range requires review.'
            }
        }
        if ($p.instrumentCount -ne 500 -or $p.blockedInstruments -ne 0 -or !$p.schedulerEnabled -or !$p.workerEnabled -or
            $rows.Count -ne 1 -or $rows[0].providerInstrumentKey -cne 'NSE_EQ|INE133A01029' -or
            !$rows[0].requestedFrom -or [datetime]$rows[0].requestedFrom -lt [datetime]'2026-10-22') {
            throw 'The daily plan, scheduled worker, or successor mapping requires review.'
        }
        $report.status = 'DAILY_500_PLAN_VERIFIED'
    }
} catch {
    $report.failure = $_.Exception.Message
    throw
} finally {
    $report.elapsedSeconds = [math]::Round($clock.Elapsed.TotalSeconds,1)
    $report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $path -Encoding utf8
    Write-Progress -Activity 'Daily collection verification' -Completed
    Write-Host "[100%] $($report.status) | $path"
}
