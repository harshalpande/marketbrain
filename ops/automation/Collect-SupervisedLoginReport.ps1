#Requires -Version 7.2
# Fixed read-only job: return only the compact supervised login report, never credentials.
param([Parameter(Mandatory)][string]$ResultPath,[ValidateSet('Observe','Apply','FailureFixture')][string]$Mode='Observe')
$ErrorActionPreference='Stop'
$result=[ordered]@{version=1;test='SUPERVISED_LOGIN_REPORT_COLLECTION';passed=$false;ordersEnabled=$false;failure=$null}
try{
 if($Mode -ne 'Observe'){throw 'REPORT_OBSERVE_ONLY'}
 if(-not (Get-Command Get-DailySwingCounts -ErrorAction SilentlyContinue)){. "$PSScriptRoot/DailySwingCounts.ps1"}
 $result.dailySwing=Get-DailySwingCounts
 $news=Join-Path $env:LOCALAPPDATA 'MarketBrainMarketaux/latest.json'
 if([IO.File]::Exists($news)){
  try{
   $item=Get-Item -LiteralPath $news
   if($item.Length -gt 4096 -or $item.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'INVALID'}
   $n=Get-Content -Raw -LiteralPath $news|ConvertFrom-Json
   if($n.status -cnotmatch '^(COLLECTED|BUDGET_REACHED|PILOT_ENDED|RECENT_POLL|PROVIDER_PAUSED|MARKETAUX_[A-Z0-9_]{1,32})$' -or $n.day -cnotmatch '^\d{4}-\d{2}-\d{2}$'){throw 'INVALID'}
   $d=$n.today
   $v=@{status=$n.status;day=$n.day;observed=[long]$n.observed;requestsLast24h=[int]$n.requestsLast24h;timed=[int]$d.timedUnique;delaySecondsTotal=[long]$d.totalDelaySeconds}
   foreach($k in 'unique','duplicates','failures','maxDelaySeconds','watch_QUEUED','watch_FILTERED','watch_GROUPED','watch_UNAVAILABLE'){$v[$k]=[long]$d.$k}
   foreach($k in 'INVALID_URL','STALE_ARTICLE','PUBLICATION_TIME','SOURCE_URL','ENTITY_AMBIGUOUS','EXCHANGE','HEADLINE_UNCERTAIN','EVENT_UNSUPPORTED','MEMBERSHIP','SUBJECT_MISMATCH','ISSUER_EVENT_MATCH','CLASSIFICATION_FAILED','GROUPED_EVENT','invalid'){
    if($null -ne $d.$k){$v[$k]=[long]$d.$k}
   }
   foreach($ext in 'json','sent','sending','invalid','expired','unconfirmed'){
    if($n.delivery){$v["delivery_$ext"]=[int]$n.delivery.$ext}
   }
   $result.newsCoverage=$v
  }catch{$result.newsCoverage=@{status='REPORT_UNAVAILABLE'}}
 }
 $files=@(Get-ChildItem -LiteralPath 'C:\MarketBrainData\Review' -Filter 'paytm-supervised-*.json' -File|Where-Object {$_.Name -match '^paytm-supervised-(login|deployment|ledger)-[a-f0-9]{32}\.json$'}|Sort-Object LastWriteTimeUtc -Descending|Select-Object -First 1)
 if($files.Count -ne 1){throw 'SUPERVISED_REPORT_NOT_CREATED_YET'}
 $file=$files[0]
 for($index=0;$index -lt 2;$index++){
 if($file.Length -gt 16384 -or $file.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'REPORT_FILE_REJECTED'}
 $stream=$null;$reader=$null
 try{
  $stream=[IO.File]::Open($file.FullName,'Open','Read',([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
  if($stream.Length -gt 16384){throw 'REPORT_FILE_REJECTED'}
  $result.reportSha256=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream));$stream.Position=0
  $reader=[IO.StreamReader]::new($stream)
  $v=$reader.ReadToEnd()|ConvertFrom-Json
 }finally{if($reader){$reader.Dispose()};if($stream){$stream.Dispose()}}
 $props=$v.PSObject.Properties
 if($v.version -ne 1 -or $v.runId -cnotmatch '^[a-f0-9]{32}$' -or $v.ordersEnabled -ne $false){throw 'REPORT_SCOPE_REJECTED'}
 if($index -eq 1){
  if($v.runId -cne $batchId){throw 'PENDING_REPORT_ID_MISMATCH'}
  break
 }
 if($v.failure -cne 'SUPERVISED_PREVIOUS_BATCH_RECONCILIATION_REQUIRED'){break}
 $marker=Get-Item -LiteralPath (Join-Path $file.DirectoryName 'telegram-review.pending')
 if($marker.Attributes -band [IO.FileAttributes]::ReparsePoint -or $marker.Length -gt 128){throw 'PENDING_MARKER_INVALID'}
 if([IO.File]::ReadAllText($marker.FullName) -cnotmatch '^([a-f0-9]{32}) [0-9 :.\-+]+$'){throw 'PENDING_MARKER_INVALID'}
 $batchId=$Matches[1]
 $result.blockedRunId=$v.runId
 $file=Get-Item -LiteralPath (Join-Path $file.DirectoryName "paytm-supervised-login-$batchId.json")
 }
 $safe=[ordered]@{runId=$v.runId;ordersEnabled=$false}
 if($v.status -ceq 'SINGLE_SHARE_TELEGRAM_PAPER_RECONCILED'){
  $last=@($v.pilotReceipts)[-1]
  if($last.phase -cne 'RECONCILED' -or $last.run -cne $v.runId -or $last.ordersEnabled -ne $false){throw 'PILOT_RECEIPT_INVALID'}
  $safe.paperFill=@{}
  foreach($n in 'buyPaise','sellPaise','feesPaise','cashChangePaise','holding'){
   if($last.$n -isnot [long] -and $last.$n -isnot [int]){throw 'PILOT_AMOUNT_INVALID'}
   $safe.paperFill[$n]=$last.$n
  }
 }
 if($v.telegramReceipts){$t=@($v.telegramReceipts);if($t.Count -ne 3 -or @($t|Where-Object {$_ -isnot [string] -or $_ -cnotmatch '^[A-Z_]{1,64}$'}).Count){throw 'REPORT_RECEIPTS_INVALID'};$safe.telegramReceipts=$t}
 foreach($name in @('status','stage','failure','providerFailure','clockSource','applicationState')){
  $text=[string]$v.$name
  if($text -and $text -cnotmatch '^[A-Z0-9_]{1,100}$'){throw 'REPORT_FIELD_REJECTED'}
  $safe[$name]=$text
 }
 foreach($name in @('readAccessVerified','quotesTested','windowsClockGate','vpsAccuracyAssumed')){
  if($v.$name -isnot [bool]){throw 'REPORT_FIELD_REJECTED'};$safe[$name]=$v.$name
 }
 $safe.cleanup=@($v.cleanup|ForEach-Object {if($_ -cnotmatch '^[A-Z_]{1,80}$'){throw 'REPORT_FIELD_REJECTED'};$_})
 foreach($n in 'elapsedSeconds','clockHandoffMilliseconds'){if($null -ne $v.$n){$safe[$n]=[double]$v.$n}}
 if($v.gatewayTrace){$safe.gatewayTrace=@($v.gatewayTrace|Select-Object -Last 40|Where-Object {$_ -is [string] -and $_ -cmatch '^\d_\d{1,4}_[A-Z0-9_]{1,125}$'})}
 if($props['gatewayStartup']){
  $g=$v.gatewayStartup
  if($g.ready -isnot [bool] -or @($g.samples).Count -gt 20){throw 'REPORT_GATEWAY_REJECTED'}
  $safe.gatewayStartup=@{ready=$g.ready;samples=@($g.samples|ForEach-Object {
   if($_.phase -cnotmatch '^[A-Z_]{1,60}$' -or $_.taskState -cnotin @('Unknown','Disabled','Queued','Ready','Running') -or $_.newInstance -isnot [bool]){throw 'REPORT_GATEWAY_REJECTED'}
   @{seconds=[double]$_.seconds;newInstance=$_.newInstance;phase=[string]$_.phase;sequence=[long]$_.sequence;taskState=[string]$_.taskState;taskResult=[long]$_.taskResult}
  })}
 }
 if($props['identityBinding']){
  $b=$v.identityBinding
  if($b.status -cnotmatch '^[A-Z0-9_]{1,100}$' -or $b.reviewEligible -isnot [bool] -or $b.ordersEnabled -ne $false){throw 'REPORT_IDENTITY_REJECTED'}
  $safe.identityBinding=@{status=$b.status;reviewEligible=$b.reviewEligible;ordersEnabled=$false}
  if($b.PSObject.Properties['identity']){
   $x=$b.identity;$safe.identityBinding.identity=@{}
   $patterns=@{symbol='^[A-Z0-9][A-Z0-9&-]{0,29}$';securityId='^[1-9][0-9]{0,7}$';instrumentId='^[1-9][0-9]{0,18}$';isin='^[A-Z]{2}[A-Z0-9]{9}[0-9]$';snapshotId='^[a-f0-9-]{36}$';snapshotDate='^[0-9]{4}-[0-9]{2}-[0-9]{2}$';providerSha256='^[A-F0-9]{64}$';constituentSha256='^[A-F0-9]{64}$';basis='^UNIQUE_NSE_EQ_SYMBOL_BRIDGE$';membershipScope='^LATEST_PUBLISHED_FILE$'}
   foreach($n in $patterns.Keys){if([string]$x.$n -cnotmatch $patterns[$n]){throw 'REPORT_IDENTITY_REJECTED'};$safe.identityBinding.identity[$n]=$x.$n}
   if($x.providerIsinVerified -ne $false){throw 'REPORT_IDENTITY_REJECTED'};$safe.identityBinding.identity.providerIsinVerified=$false
  }
 }
 if($props['quoteBatch']){
  $x=$v.quoteBatch
  if($x.status -notin @('THREE_FRESH_MAPPED_QUOTES','FRESHNESS_PENDING') -or $x.passed -isnot [bool] -or $x.strictFreshRequired -isnot [bool] -or $x.ordersEnabled -ne $false -or $x.sampleCount -ne 3){throw 'REPORT_BATCH_REJECTED'}
  foreach($n in @('freshCount','staleCount','missingCount')){if([string]$x.$n -cnotmatch '^[0-3]$'){throw 'REPORT_BATCH_REJECTED'}}
  if(($x.freshCount+$x.staleCount+$x.missingCount) -ne 3 -or [string]$x.securityId -cnotmatch '^[1-9][0-9]{0,7}$'){throw 'REPORT_BATCH_REJECTED'}
  $safe.quoteBatch=@{status=$x.status;passed=$x.passed;strictFreshRequired=$x.strictFreshRequired;sampleCount=3;freshCount=[int]$x.freshCount;staleCount=[int]$x.staleCount;missingCount=[int]$x.missingCount;securityId=[int]$x.securityId;ordersEnabled=$false}
 }
 if($props['callbackReplay']){
  $x=$v.callbackReplay
  if($x.requested -isnot [bool] -or $x.verified -isnot [bool] -or $x.exchangeAttempts -ne 1){throw 'REPORT_REPLAY_REJECTED'}
  $safe.callbackReplay=@{requested=$x.requested;verified=$x.verified;exchangeAttempts=1}
 }
 $flags=@{transportFailure=@('gatewayStopped','transportRejected','sessionLocked','subsequentQuoteRejected');sessionRestart=@('authenticatedBeforeRestart','restartAttempted','sameContainer','startChanged','lockedAfterRestart','quoteRejected');sessionExpiry=@('quoteLimitRejected','authenticatedBeforeWait','expiryObserved','postExpiryQuoteRejected')}
 foreach($key in $flags.Keys){
  if(!$props[$key]){continue}
  $reason=@{transportFailure='REPORT_TRANSPORT_REJECTED';sessionRestart='REPORT_RESTART_REJECTED';sessionExpiry='REPORT_EXPIRY_REJECTED'}[$key]
  $x=$v.$key
  if($x.status -cnotmatch '^[A-Z_]{1,100}$' -or ($x.failure -and $x.failure -cnotmatch '^SUPERVISED_[A-Z_]{1,100}$') -or $x.ordersEnabled -ne $false){throw $reason}
  $row=[ordered]@{status=[string]$x.status;failure=[string]$x.failure;elapsedSeconds=[double]$x.elapsedSeconds;ordersEnabled=$false}
  foreach($n in @('passed')+$flags[$key]){if($x.$n -isnot [bool]){throw $reason};$row[$n]=$x.$n}
  if($key -eq 'sessionExpiry' -and ($row.elapsedSeconds -lt 0 -or $row.elapsedSeconds -gt 1800)){throw 'REPORT_EXPIRY_REJECTED'}
  $safe[$key]=$row
 }
 if($props['universeMatch']){
  $u=$v.universeMatch
  if($u.status -cnotmatch '^[A-Z_]{1,100}$' -or $u.ordersEnabled -ne $false -or $u.snapshotMatched -isnot [bool]){throw 'REPORT_UNIVERSE_REJECTED'}
  $safe.universeMatch=[ordered]@{status=[string]$u.status;snapshotMatched=$u.snapshotMatched;ordersEnabled=$false}
  $patterns=@{symbol='^[A-Z0-9][A-Z0-9&-]{0,29}$';snapshotId='^[a-f0-9-]{36}$';observedOn='^[0-9]{4}-[0-9]{2}-[0-9]{2}$';isin='^[A-Z]{2}[A-Z0-9]{9}[0-9]$';instrumentId='^[1-9][0-9]{0,18}$'}
  foreach($n in $patterns.Keys){if($u.PSObject.Properties[$n]){if([string]$u.$n -cnotmatch $patterns[$n]){throw 'REPORT_UNIVERSE_REJECTED'};$safe.universeMatch[$n]=$u.$n}}
  foreach($n in @('currentMembershipVerified','providerIsinVerified')){if($u.PSObject.Properties[$n]){if($u.$n -isnot [bool] -or $u.$n){throw 'REPORT_UNIVERSE_REJECTED'};$safe.universeMatch[$n]=$false}}
 }
 if($props['quoteMapping']){
  $m=$v.quoteMapping
  if($m.symbol -cnotmatch '^[A-Z0-9][A-Z0-9&-]{0,29}$' -or [string]$m.securityId -cnotmatch '^[1-9][0-9]{0,7}$' -or $m.sha256 -cnotmatch '^[A-F0-9]{64}$' -or $m.exchange -cne 'NSE' -or $m.series -cne 'EQ' -or $m.segment -cne 'E' -or $m.instrumentType -cne 'ES' -or $m.source -cne 'PAYTM_PUBLIC_EQUITY_MASTER' -or $m.localUniverseVerified -ne $false){throw 'REPORT_MAPPING_REJECTED'}
  $safe.quoteMapping=@{symbol=[string]$m.symbol;securityId=[int]$m.securityId;exchange='NSE';series='EQ';segment='E';instrumentType='ES';source='PAYTM_PUBLIC_EQUITY_MASTER';sha256=[string]$m.sha256;localUniverseVerified=$false}
 }
 if($props['quoteSamples']){
  if(@($v.quoteSamples).Count -gt 3){throw 'REPORT_FIELD_REJECTED'}
  $safe.quoteSamples=@($v.quoteSamples|ForEach-Object {
   $q=$_;$s=[ordered]@{}
   foreach($n in @('status','exchange','scripType','timestampEpoch')){
    if($q.PSObject.Properties[$n]){if([string]$q.$n -cnotmatch '^[A-Z0-9_]{1,100}$'){throw 'REPORT_FIELD_REJECTED'};$s[$n]=[string]$q.$n}
   }
   foreach($n in @('securityId','observedEpochMilliseconds','rawTradeTime','tradeEpochMilliseconds','ageMilliseconds','lastPrice')){
    if($q.PSObject.Properties[$n]){if($q.$n -is [string] -or $q.$n -is [bool] -or $null -eq $q.$n){throw 'REPORT_FIELD_REJECTED'};$s[$n]=[decimal]$q.$n}
   }
   foreach($n in @('fresh','mappingVerified','ordersEnabled')){if($q.$n -isnot [bool]){throw 'REPORT_FIELD_REJECTED'};$s[$n]=$q.$n}
   if($q.ordersEnabled -ne $false -or $q.mappingVerified -ne $false){throw 'REPORT_SCOPE_REJECTED'}
   $s
  })
 }
 if($props['failureLine']){$safe.failureLine=[int]$v.failureLine}
 if($props['deploymentAttempted']){$safe.deploymentAttempted=($v.deploymentAttempted -eq $true)}
 if($props['commands']){
  $safe.commands=@($v.commands|ForEach-Object {
   if($_.stage -cnotmatch '^[A-Z_]{1,60}$'){throw 'REPORT_FIELD_REJECTED'}
   @{stage=$_.stage;exitCode=[int]$_.exitCode;elapsedSeconds=[double]$_.elapsedSeconds}
  })
 }
 $result.report=$safe;$result.sourceFile=$file.Name
 if($safe.status -ceq 'PUBLISHER_OPERATOR_DEPLOYED_LOCKED'){
  $t=Invoke-RestMethod 'http://127.0.0.1:8080/api/v1/telegram/status' -NoProxy -MaximumRedirection 0 -TimeoutSec 8
  $channel=@{}
  foreach($key in @('enabled','configured','paired','privateChatOnly')){
   if($t.$key -isnot [bool]){throw 'TELEGRAM_STATUS_INVALID'}
   $channel[$key]=$t.$key
  }
  $channel.paper=($t.executionMode -ceq 'PAPER')
  $channel.longPolling=($t.transport -ceq 'LONG_POLLING')
  $channel.ready=($channel.Values -notcontains $false)
  $result.telegram=$channel
 }
 if($safe.stage -eq 'GATEWAY'){
  if(-not (Get-Command Get-SupervisedGatewayTaskObservation -ErrorAction SilentlyContinue)){. "$PSScriptRoot/SupervisedGatewayObservation.ps1"}
  $result.gatewayTaskObservation=Get-SupervisedGatewayTaskObservation
 }
 $result.status='REPORT_COLLECTED_NOT_AUTOMATICALLY_ACCEPTED'
 $result.passed=$true
}catch{$result.failure=if($_.Exception.Message -cmatch '^[A-Z_]+$'){$_.Exception.Message}else{'REPORT_COLLECTION_FAILED'}}
[IO.File]::WriteAllText($ResultPath,($result|ConvertTo-Json -Depth 6))
if(-not $result.passed){exit 1}
