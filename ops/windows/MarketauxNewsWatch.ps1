# Marketaux coverage pilot. Only evidence links and classified metadata enter the WATCH inbox.
function Get-NewsWatchUniverse($Root,[long]$Now){
 $cache=Join-Path $Root 'nifty-watch-members.json'
 if([IO.File]::Exists($cache)){
  $saved=Get-Content -Raw -LiteralPath $cache|ConvertFrom-Json -AsHashtable
  if($saved.checked -le $Now -and $Now-$saved.checked -lt 86400 -and $saved.members.Count -eq 500){return $saved}
 }
 $csv=Invoke-RestMethod 'https://www.niftyindices.com/IndexConstituent/ind_nifty500list.csv' -TimeoutSec 12 -MaximumRedirection 0
 $members=@{}
 $isins=[Collections.Generic.HashSet[string]]::new()
 foreach($r in ($csv|ConvertFrom-Csv)){
  $symbol=$r.Symbol.Trim()
  $isin=$r.'ISIN Code'.Trim()
  if(!$symbol -or $isin -cnotmatch '^IN[A-Z0-9]{9}[0-9]$' -or !$isins.Add($isin)){throw 'WATCH_MEMBERSHIP_INVALID'}
  $members.Add($symbol,@{isin=$isin;name=$r.'Company Name'.Trim();series=$r.Series.Trim()})
 }
 if($members.Count -ne 500){throw 'WATCH_MEMBERSHIP_INCOMPLETE'}
 $saved=@{checked=$Now;members=$members}
 Write-MarketauxJson $cache $saved
 return $saved
}

function Get-NewsWatchCandidate($Item,[Uri]$Url,$Published,[long]$Seen,[scriptblock]$Universe){
 if($null -eq $Published -or $Published -gt $Seen -or $Seen-$Published -gt 3600){return}
 if($Url.Scheme -ne 'https' -or !$Url.IsDefaultPort -or $Url.UserInfo -or $Url.HostNameType -ne 'Dns' -or !$Url.Host.Contains('.') -or $Url.AbsoluteUri.Length -gt 1500){return}
 # An unrelated company mentioned in the same story must never inherit the event.
 $entities=@($Item.entities)
 if($entities.Count -ne 1 -or $entities[0].country -ine 'in'){return}
 $entity=$entities[0];$ticker=[string]$entity.symbol
 if($ticker -cmatch '^([A-Z0-9][A-Z0-9&-]{0,29})\.NS$'){
  if($entity.exchange -and $entity.exchange -notin 'NSE','XNSE','NS'){return}
  $ticker=$Matches[1]
 }elseif($ticker -cnotmatch '^[A-Z0-9][A-Z0-9&-]{0,29}$' -or $entity.exchange -notin 'NSE','XNSE','NS'){return}
 $headline=[string]$Item.title
 if(!$headline -or $headline.Length -gt 400 -or $headline -match '[?;\r\n]|\b(may|might|could|expected|expects|preview|likely|rumou?r|denies|denied|not|fake|subsidiary|arm|cancels?|cancelled|cancellation|dispute|termination|forecast|estimates?|withdraws?|lowest bidder)\b'){return}
 $event=if($headline -match '\b(wins|secures|bags|receives)\b.{0,60}\b(contract|order)\b'){'CONTRACT_AWARD'}
  elseif($headline -match '\b(reports|posts|announces)\b.{0,65}\b(profit|loss|earnings|financial results)\b'){'EARNINGS'}
  else{return}
 $snapshot=& $Universe
 $member=$snapshot.members[$ticker]
 if(!$member -or $member.series -cne 'EQ' -or $snapshot.checked -gt $Seen -or $Seen-$snapshot.checked -ge 86400){return}
 $company=($member.name -replace '(?i)\s+(limited|ltd\.?)$','').Trim()
 # Require the matched issuer as the grammatical subject of the event.
 $verb=if($event -eq 'CONTRACT_AWARD'){'wins|secures|bags|receives'}else{'reports|posts|announces'}
 $names=@([regex]::Escape($member.name),[regex]::Escape($company))
 if($ticker.Length -ge 3){$names+=[regex]::Escape($ticker)}
 if($headline -notmatch ('^\s*(?:'+($names -join '|')+')\s+(?:'+$verb+')\b')){return}
 $date=[DateTimeOffset]::FromUnixTimeSeconds($Published).ToOffset([TimeSpan]::FromMinutes(330)).ToString('yyyyMMdd')
 return @{id="$($member.isin)-$event-$date";symbol=$ticker;isin=$member.isin;event=$event;published=$Published;seen=$Seen;membershipChecked=$snapshot.checked;source=$Url.AbsoluteUri}
}

function Submit-NewsWatch($Item,$Url,$Published,$Seen,$Root,$Inbox){
 $candidate=Get-NewsWatchCandidate $Item $Url $Published $Seen {Get-NewsWatchUniverse $Root $Seen}
 if(!$candidate){return 'FILTERED'}
 $null=[IO.Directory]::CreateDirectory($Inbox)
 $target=Join-Path $Inbox ($candidate.id+'.json')
 foreach($ext in '.json','.sending','.sent','.invalid','.expired','.unconfirmed'){
  if([IO.File]::Exists((Join-Path $Inbox ($candidate.id+$ext)))){return 'GROUPED'}
 }
 # Collector lock serializes submissions. Delivery state is managed separately by the application.
 Write-MarketauxJson $target $candidate
 return 'QUEUED'
}
