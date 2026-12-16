#Requires -Version 7.2
# Capture one independent strategy assessment, using only the completed collector
# state available when this command reads it. No broker or notification access.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AssessmentPath,
      [string]$CoveragePath=(Join-Path $env:LOCALAPPDATA 'MarketBrainMarketaux/coverage.json'),
      [string]$Directory='C:\MarketBrainData\Review\news-shadow')
$ErrorActionPreference='Stop'
$assessment=Get-Content -Raw -LiteralPath $AssessmentPath|ConvertFrom-Json -AsHashtable
if($assessment.mode -cne 'PAPER' -or $assessment.assessmentId -cnotmatch '^[a-f0-9]{32}$'){throw 'Expected a PAPER assessment and a stable assessmentId'}
$null=[IO.Directory]::CreateDirectory($Directory)
$target=Join-Path $Directory ($assessment.assessmentId+'.json')
$row=[ordered]@{}
foreach($key in 'assessmentId','mode','isin','assessedAt','strategyVersion','strategyAction','strategyObservedAt','validUntil','quoteAt','quotePrice','heldShares','riskPassed'){
 $row[$key]=$assessment[$key]
}
if($row.strategyAction -cin 'BUY','SELL' -and ($row.quotePrice -isnot [ValueType] -or $row.quotePrice -is [bool] -or [decimal]$row.quotePrice -le 0)){throw 'Directional assessment requires a positive observed price'}
$inputHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes(($row|ConvertTo-Json -Compress))))
function Read-Captured {
 $saved=Get-Content -LiteralPath $target -Raw|ConvertFrom-Json
 if($saved.assessmentHash -cne $inputHash){throw 'Assessment ID reused with different facts'}
 return $saved
}
if([IO.File]::Exists($target)){return Read-Captured}
$state=Get-Content -Raw -LiteralPath $CoveragePath|ConvertFrom-Json -AsHashtable
if($state.version -ne 1 -or $state.articles -isnot [Collections.IDictionary]){throw 'Collector state unavailable'}
$row.news=$null
# Strictly earlier seconds avoid assuming millisecond precision in the news feed.
$matches=@($state.articles.Values|Where-Object {
 $_.audit.decision -ceq 'WATCH' -and $_.audit.isin -ceq $row.isin -and
 $_.published -gt 0 -and $_.published -le $_.firstSeen -and
  $_.audit.classifiedAt -ge $_.firstSeen -and (1000L*$_.audit.classifiedAt+999) -le $row.assessedAt -and $row.assessedAt-1000L*$_.published -le 3600000
}|Sort-Object @{Expression='firstSeen';Descending=$true},@{Expression={$_.audit.articleId}})
if($matches.Count){
 $article=$matches[0]
 $row.news=@{decision='WATCH';isin=$row.isin;articleId=$article.audit.articleId;ruleVersion=$article.audit.ruleVersion
  event=$article.audit.event;classifiedAt=1000L*$article.audit.classifiedAt;publishedAt=1000L*$article.published;firstSeen=1000L*$article.firstSeen;direction='UNKNOWN'}
}
$row.assessmentHash=$inputHash
$temp="$target.$([guid]::NewGuid().ToString('N')).tmp"
try{
 [IO.File]::WriteAllText($temp,($row|ConvertTo-Json -Depth 5))
 $row.comparison=& "$PSScriptRoot/ComparePaperNewsObservation.ps1" $temp
 [IO.File]::WriteAllText($temp,($row|ConvertTo-Json -Depth 6))
 try{[IO.File]::Move($temp,$target)}catch [IO.IOException]{if(![IO.File]::Exists($target)){throw}}
 return Read-Captured
}finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
