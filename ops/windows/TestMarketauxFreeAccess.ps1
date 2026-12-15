#Requires -Version 7.2
[CmdletBinding()]param()
$ErrorActionPreference='Stop'
$secret=Read-Host 'Marketaux Free API token (hidden)' -AsSecureString
$handler=[Net.Http.HttpClientHandler]::new()
$handler.AllowAutoRedirect=$false
$client=[Net.Http.HttpClient]::new($handler)
$client.Timeout=[TimeSpan]::FromSeconds(20)
$client.MaxResponseContentBufferSize=1048576
$response=$null
try{
 $token=[Net.NetworkCredential]::new('',$secret).Password.Trim()
 if(!$token){throw 'MARKETAUX_TOKEN_EMPTY'}
 $uri='https://api.marketaux.com/v1/news/all?countries=in&language=en&filter_entities=true&limit=3&api_token='+[Uri]::EscapeDataString($token)
 Write-Host '[25%] Checking one India news request, with a 20-second timeout.'
 try{$response=$client.GetAsync($uri).GetAwaiter().GetResult()}catch{throw 'MARKETAUX_CONNECTION_FAILED'}
 if(!$response.IsSuccessStatusCode){throw "MARKETAUX_HTTP_$([int]$response.StatusCode)"}
 try{$payload=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult()|ConvertFrom-Json}catch{throw 'MARKETAUX_INVALID_JSON'}
 if($payload.data -isnot [array] -or $payload.data.Count -gt 3){throw 'MARKETAUX_UNEXPECTED_RESPONSE'}
 $count=$payload.data.Count
 Write-Host "[100%] MARKETAUX_FREE_ACCESS_VERIFIED | Article results: $count | Requests issued: 1"
}finally{
 if($response){$response.Dispose()}
 $client.Dispose()
 $secret.Dispose()
 $token=$null
 $uri=$null
}
