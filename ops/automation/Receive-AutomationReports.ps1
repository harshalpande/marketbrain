#requires -Version 7.5
[CmdletBinding()]
param()
. "$PSScriptRoot/Automation.Common.ps1"
$root = Join-Path $env:LOCALAPPDATA 'MarketBrainAutomation'
$config = Get-AutomationConfig (Join-Path $root 'controller.dpapi')
if ($config.role -ne 'controller') { throw 'Controller pairing required.' }
$queue = Join-Path $root 'collection'
$reports = Join-Path $root 'reports'
$null = New-Item -ItemType Directory -Force -Path $queue,$reports
$status = @{ checkedUtc=[DateTimeOffset]::UtcNow.ToString('o'); state='IDLE'; collected=0 }
try {
    foreach ($item in (Get-ChildItem -LiteralPath $queue -Filter '*.json' | Sort-Object LastWriteTime)) {
        $request = Get-Content -LiteralPath $item.FullName -Raw | ConvertFrom-Json -DateKind String
        $id = ([guid]$request.id).ToString()
        if ($item.BaseName -cne $id) { throw 'Unexpected receipt identity.' }
        $status.jobId = $id
        $job = (Invoke-AutomationApi $config '/result' @{id=$id}).job
        if ($null -eq $job) {
            $age = [DateTimeOffset]::UtcNow - [DateTimeOffset]::Parse($request.createdUtc)
            if ($request.kind -ceq 'diagnostic' -and $age.TotalHours -ge 0 -and $age.TotalHours -lt 24) {
                $job = (Invoke-AutomationApi $config '/submit' @{id=$id;kind='diagnostic'}).job
            } else {
                $status.state='SUBMISSION_UNCONFIRMED'
                continue
            }
        }
        if ($job.id -cne $id -or $job.kind -cne $request.kind) { throw 'Unexpected relay result identity.' }
        if ($job.state -in 'SUCCEEDED','FAILED','INTERRUPTED','CANCELLED') {
            Write-AutomationControllerReport (Join-Path $reports "$id.json") $job
            Remove-Item -LiteralPath $item.FullName -ErrorAction SilentlyContinue
            $status.collected++
        } else {
            $status.state=$job.state
        }
    }
} catch {
    $status.state='RETRY_PENDING'
    $status.error=$_.Exception.Message
    throw
} finally {
    Write-AutomationState (Join-Path $root 'controller-collection-status.json') $status
}
