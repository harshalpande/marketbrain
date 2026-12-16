#Requires -Version 7.2
$ErrorActionPreference='Stop'
$root=Join-Path ([IO.Path]::GetTempPath()) ('news-capture-'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($root)
try{
 $src=Join-Path $root 'baseline';$feed=Join-Path $root 'coverage'
 $at=1800000000000L
 $o=@{assessmentId=[guid]::NewGuid().ToString('N');mode='PAPER';isin='INE002A01018';assessedAt=$at;strategyVersion='fixture';strategyAction='BUY';strategyObservedAt=$at-1000;validUntil=$at+9000;quoteAt=$at-500;quotePrice=100;heldShares=0;riskPassed=$true}
 $item=@{published=1799999998L;firstSeen=1799999999L;audit=@{classifiedAt=1799999999L;isin=$o.isin;decision='WATCH';articleId='fixture';event='EARNINGS';ruleVersion=2}}
 function Capture { $o|ConvertTo-Json|Set-Content $src; @{version=1;articles=@{key=$item}}|ConvertTo-Json -Depth 5|Set-Content $feed; & "$PSScriptRoot/SavePaperNewsObservation.ps1" $src $feed $root }
 $r=Capture
 if($r.comparison.reason -cne 'CORROBORATION_UNAVAILABLE' -or $r.quotePrice -ne 100){throw 'Missing observed facts'}
 $item.audit.classifiedAt++
 if((Capture).news.articleId -cne 'fixture'){throw 'Replay changed'}
 $o.quotePrice=101
 try{$null=Capture;throw 'Collision accepted'}catch{if($_.Exception.Message -ne 'Assessment ID reused with different facts'){throw}}
 $o.assessmentId=[guid]::NewGuid().ToString('N')
 if((Capture).comparison.reason -cne 'NO_MATCHED_WATCH'){throw 'Same-second evidence used'}
 Write-Host 'PAPER_NEWS_CAPTURE_VERIFIED'
}finally{
 if((Split-Path $root -Parent) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or (Split-Path $root -Leaf) -notmatch '^news-capture-[a-f0-9]{32}$'){throw 'Fixture path mismatch'}
 Remove-Item -LiteralPath $root -Recurse
}
