#Requires -Version 7.2
$ErrorActionPreference='Stop'
. "$PSScriptRoot/MarketauxCoverage.ps1"
. "$PSScriptRoot/MarketauxNewsWatch.ps1"
$root=Get-MarketauxRoot
$secret=Get-Content -LiteralPath (Join-Path $root 'token.dpapi') -Raw|ConvertTo-SecureString
try{
 $result=Invoke-MarketauxPoll $root {Request-MarketauxArticles $secret} -WatchInbox 'C:\MarketBrainData\Review\news-watch' -NewsWatch {param($article,$link,$publishedAt,$firstSeen,$audit) Submit-NewsWatch $article $link $publishedAt $firstSeen $root 'C:\MarketBrainData\Review\news-watch' $audit}
 Write-Host "[100%] $($result.status) | Requests in 24h: $($result.requestsLast24h) | Results today: $($result.today.results)"
 if($result.status -like 'MARKETAUX_*'){throw $result.status}
}finally{$secret.Dispose()}
