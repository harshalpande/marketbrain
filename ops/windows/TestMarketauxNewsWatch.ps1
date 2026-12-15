#Requires -Version 7.2
$ErrorActionPreference='Stop'
. "$PSScriptRoot/MarketauxNewsWatch.ps1"
$item=@{title='Reliance Industries posts quarterly profit';entities=@(@{symbol='RELIANCE.NS';country='in'})}
$now=1797370000L
$universe={@{checked=$now;members=@{RELIANCE=@{name='Reliance Industries Limited';series='EQ';isin='INE002A01018'}}}}
function Candidate([long]$age=10){Get-NewsWatchCandidate $item ([uri]'https://publisher.example/story') ($now-$age) $now $universe}
if((Candidate).event -ne 'EARNINGS'){throw 'Earnings missed'}
if(Candidate 3601){throw 'Stale item accepted'}
$item.title='RELIANCE wins major contract'
if((Candidate).event -ne 'CONTRACT_AWARD'){throw 'Award missed'}
foreach($title in 'RELIANCE may win contract','RELIANCE wins contract dispute','Different company posts profit','RELIANCE receives contract cancellation notice'){
 $item.title=$title
 if(Candidate){throw "Unexpected WATCH for $title"}
}
$item.title='RELIANCE posts profit'
$item.entities+=@{country='in';symbol='OTHER.NS'}
if(Candidate){throw 'Multi-entity story accepted'}
Write-Host 'NEWS_WATCH_CLASSIFICATION_VERIFIED'
$labelled=@(
 @{headline='RELIANCE wins construction contract';watch=$true},
 @{headline='Reliance Industries posts quarterly loss';watch=$true},
 @{headline='RELIANCE secures INR 500 crore contract';watch=$true},
 @{headline='RELIANCE receives purchase order';watch=$true},
 @{headline='RELIANCE receives tax assessment order';watch=$false},
 @{headline='RELIANCE receives invitation to bid for contract';watch=$false},
 @{headline='RELIANCE wins safety award for contract work';watch=$false},
 @{headline='RELIANCE receives contract proposal';watch=$false},
 @{headline='RELIANCE receives dividend as another issuer wins construction contract';watch=$false},
 @{headline='RELIANCE may win construction contract';watch=$false},
 @{headline='RELIANCE receives court order';watch=$false},
 @{headline='RELIANCE denies winning contract';watch=$false},
 @{headline='Another company reports quarterly profit';watch=$false},
 @{headline='RELIANCE wins contract dispute';watch=$false},
 @{headline='RELIANCE receives contract cancellation notice';watch=$false}
)
$item.entities=@(@{symbol='RELIANCE.NS';country='in'})
$correctWatch=0;$falseWatch=0;$missed=0;$correctSkip=0
foreach($case in $labelled){
 $item.title=$case.headline
 $watch=[bool](Candidate)
 if($watch){if($case.watch){$correctWatch++}else{$falseWatch++}}
 elseif($case.watch){$missed++}else{$correctSkip++}
}
Write-Host "Labelled fixtures: correct WATCH=$correctWatch, false WATCH=$falseWatch, missed=$missed, correct SKIP=$correctSkip"
if($falseWatch -or $missed){throw 'LABELLED_NEWS_MISMATCH'}

# Exercise the same poll, queue and report paths as the scheduled task, with offline inputs.
. "$PSScriptRoot/MarketauxCoverage.ps1"
$root=Join-Path ([IO.Path]::GetTempPath()) ('news-audit-'+[guid]::NewGuid().ToString('N'))
$inbox=Join-Path $root 'news-watch'
$null=[IO.Directory]::CreateDirectory($root)
try{
 $state=Get-MarketauxState $root $now
 $state.pilotStart=$now
 Write-MarketauxJson (Join-Path $root 'coverage.json') $state
 $members=(& $universe).members
 foreach($i in 1..499){$members["FIX$i"]=@{series='EQ'}}
 Write-MarketauxJson (Join-Path $root 'nifty-watch-members.json') @{checked=$now;members=$members}
 $pollTime=$now
 $publication=[DateTimeOffset]::FromUnixTimeSeconds($now).ToString('o')
 $stories=@(
  @{title='RELIANCE reports consolidated quarterly net profit of INR 125 crore versus INR 100 crore in the same quarter last year';url='https://publisher.example/results';published_at=$publication;entities=@(@{symbol='RELIANCE.NS';country='in'})},
  @{title='RELIANCE denies winning contract';url='https://publisher.example/denial';published_at=$publication;entities=@(@{symbol='RELIANCE.NS';country='in'})},
  @{url='invalid'}
 )
 $classify={param($article,$link,$pub,$seenAt,$audit) Submit-NewsWatch $article $link $pub $seenAt $root $inbox $audit}
 $report=Invoke-MarketauxPoll $root {$stories} -Clock {$pollTime} -NewsWatch $classify -WatchInbox $inbox
 if($report.today.ISSUER_EVENT_MATCH -ne 1 -or $report.today.HEADLINE_UNCERTAIN -ne 1 -or $report.today.INVALID_URL -ne 1 -or $report.delivery.json -ne 1){throw 'POLL_OUTCOMES_FAILED'}
 $state=Get-MarketauxState $root $now
 $row=@($state.articles.Values|Where-Object {$_.audit.decision -eq 'WATCH'})[0]
 if($row.audit.ruleVersion -ne 2 -or $row.audit.comparison.changePct -ne 25 -or !$row.audit.deliveryId -or $row.firstSeen -ne $now -or $state.invalidItems.Count -ne 1){throw 'AUDIT_FIELDS_FAILED'}
 $claim=Join-Path $inbox $row.audit.deliveryId
 [IO.File]::Move("$claim.json","$claim.sent")
 $pollTime+=901
 $report=Invoke-MarketauxPoll $root {$stories[0]} -Clock {$pollTime} -NewsWatch $classify -WatchInbox $inbox
 $row=@((Get-MarketauxState $root $now).articles.Values|Where-Object {$_.audit.decision -eq 'WATCH'})[0]
 if($row.firstSeen -ne $now -or $row.repeatCount -ne 1 -or $report.delivery.sent -ne 1 -or $report.today.watch_QUEUED -ne 1){throw 'REPLAY_FAILED'}
 foreach($title in 'RELIANCE reports quarterly net profit of INR 125 crore versus INR 100 crore in the same quarter last year','RELIANCE reports consolidated quarterly net profit of INR 125 crore versus INR 100 crore last quarter'){
  $stories[0].title=$title;$audit=@{}
  $null=Get-NewsWatchCandidate $stories[0] ([uri]$stories[0].url) $now $now $universe $audit
  if($audit.comparison -ne 'UNAVAILABLE'){throw 'NONCOMPARABLE_EARNINGS'}
 }
 Write-Host 'NEWS_AUDIT_REPLAY_AND_DELIVERY_VERIFIED'
}finally{
 if((Split-Path $root -Parent) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or (Split-Path $root -Leaf) -notmatch '^news-audit-[a-f0-9]{32}$'){throw 'Fixture path mismatch'}
 Remove-Item -LiteralPath $root -Recurse
}
