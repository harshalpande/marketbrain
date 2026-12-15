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
