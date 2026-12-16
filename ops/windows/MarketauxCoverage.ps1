# Shared by the access check and the 14-day coverage pilot. All durable times are Unix seconds.
function Write-MarketauxJson($Path,$Value){
 $bytes=[Text.Encoding]::UTF8.GetBytes(($Value|ConvertTo-Json -Depth 8 -Compress))
 $temp="$Path.$([guid]::NewGuid().ToString('N')).tmp"
 try{
  $stream=[IO.File]::Open($temp,'CreateNew','Write','None')
  try{$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)}finally{$stream.Dispose()}
  [IO.File]::Move($temp,$Path,$true)
 }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
}
function Get-MarketauxRoot { Join-Path $env:LOCALAPPDATA 'MarketBrainMarketaux' }
function Get-MarketauxState($Root,[long]$Now){
 $path=Join-Path $Root 'coverage.json'
 if([IO.File]::Exists($path)){
  $s=Get-Content -Raw -LiteralPath $path|ConvertFrom-Json -AsHashtable
  if($s.version -ne 1 -or $s.requests -isnot [array] -or $s.articles -isnot [System.Collections.IDictionary] -or $s.days -isnot [System.Collections.IDictionary]){throw 'MARKETAUX_STATE_INVALID'}
  if(!$s.Contains('providerIds')){$s.providerIds=@{}}
  return $s
 }
 if([IO.File]::Exists((Join-Path $Root 'token.dpapi'))){throw 'MARKETAUX_STATE_MISSING'}
 # Reserve the access request already made before this version introduced shared accounting.
 return @{version=1;requests=@($Now);lastAttempt=0;pilotStart=0;pausedUntil=0;articles=@{};days=@{};providerIds=@{}}
}
function Request-MarketauxArticles([Security.SecureString]$Secret){
 $handler=[Net.Http.HttpClientHandler]::new()
 $handler.AllowAutoRedirect=$false
 $client=[Net.Http.HttpClient]::new($handler)
 $client.Timeout=[TimeSpan]::FromSeconds(20)
 $client.MaxResponseContentBufferSize=1048576
 $response=$null
 try{
  $token=[Net.NetworkCredential]::new('',$Secret).Password.Trim()
  if(!$token){throw 'MARKETAUX_TOKEN_EMPTY'}
  $uri='https://api.marketaux.com/v1/news/all?countries=in&language=en&filter_entities=true&group_similar=true&limit=3&api_token='+[Uri]::EscapeDataString($token)
  try{$response=$client.GetAsync($uri).GetAwaiter().GetResult()}catch{throw 'MARKETAUX_CONNECTION_FAILED'}
  if(!$response.IsSuccessStatusCode){throw "MARKETAUX_HTTP_$([int]$response.StatusCode)"}
    $jsonOptions=@{AsHashtable=$true}
  if($PSVersionTable.PSVersion -ge [version]'7.5'){$jsonOptions.DateKind='String'}
  try{$payload=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult()|ConvertFrom-Json @jsonOptions}catch{throw 'MARKETAUX_INVALID_JSON'}
  if($payload.data -isnot [array] -or $payload.data.Count -gt 3){throw 'MARKETAUX_UNEXPECTED_RESPONSE'}
  return $payload.data
 }finally{if($response){$response.Dispose()};$client.Dispose()}
}
function Invoke-MarketauxPoll($Root,[scriptblock]$Fetch,[switch]$AccessCheck,[scriptblock]$NewsWatch,[scriptblock]$Clock={ [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() },[string]$WatchInbox){
 $null=[IO.Directory]::CreateDirectory($Root)
 $lock=[IO.File]::Open((Join-Path $Root 'coverage.lock'),'OpenOrCreate','ReadWrite','None')
 try{
  $now=[long](& $Clock)
  $s=Get-MarketauxState $Root $now
  if($s.lastAttempt -gt $now){throw 'MARKETAUX_CLOCK_ROLLBACK'}
  $s.requests=@($s.requests|Where-Object {$_ -gt $now-86400})
  $day=[DateTimeOffset]::FromUnixTimeSeconds($now).ToOffset([TimeSpan]::FromMinutes(330)).ToString('yyyy-MM-dd')
  if(!$s.days.Contains($day)){$s.days[$day]=@{attempts=0;failures=0;results=0;unique=0;duplicates=0;invalid=0}}
  $d=$s.days[$day];$count=0
  foreach($n in 'timedUnique','totalDelaySeconds','maxDelaySeconds'){if(!$d.Contains($n)){$d[$n]=0L}}
  $status=if(!$AccessCheck -and (!$s.pilotStart -or $now -ge $s.pilotStart+14*86400)){'PILOT_ENDED'}
   elseif($s.pausedUntil -gt $now){'PROVIDER_PAUSED'}
   elseif($s.requests.Count -ge 25){'BUDGET_REACHED'}
   elseif(!$AccessCheck -and $s.lastAttempt -gt $now-900){'RECENT_POLL'}
   else{'REQUEST_RESERVED'}
  $statePath=Join-Path $Root 'coverage.json'
  if($status -eq 'REQUEST_RESERVED'){
   $s.requests+= $now;$s.lastAttempt=$now;$d.attempts++
   Write-MarketauxJson $statePath $s
   try{
    $items=@(& $Fetch)
    if($items.Count -gt 3){throw 'MARKETAUX_UNEXPECTED_RESPONSE'}
    $seen=[long](& $Clock);$count=$items.Count
    $index=0
    foreach($item in $items){
     $index++
     $url=$null
     if(![Uri]::TryCreate([string]$item.url,[UriKind]::Absolute,[ref]$url) -or $url.Scheme -notin 'https','http'){
      $d.invalid++
      if($NewsWatch -and !$AccessCheck){
       if(!$s.invalidItems){$s.invalidItems=@{}}
       $s.invalidItems["$now-$index"]=@{firstSeen=$seen;articleId=([string]$item.uuid -as [guid]);ruleVersion=2;decision='SKIP';reason='INVALID_URL'}
       $d.INVALID_URL=1+[int]$d.INVALID_URL
      }
      continue
     }
     $key=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($url.GetLeftPart([UriPartial]::Path)+$url.Query)))
     $uuid=[guid]::Empty
     $hasId=[guid]::TryParse([string]$item.uuid,[ref]$uuid) -and $uuid -ne [guid]::Empty
     if($hasId -and $s.providerIds.Contains($uuid.ToString())){$key=$s.providerIds[$uuid.ToString()]}
     if($hasId){$s.providerIds[$uuid.ToString()]=$key}
     if($s.articles.Contains($key)){
      $original=$s.articles[$key]
      $original.repeatCount=1+[int]$original.repeatCount
      $original.lastSeen=$seen
      $d.duplicates++;continue
     }
     $pub=[DateTimeOffset]::MinValue
     $published=if([DateTimeOffset]::TryParse([string]$item.published_at,[cultureinfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal,[ref]$pub)){$pub.ToUnixTimeSeconds()}else{$null}
     $symbols=@($item.entities|Where-Object {$_.country -ieq 'in' -and $_.symbol -cmatch '^[A-Z0-9][A-Z0-9&.:-]{0,31}$'}|ForEach-Object {$_.symbol}|Sort-Object -Unique|Select-Object -First 20)
     $s.articles[$key]=@{firstSeen=$seen;published=$published;providerSymbols=$symbols};$d.unique++
     if($null -ne $published -and $published -le $seen){
      $delay=$seen-$published;$d.timedUnique++;$d.totalDelaySeconds+=$delay
      $d.maxDelaySeconds=[Math]::Max([long]$d.maxDelaySeconds,[long]$delay)
     }
     if($NewsWatch -and !$AccessCheck){
      $audit=@{ruleVersion=2;articleId=if($hasId){$uuid.ToString()}else{$key};source=if(!$url.UserInfo -and $url.AbsoluteUri.Length -le 1500){$url.AbsoluteUri}else{$null}}
      try{
       $decision=& $NewsWatch $item $url $published $seen $audit
       if($decision -notin 'FILTERED','GROUPED','QUEUED'){throw 'WATCH_DECISION_INVALID'}
      }catch{$decision='UNAVAILABLE';$audit.reason='CLASSIFICATION_FAILED'}
      $audit.decision=switch($decision){'QUEUED'{'WATCH'} 'UNAVAILABLE'{'ERROR'} default{'SKIP'}}
      if($decision -eq 'GROUPED'){$audit.reason='GROUPED_EVENT'}
      $audit.classifiedAt=[long](& $Clock)
      $s.articles[$key].audit=$audit
      if($audit.reason){$d[$audit.reason]=1+[int]$d[$audit.reason]}
      $field="watch_$decision";$d[$field]=1+[int]$d[$field]
     }
    }
    $d.results+=$count;$status='COLLECTED'
   }catch{
    $status=$_.Exception.Message
    if($status -cnotmatch '^MARKETAUX_(HTTP_[0-9]{3}|CONNECTION_FAILED|INVALID_JSON|UNEXPECTED_RESPONSE|TOKEN_EMPTY)$'){$status='MARKETAUX_POLL_FAILED'}
    $d.failures++
    if($status -in 'MARKETAUX_HTTP_429','MARKETAUX_HTTP_402','MARKETAUX_HTTP_401','MARKETAUX_HTTP_403'){$s.pausedUntil=$now+86400;$s.pauseReason=$status}
   }
  }
  Write-MarketauxJson $statePath $s
  $report=@{version=1;status=$status;observed=$now;day=$day;requestsLast24h=$s.requests.Count;articleResults=$count;today=$d}
  if($WatchInbox){
   $report.delivery=@{}
   $date=$day.Replace('-','')
   if([IO.Directory]::Exists($WatchInbox)){
    foreach($file in [IO.Directory]::EnumerateFiles($WatchInbox,"*-$date.*")){
     if([IO.Path]::GetFileName($file) -cmatch "^IN[A-Z0-9]{9}[0-9]-(?:CONTRACT_AWARD|EARNINGS)-$date\.(json|sent|sending|expired|invalid|unconfirmed)$"){
      $ext=$Matches[1];$report.delivery[$ext]=1+[int]$report.delivery[$ext]
     }
    }
   }
  }
  Write-MarketauxJson (Join-Path $Root 'latest.json') $report
  Write-MarketauxJson (Join-Path $Root "day-$day.json") $report
  return $report
 }finally{$lock.Dispose()}
}
