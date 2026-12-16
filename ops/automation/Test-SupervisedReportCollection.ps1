#Requires -Version 7.2
$ErrorActionPreference='Stop'
$dir=Join-Path ([IO.Path]::GetTempPath()) ('mb-report-fixture-'+[guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $dir
try {
 . "$PSScriptRoot/DailySwingCounts.ps1"
 $source=[IO.File]::ReadAllText("$PSScriptRoot/Collect-SupervisedLoginReport.ps1").Replace('C:\MarketBrainData\Review',$dir)
 $swing=Join-Path $dir 'daily-swing-shadow'
 $instant=[DateTimeOffset]'2026-12-15T19:00:00Z'
 function Invoke-RestMethod {param($Uri,[switch]$NoProxy,$MaximumRedirection,$TimeoutSec,$ErrorAction)
  if($Uri.EndsWith('/runs/latest')){return @{targetDate='2026-12-15';status='COMPLETED';completedChunks=500;failedChunks=0;schedulerEnabled=$true;workerEnabled=$true}}
  return @{targetDate=$Uri.Split('=')[-1];status='REVIEW_REQUIRED';lastErrorCode='DATABASE_QUALITY'}
 }
 function docker.exe {
  $global:LASTEXITCODE=0
  if($args[0] -eq 'ps'){return '0123456789ab'}
  'Daily enrichment is waiting for provider readiness for 2026-12-16: PROVIDER_CHECK_FAILED.'
  'Unrelated message PRIVATE_FIXTURE'
 }
 $upstream=Get-DailyEnrichmentObservation '2026-12-16'
 if($upstream.latestDay -ne '2026-12-15' -or $upstream.events.PROVIDER_CHECK_FAILED -ne 1 -or ($upstream|ConvertTo-Json) -match 'PRIVATE_FIXTURE'){throw 'UPSTREAM_DATE_OR_FILTER'}
 $absent=Get-DailySwingCounts $swing $instant
 if($absent.featureError -ne 'DATABASE_QUALITY' -or $absent.featureStatus -ne 'REVIEW_REQUIRED' -or $absent.status -ne 'AWAITING_REPORT' -or $absent.day -ne '2026-12-16' -or $absent.ContainsKey('total')){throw 'SWING_MISSING_OR_DATE'}
 $null=New-Item -ItemType Directory $swing
 $items=@{}
 foreach($n in 0..499){$items["$n"]=@{assessment=@{decision=@('BUY','SELL','HOLD','EXCLUDED')[$n%4]};symbol='PRIVATE_FIXTURE'}}
 $daily=@{version='DAILY_SMA20_SHADOW_V1';day=$absent.day;ordersEnabled=$false;items=$items}
 $dailyPath=Join-Path $swing "$($absent.day).json"
 $daily|ConvertTo-Json -Depth 6|Set-Content $dailyPath
 $counts=Get-DailySwingCounts $swing $instant
 if($counts.total -ne 500 -or $counts.status -ne 'ASSESSED' -or $counts.decisions.Count -ne 4 -or @($counts.decisions.Values|Where-Object {$_ -ne 125}).Count -or ($counts|ConvertTo-Json -Depth 5) -match 'PRIVATE_FIXTURE'){throw 'SWING_AGGREGATION'}
 $items['0'].assessment.decision='unexpected'
 $daily|ConvertTo-Json -Depth 6|Set-Content $dailyPath
 if((Get-DailySwingCounts $swing $instant).status -ne 'REPORT_UNAVAILABLE'){throw 'SWING_INVALID_DECISION'}
 if((Get-DailySwingCounts $swing $instant.AddDays(1)).status -ne 'AWAITING_REPORT'){throw 'SWING_STALE_REPORT'}
 $source=$source.Replace('$result.dailySwing=Get-DailySwingCounts',('$result.dailySwing=Get-DailySwingCounts -Directory "'+$swing+'"'))
 $newsRoot=Join-Path $dir 'news-fixture'
 $null=New-Item -Type Directory $newsRoot
 $newsPath=Join-Path $newsRoot 'latest.json'
 $source=$source.Replace('Join-Path $env:LOCALAPPDATA ''MarketBrainMarketaux/latest.json''',"'$newsPath'")
 @{day='2026-12-15';status='COLLECTED';requestsLast24h=2;observed=1797370000;delivery=@{sent=1;otherSecret=99};today=@{HEADLINE_UNCERTAIN=1;unique=2;duplicates=1;failures=0;timedUnique=2;totalDelaySeconds=40;maxDelaySeconds=30};secret='MUST_NOT_LEAVE'}|ConvertTo-Json|Set-Content $newsPath
 $script=[scriptblock]::Create($source)
 $run='a'*32;$file=Join-Path $dir "paytm-supervised-login-$run.json";$output=Join-Path $dir 'result.json'
 $fixture=@{version=1;runId=$run;ordersEnabled=$false;status='SUPERVISED_QUOTE_CAPTURED_FRESHNESS_PENDING';stage='QUOTES';readAccessVerified=$true;quotesTested=$true;windowsClockGate=$false;vpsAccuracyAssumed=$true;cleanup=@('APPLICATION_LOCKED','GATEWAY_STOPPED_DISABLED');elapsedSeconds=123;quoteSamples=@(@{status='STALE_QUOTE';securityId=3456;lastPrice=423.75;rawTradeTime=1479700000;ageMilliseconds=20000;fresh=$false;mappingVerified=$false;ordersEnabled=$false;secret='MUST_NOT_LEAVE'})}
 [IO.File]::WriteAllText($file,($fixture|ConvertTo-Json -Depth 6))
 $fixture.quoteMapping=@{symbol='RELIANCE';securityId=2885;exchange='NSE';series='EQ';segment='E';instrumentType='ES';source='PAYTM_PUBLIC_EQUITY_MASTER';sha256=('A'*64);localUniverseVerified=$false;secret='MUST_NOT_LEAVE'}
 $fixture.gatewayStartup=@{ready=$true;secret='MUST_NOT_LEAVE';samples=@(@{seconds=8.5;newInstance=$true;phase='TRANSPORT_READY';sequence=4;taskState='Running';taskResult=267009;secret='MUST_NOT_LEAVE'})}
 $fixture.gatewayTrace=@('1_125_LOCK_HRESULT_80070020','unfiltered command MUST_NOT_LEAVE')
 $fixture.universeMatch=@{symbol='RELIANCE';status='LOCAL_SNAPSHOT_SYMBOL_ISIN_MATCHED';snapshotId='11111111-1111-1111-1111-111111111111';observedOn='2026-09-18';isin='INE002A01018';instrumentId=1;snapshotMatched=$true;currentMembershipVerified=$false;providerIsinVerified=$false;ordersEnabled=$false;secret='MUST_NOT_LEAVE'}
 $fixture.sessionExpiry=@{status='AUTHENTICATED_EXPIRY_PASSED_RELOGIN_RESTART_PENDING';failure=$null;elapsedSeconds=900;passed=$true;authenticatedBeforeWait=$true;quoteLimitRejected=$true;expiryObserved=$true;postExpiryQuoteRejected=$true;ordersEnabled=$false;secret='MUST_NOT_LEAVE'}
 $fixture.sessionRestart=@{status='AUTHENTICATED_RESTART_PASSED_RELOGIN_PENDING';failure=$null;elapsedSeconds=30;passed=$true;authenticatedBeforeRestart=$true;restartAttempted=$true;sameContainer=$true;startChanged=$true;lockedAfterRestart=$true;quoteRejected=$true;ordersEnabled=$false;secret='MUST_NOT_LEAVE'}
 $fixture.callbackReplay=@{requested=$true;verified=$true;exchangeAttempts=1;secret='MUST_NOT_LEAVE'}
 $fixture.identityBinding=@{status='IDENTITY_BOUND_FRESH_QUOTE';reviewEligible=$true;ordersEnabled=$false;secret='MUST_NOT_LEAVE';identity=@{symbol='RELIANCE';securityId=2885;instrumentId=1202;isin='INE002A01018';snapshotId=('a'*8+'-aaaa-aaaa-aaaa-'+('a'*12));snapshotDate='2026-09-02';providerSha256=('A'*64);constituentSha256=('B'*64);basis='UNIQUE_NSE_EQ_SYMBOL_BRIDGE';membershipScope='LATEST_PUBLISHED_FILE';providerIsinVerified=$false;secret='MUST_NOT_LEAVE'}}
 $fixture.transportFailure=@{status='TRANSPORT_FAILURE_PASSED_RELOGIN_PENDING';failure=$null;elapsedSeconds=5;passed=$true;gatewayStopped=$true;transportRejected=$true;sessionLocked=$true;subsequentQuoteRejected=$true;ordersEnabled=$false;secret='MUST_NOT_LEAVE'}
 $fixture.quoteBatch=@{status='FRESHNESS_PENDING';passed=$false;strictFreshRequired=$true;sampleCount=3;freshCount=0;staleCount=3;missingCount=0;securityId=2885;ordersEnabled=$false;secret='MUST_NOT_LEAVE'}
 [IO.File]::WriteAllText($file,($fixture|ConvertTo-Json -Depth 6))
 & $script -ResultPath $output -Mode Observe
 $text=[IO.File]::ReadAllText($output);$r=$text|ConvertFrom-Json
 if($r.newsCoverage.delivery_sent -ne 1 -or $r.newsCoverage.HEADLINE_UNCERTAIN -ne 1 -or $r.newsCoverage.unique -ne 2 -or $r.newsCoverage.maxDelaySeconds -ne 30){throw 'NEWS_PROJECTION_FAILED'}
 if(-not $r.report.gatewayStartup.ready -or $r.report.gatewayStartup.samples[0].sequence -ne 4){throw 'GATEWAY_REPORT_FIXTURE_FAILED'}
 if($r.report.gatewayTrace.Count -ne 1 -or $r.report.gatewayTrace[0] -cne '1_125_LOCK_HRESULT_80070020'){throw 'TRACE_COLLECTION_FAILED'}
 if(-not $r.passed -or $r.report.quoteSamples.Count -ne 1 -or $r.report.quoteSamples[0].status -ne 'STALE_QUOTE' -or $text.Contains('MUST_NOT_LEAVE')){throw 'QUOTE_REPORT_FIXTURE_FAILED'}
 if($r.report.quoteMapping.securityId -ne 2885 -or $r.report.quoteMapping.symbol -ne 'RELIANCE'){throw 'MAPPING_REPORT_FIXTURE_FAILED'}
 if(-not $r.report.universeMatch.snapshotMatched -or $r.report.universeMatch.isin -ne 'INE002A01018'){throw 'UNIVERSE_REPORT_FIXTURE_FAILED'}
 if(-not $r.report.sessionExpiry.postExpiryQuoteRejected -or -not $r.report.sessionExpiry.passed){throw 'EXPIRY_REPORT_FIXTURE_FAILED'}
 $fixture.Remove('sessionExpiry')
 if(-not $r.report.sessionRestart.quoteRejected -or -not $r.report.sessionRestart.passed){throw 'RESTART_REPORT_FIXTURE_FAILED'}
 $fixture.Remove('sessionRestart')
 if(-not $r.report.callbackReplay.verified -or $r.report.callbackReplay.exchangeAttempts -ne 1){throw 'REPLAY_REPORT_FIXTURE_FAILED'}
 $fixture.Remove('callbackReplay')
 if(-not $r.report.identityBinding.reviewEligible -or $r.report.identityBinding.identity.securityId -ne 2885){throw 'IDENTITY_REPORT_FIXTURE_FAILED'}
 $fixture.Remove('identityBinding')
 if(-not $r.report.transportFailure.passed -or -not $r.report.transportFailure.subsequentQuoteRejected){throw 'TRANSPORT_REPORT_FIXTURE_FAILED'}
 $fixture.Remove('transportFailure')
 if($r.report.quoteBatch.passed -or $r.report.quoteBatch.staleCount -ne 3 -or -not $r.report.quoteBatch.strictFreshRequired){throw 'BATCH_REPORT_FIXTURE_FAILED'}
 $fixture.Remove('quoteBatch')
 $fixture.Remove('quoteMapping')
 $fixture.Remove('universeMatch')
 $fixture.Remove('quoteSamples');$fixture.quotesTested=$false
 [IO.File]::WriteAllText($file,($fixture|ConvertTo-Json -Depth 6))
 & $script -ResultPath $output -Mode Observe
 if(-not ((Get-Content $output -Raw|ConvertFrom-Json).passed)){throw 'LOGIN_COMPATIBILITY_FAILED'}
 $blocked='b'*32
 $fixture.applicationState='PUBLISH_PREPARE'
 $fixture.failure='SUPERVISED_TELEGRAM_PUBLISH_PREPARE'
 [IO.File]::WriteAllText($file,($fixture|ConvertTo-Json -Depth 6))
 $fixture.runId=$blocked
 $fixture.failure='SUPERVISED_PREVIOUS_BATCH_RECONCILIATION_REQUIRED'
 $blockedFile=Join-Path $dir "paytm-supervised-login-$blocked.json"
 [IO.File]::WriteAllText($blockedFile,($fixture|ConvertTo-Json -Depth 6))
 [IO.File]::SetLastWriteTimeUtc($blockedFile,[DateTime]::UtcNow.AddSeconds(2))
 [IO.File]::WriteAllText((Join-Path $dir 'telegram-review.pending'),"$run 2026-12-10 07:00:00.000000+00")
 & $script -ResultPath $output -Mode Observe
 $collected=Get-Content $output -Raw|ConvertFrom-Json
 if(!$collected.passed -or $collected.report.runId -cne $run -or $collected.blockedRunId -cne $blocked){throw 'PENDING_BATCH_LOOKUP_FAILED'}
 if($collected.report.applicationState -cne 'PUBLISH_PREPARE' -or $collected.report.failure -cne 'SUPERVISED_TELEGRAM_PUBLISH_PREPARE'){throw 'PUBLISH_FAILURE_NOT_COLLECTED'}
 Write-Host 'SUPERVISED_REPORT_QUOTE_AND_LOGIN_FIXTURES_PASSED'
}finally{
 # Unique generated fixture directory, created above; no application files are touched.
 if((Split-Path $dir -Leaf) -notmatch '^mb-report-fixture-[a-f0-9]{32}$'){throw 'FIXTURE_PATH_REJECTED'}
 $resolved=[IO.Path]::GetFullPath($dir)
 $tempRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
 if(-not $resolved.StartsWith($tempRoot,[StringComparison]::OrdinalIgnoreCase)){throw 'FIXTURE_PATH_REJECTED'}
 Remove-Item -LiteralPath $dir -Recurse -Force
}
