#requires -Version 7.5
param([Parameter(Mandatory)][string]$ResultPath,[ValidateSet('Observe','Apply')][string]$Mode='Observe',
 [ValidateSet('67c3f9ca864e47c5bd3dfbaf8b1169af','cf37f016912546b38eaf240fa8886314')][string]$Batch='67c3f9ca864e47c5bd3dfbaf8b1169af')
$ErrorActionPreference='Stop'
. "$PSScriptRoot/PendingTelegramDelivery.ps1"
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
