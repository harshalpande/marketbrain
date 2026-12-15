#Requires -Version 7.2
$ErrorActionPreference='Stop'
$at=1800000000000L
$path=[IO.Path]::GetTempFileName()
$testCount=0
function Check($action,$change,$baseline,$filtered,$reason){
 $o=@{mode='PAPER';strategyVersion='fixture';strategyAction=$action;isin='INE002A01018';assessedAt=$at;strategyObservedAt=$at-1000;validUntil=$at+30000
  quoteAt=$at-15000;riskPassed=$true;heldShares=1;news=@{isin='INE002A01018';decision='WATCH';publishedAt=$at-60000;firstSeen=$at-20000
  corroboratedAt=$at-100;evidenceRef='reviewed-fixture';direction='FAVOURABLE'}}
 & $change $o
 [IO.File]::WriteAllText($path,($o|ConvertTo-Json -Depth 4))
 $r=& "$PSScriptRoot/ComparePaperNewsObservation.ps1" $path
 if($r.baseline -cne $baseline -or $r.withNews -cne $filtered -or $r.reason -cne $reason -or $r.ordersEnabled){throw "Unexpected result for $reason"}
 $script:testCount++
}
try{
 Check BUY {} BUY BUY NEWS_SUPPORTS_STRATEGY
 Check SELL {param($o)$o.news.direction='ADVERSE'} SELL SELL NEWS_SUPPORTS_STRATEGY
 Check HOLD {} HOLD HOLD STRATEGY_HOLD
 Check BUY {param($o)$o.quoteAt--} HOLD HOLD QUOTE_UNUSABLE
 Check BUY {param($o)$o.quoteAt=$at+1} HOLD HOLD QUOTE_UNUSABLE
 Check BUY {param($o)$o.riskPassed=$false} HOLD HOLD RISK_UNVERIFIED
 Check BUY {param($o)$o.validUntil=$at} HOLD HOLD STRATEGY_EXPIRED
 Check SELL {param($o)$o.heldShares=0} HOLD HOLD HOLDING_UNVERIFIED
 Check BUY {param($o)$o.news.firstSeen=$at+1} BUY HOLD NEWS_TIME_UNUSABLE
 Check BUY {param($o)$o.news.corroboratedAt=$at+1} BUY HOLD CORROBORATION_UNAVAILABLE
 Check BUY {param($o)$o.news.isin='INE000A01011'} BUY HOLD NO_MATCHED_WATCH
 Check SELL {} SELL HOLD DIRECTION_UNSUPPORTED
 Check BUY {param($o)$o.news=$null} BUY HOLD NO_MATCHED_WATCH
 Write-Host "NEWS_SHADOW_REPLAY_VERIFIED | $testCount comparisons passed"
}finally{[IO.File]::Delete($path)}
