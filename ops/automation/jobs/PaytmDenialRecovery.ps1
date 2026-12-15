param([string]$ResultPath,[ValidateSet('Observe')][string]$Mode)
$ErrorActionPreference='Stop'
$p='C:\MarketBrainData\Review\paytm-scheduled-signing-20261215-124226-9f9bc9dd79b54e61aa044166f35b9f69.json'
$f=Get-Item -LiteralPath $p
if($f.Length -gt 65536 -or $f.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'REPORT_INVALID'}
$v=Get-Content -LiteralPath $p -Raw|ConvertFrom-Json
if($v.runId -cne '9f9bc9dd79b54e61aa044166f35b9f69' -or $v.ordersEnabled -ne $false){throw 'REPORT_INVALID'}
$d=$v.failureDetails
@{test='SCHEDULED_SIGNING_FAILURE_DETAILS';passed=$true;ordersEnabled=$false;line=[int]$d.line;hresult=[long]$d.hresult;type=if($d.type -cmatch '^[A-Za-z]{1,80}$'){$d.type};registered=[bool]$v.taskRegistered;supplied=[bool]$v.schedulerPasswordSupplied;retainedCount=@($v.existingProbes).Count}|ConvertTo-Json|Set-Content -LiteralPath $ResultPath