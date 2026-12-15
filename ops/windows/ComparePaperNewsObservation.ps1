#Requires -Version 7.2
<#
Replay one recorded paper strategy observation against its contemporaneous news evidence.
The baseline action is the output of the independent strategy after its own risk checks.
All timestamps are Unix milliseconds. This command returns a comparison to stdout.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ObservationPath)
$ErrorActionPreference='Stop'
$file=Get-Item -LiteralPath $ObservationPath
if($file.Length -gt 32768){throw 'Observation exceeds 32 KiB'}
$o=Get-Content -Raw -LiteralPath $file.FullName | ConvertFrom-Json -AsHashtable
function Test-Epoch($value){return (($value -is [long] -or $value -is [int]) -and $value -gt 0)}
if($o.mode -cne 'PAPER' -or $o.isin -cnotmatch '^IN[A-Z0-9]{9}[0-9]$' -or
   $o.strategyAction -cnotin 'BUY','SELL','HOLD' -or !(Test-Epoch $o.assessedAt) -or
   $o.strategyVersion -isnot [string] -or !$o.strategyVersion.Trim()){throw 'Invalid baseline observation'}
$at=$o.assessedAt
$n=$o.news
$reason=if($o.strategyAction -ceq 'HOLD'){'STRATEGY_HOLD'}
 elseif(!(Test-Epoch $o.strategyObservedAt) -or $o.strategyObservedAt -gt $at){'STRATEGY_TIME_UNVERIFIED'}
 elseif(!(Test-Epoch $o.validUntil) -or $o.validUntil -le $at){'STRATEGY_EXPIRED'}
 elseif(!(Test-Epoch $o.quoteAt) -or $o.quoteAt -gt $at -or $at-$o.quoteAt -gt 15000){'QUOTE_UNUSABLE'}
 elseif($o.riskPassed -isnot [bool] -or !$o.riskPassed){'RISK_UNVERIFIED'}
 elseif($o.strategyAction -ceq 'SELL' -and (($o.heldShares -isnot [int] -and $o.heldShares -isnot [long]) -or $o.heldShares -lt 1)){'HOLDING_UNVERIFIED'}
 else{'BASELINE_ELIGIBLE'}
$baseline=if($reason -ceq 'BASELINE_ELIGIBLE'){$o.strategyAction}else{'HOLD'}
if($reason -ceq 'BASELINE_ELIGIBLE'){
 $reason=if(!$n -or $n.isin -cne $o.isin -or $n.decision -cne 'WATCH'){'NO_MATCHED_WATCH'}
  elseif(!(Test-Epoch $n.publishedAt) -or !(Test-Epoch $n.firstSeen) -or $n.firstSeen -lt $n.publishedAt -or
   $n.firstSeen -gt $at -or $at-$n.publishedAt -gt 3600000){'NEWS_TIME_UNUSABLE'}
  elseif(!(Test-Epoch $n.corroboratedAt) -or $n.corroboratedAt -gt $at -or
   [string]::IsNullOrWhiteSpace($n.evidenceRef)){'CORROBORATION_UNAVAILABLE'}
  elseif(($baseline -ceq 'BUY' -and $n.direction -ceq 'FAVOURABLE') -or
   ($baseline -ceq 'SELL' -and $n.direction -ceq 'ADVERSE')){'NEWS_SUPPORTS_STRATEGY'}
  else{'DIRECTION_UNSUPPORTED'}
}
[pscustomobject]@{version=1;mode='SHADOW';isin=$o.isin;assessedAt=$at;strategyVersion=$o.strategyVersion
 baseline=$baseline;withNews=$(if($reason -ceq 'NEWS_SUPPORTS_STRATEGY'){$baseline}else{'HOLD'})
 reason=$reason;ordersEnabled=$false}
