#Requires -Version 7.2
param([switch]$Check)
$ErrorActionPreference='Stop'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Collect-SupervisedLoginReport.ps1'))
# Bundle this repository-owned fixture at build time. The worker verifies the entire job hash.
$boundary=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'SupervisedBoundaryProbe.ps1')).Replace("`r`n","`n")
$boundary+="`n"+[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'DailySwingCounts.ps1')).Replace("`r`n","`n")
$bytes=[Text.Encoding]::UTF8.GetBytes($boundary)
$buffer=[IO.MemoryStream]::new()
$encoder=[IO.Compression.BrotliStream]::new($buffer,[IO.Compression.CompressionLevel]::SmallestSize,$true)
try{$encoder.Write($bytes)}finally{$encoder.Dispose()}
$encoded=[Convert]::ToBase64String($buffer.ToArray())
$buffer.Dispose()
$probe=@'
$fixtureBytes=[IO.MemoryStream]::new([Convert]::FromBase64String('BOUNDARY_FIXTURE'))
$fixtureReader=[IO.StreamReader]::new([IO.Compression.BrotliStream]::new($fixtureBytes,[IO.Compression.CompressionMode]::Decompress))
try{. ([scriptblock]::Create($fixtureReader.ReadToEnd()))}finally{$fixtureReader.Dispose()}
'@.Replace('BOUNDARY_FIXTURE',$encoded)
$probe+="`n"+[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Collect-PaperDeliveryReport.ps1'))
$probe+="`n"+[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'PendingTelegramDelivery.ps1'))
$probe+="`n"+[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'SupervisedGatewayObservation.ps1'))
$probe+="`n"+[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'SupervisedGatewayStartupProbe.ps1'))
$probe+="`n"+[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'SupervisedUniverseProbe.ps1'))
$probe+="`n"+[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'SupervisedLifecycleProbe.ps1'))
$probe+="`n"+[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../windows/PaytmQuoteBatch.ps1'))
$probe+="`n"+([IO.File]::ReadAllText((Join-Path $PSScriptRoot '../windows/PaytmQuoteMapping.ps1')) -replace '(?m)^#Requires[^\r\n]*','')
$probe+="`n"+[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'SupervisedIdentityProbe.ps1'))
$javaSource=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'DeployedQuoteQualityProbe.java'))
if($javaSource.Contains('"""')){throw 'REVIEW_JAVA_TEXT_BLOCK_INDENTATION'}
# Compress the embedded fixture to keep the reviewed job within the queue size limit.
$javaBytes=[Text.Encoding]::UTF8.GetBytes(($javaSource -replace "(?m)^[ `t]+","").Replace("`r`n","`n"))
$buffer=[IO.MemoryStream]::new()
$gzip=[IO.Compression.BrotliStream]::new($buffer,[IO.Compression.CompressionLevel]::SmallestSize,$true)
try{$gzip.Write($javaBytes,0,$javaBytes.Length)}finally{$gzip.Dispose()}
$encoded=[Convert]::ToBase64String($buffer.ToArray())
$buffer.Dispose()
$probe+="`n"+'$gzipData=[IO.MemoryStream]::new([Convert]::FromBase64String('+"'$encoded'"+'))'+"`n"
$probe+=@'
$reader=[IO.StreamReader]::new([IO.Compression.BrotliStream]::new($gzipData,[IO.Compression.CompressionMode]::Decompress))
try{$script:deployedQualitySource=$reader.ReadToEnd()}finally{$reader.Dispose()}
'@
$probe+="`n"
$probe+=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'SupervisedDeployedQualityProbe.ps1'))
$fixtures=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../windows/TestPaytmQuoteBatch.ps1'))
$fixtures=($fixtures -split '\r?\n'|Where-Object {$_ -notmatch '^#Requires|^\. |^Write-Host'}) -join "`n"
$probe+="`nfunction Invoke-SupervisedQuoteFixtures {`ntry {`n"+$fixtures+@'

 return @{test='POWERSHELL_QUOTE_VALIDATOR_SYNTHETIC_FIXTURES';passed=$true;fixtureCount=8;brokerCalls=0;ordersEnabled=$false}
}catch{return @{test='POWERSHELL_QUOTE_VALIDATOR_SYNTHETIC_FIXTURES';passed=$false;fixtureCount=8;failure='QUOTE_FIXTURE_FAILED';brokerCalls=0;ordersEnabled=$false}}
}
'@
$insertion=$probe+@'

if($Mode -eq 'FailureFixture'){
 $boundary=Invoke-SupervisedBoundaryProbe
 $quality=Invoke-SupervisedQuoteFixtures
 $identity=Invoke-SupervisedIdentityProbe
 $review=Invoke-SupervisedReviewBoundaryProbe
 $deployed=Invoke-SupervisedDeployedQualityProbe
 $batch=@{test='BOUNDARY_QUOTE_VALIDATION_AND_IDENTITY';passed=($boundary.passed -and $quality.passed -and $identity.passed -and $review.passed -and $deployed.passed);boundary=$boundary;quoteFixtures=$quality;identity=$identity;reviewBoundary=$review;deployedQuality=$deployed;ordersEnabled=$false}
 [IO.File]::WriteAllText($ResultPath,($batch|ConvertTo-Json -Depth 8))
 if(-not $batch.passed){exit 1}
 exit 0
}
if($Mode -eq 'Apply'){
 $universe=Invoke-SupervisedUniverseProbe
 [IO.File]::WriteAllText($ResultPath,($universe|ConvertTo-Json -Depth 6))
 if(-not $universe.passed){exit 1}
 $lifecycle=Invoke-SupervisedLifecycleProbe
 $batch=@{test='SUPERVISED_UNIVERSE_AND_LIFECYCLE';passed=$lifecycle.passed;ordersEnabled=$false;universe=$universe;lifecycle=$lifecycle}
 if($lifecycle.passed -and $lifecycle.finalLocked){$batch.gatewayStartup=Invoke-SupervisedGatewayStartupProbe;$batch.passed=$batch.gatewayStartup.passed}
 [IO.File]::WriteAllText($ResultPath,($batch|ConvertTo-Json -Depth 8))
 if(-not $lifecycle.passed){exit 1}
 exit 0
}
if($Mode -eq 'Observe'){
 $delivery=Get-PaperDeliveryReport
 if($null -ne $delivery){
  if($delivery.sha256 -ceq 'E8157FA870063AB3B61C44C4F1BA2A9828A131E6D3EF167089D6E6C81191CD6C'){
   $ids=@(docker.exe ps -q --filter 'label=com.docker.compose.service=marketbrain-service')
   if($LASTEXITCODE -ne 0 -or $ids.Count -ne 1 -or $ids[0] -cnotmatch '^[a-f0-9]{12}$'){throw 'PUBLISHER_CONTAINER_AMBIGUOUS'}
   $checks=@{}
   foreach($pair in @('EXECUTION_MODE=PAPER','PAPER_REVIEW_ENABLED=true','PAPER_REVIEW_QUOTE_PROVIDER=PAYTM','PAPER_PUBLISHER_ENABLED=true')){
    $key,$value=$pair.Split('=')
    $current=docker.exe exec $ids[0] printenv "MARKETBRAIN_$key"
    if($LASTEXITCODE -notin @(0,1)){throw 'PUBLISHER_ENV_OBSERVATION_FAILED'}
    $checks[$key]=($LASTEXITCODE -eq 0 -and $current -ceq $value)
   }
   docker.exe exec $ids[0] test -S /run/marketbrain-publisher/control.sock
   if($LASTEXITCODE -notin @(0,1)){throw 'PUBLISHER_SOCKET_OBSERVATION_FAILED'}
   $checks.socketPresent=$LASTEXITCODE -eq 0
   $delivery.runtimeChecks=$checks
  }
  $delivery.dailySwing=Get-DailySwingCounts
  [IO.File]::WriteAllText($ResultPath,($delivery|ConvertTo-Json -Depth 8));exit 0
 }
}

'@
$source=$source.Replace("`$ErrorActionPreference='Stop'","`$ErrorActionPreference='Stop'"+"`n"+$insertion)
$source=$source.Replace('$result.report=$safe;$result.sourceFile=$file.Name',
 '$result.report=$safe;$result.sourceFile=$file.Name'+"`n"+' if($result.blockedRunId -or $v.recoveryBatchId -or $safe.failure -ceq "SUPERVISED_TELEGRAM_RECEIPTS_INCOMPLETE"){$lookup=$safe.runId;if($v.recoveryBatchId -ceq "d842f865078146839d9206da1a15f76d"){$lookup=$v.recoveryBatchId};$result.pendingDeliveries=@(Get-PendingTelegramDelivery $lookup)}')
$target=Join-Path $PSScriptRoot 'jobs/PaytmDenialRecovery.ps1'
$source=$source.Replace("`r`n","`n")
# Omit standalone explanatory comments from the transport artifact only. Parser tokens preserve
# directives, string literals (including embedded Java) and executable source.
$tokens=$null;$errors=$null
$null=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$tokens,[ref]$errors)
if($errors.Count){throw 'SUPERVISED_REPORT_PARSE_FAILED'}
foreach($token in @($tokens|Sort-Object {$_.Extent.StartOffset} -Descending)){
 $offset=$token.Extent.StartOffset
 if($token.Kind -eq 'Comment' -and $token.Text -match '^# '){
  $source=$source.Remove($offset,$token.Extent.EndOffset-$offset)
 }elseif($token.Kind -notin @('NewLine','EndOfInput','LineContinuation','Comment') -and $token.Extent.StartColumnNumber -gt 1){
  # Remove indentation only before a token at the start of a statement line.
  # Token offsets keep quoted text and embedded Java source byte-identical.
  $indent=$token.Extent.StartColumnNumber-1
  if($source.Substring($offset-$indent,$indent) -match '^[ \t]+$'){$source=$source.Remove($offset-$indent,$indent)}
 }
}
if([Text.Encoding]::UTF8.GetByteCount($source) -gt 65536){throw "SUPERVISED_REPORT_ARTIFACT_TOO_LARGE: $([Text.Encoding]::UTF8.GetByteCount($source)) bytes"}
if($Check){if([IO.File]::ReadAllText($target).Replace("`r`n","`n") -cne $source.Replace("`r`n","`n")){throw 'SUPERVISED_REPORT_ARTIFACT_DRIFT'}}
else{[IO.File]::WriteAllText($target,$source,[Text.UTF8Encoding]::new($false))}
