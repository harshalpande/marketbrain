#requires -Version 7.5
param([Parameter(Mandatory)][string]$ResultPath,[ValidateSet('Observe')][string]$Mode='Observe')
$ErrorActionPreference='Stop'
$day='2026-12-17'
$file=Get-Item -LiteralPath (Join-Path $env:LOCALAPPDATA 'MarketBrainMarketaux/coverage.json')
if($file.Length -gt 8MB -or $file.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'INVALID_COVERAGE_FILE'}
$state=Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json -AsHashtable
if($state.version -ne 1 -or !$state.days.Contains($day)){throw 'AUDIT_DAY_MISSING'}
$records=@(foreach($row in $state.articles.Values){

    $seen=[DateTimeOffset]::FromUnixTimeSeconds([long]$row.firstSeen).ToOffset([TimeSpan]::FromMinutes(330))
    if($seen.ToString('yyyy-MM-dd') -ne $day){continue}
    $published=[DateTimeOffset]::FromUnixTimeSeconds([long]$row.published).ToOffset($seen.Offset)
    $url=$null
    $address=if([Uri]::TryCreate($row.audit.source,[UriKind]::Absolute,[ref]$url) -and $url.Scheme -in 'https','http' -and !$url.UserInfo -and $url.Query -notmatch '(?i)(token|password|secret|signature|api[_-]?key)='){$url.AbsoluteUri}
    [ordered]@{published=$published.ToString('yyyy-MM-dd HH:mm:ss');firstSeen=$seen.ToString('yyyy-MM-dd HH:mm:ss');ageSeconds=[long]($seen-$published).TotalSeconds;reason=$row.audit.reason;source=$address}
})
$result=@{passed=($records.Count -eq $state.days[$day].unique);day=$day;ordersEnabled=$false;duplicates=$state.days[$day].duplicates;results=$state.days[$day].results;expected=$state.days[$day].unique;articles=@($records|Sort-Object {$_.firstSeen},{$_.published})}
[IO.File]::WriteAllText($ResultPath,($result|ConvertTo-Json -Depth 4))
if(!$result.passed){exit 1}