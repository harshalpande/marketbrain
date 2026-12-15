#Requires -Version 7.2
[CmdletBinding()]param()
$ErrorActionPreference='Stop'
. "$PSScriptRoot/MarketauxCoverage.ps1"
$secret=Read-Host 'Marketaux Free API token (hidden)' -AsSecureString
try{
 if(!$secret.Length){throw 'MARKETAUX_TOKEN_EMPTY'}
 Write-Host '[25%] Checking one India news request within the shared free-plan budget.'
 $result=Invoke-MarketauxPoll (Get-MarketauxRoot) {Request-MarketauxArticles $secret} -AccessCheck
 if($result.status -ne 'COLLECTED'){throw $result.status}
 Write-Host "[100%] MARKETAUX_FREE_ACCESS_VERIFIED | Article results: $($result.articleResults) | Requests issued: 1"
}finally{$secret.Dispose()}
