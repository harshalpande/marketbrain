param([string]$ResultPath,[ValidateSet('Observe')][string]$Mode)
$ErrorActionPreference='Stop'
#Requires -Version 7.2
function Resolve-PaytmQuoteMappingFromCsv {
 param([Parameter(Mandatory)][string]$Csv,[Parameter(Mandatory)][string]$Symbol,[Parameter(Mandatory)][string]$Sha256)
 if($Symbol -cnotmatch '^[A-Z0-9][A-Z0-9&-]{0,29}$' -or $Sha256 -cnotmatch '^[A-F0-9]{64}$'){throw 'SUPERVISED_MAPPING_INPUT_INVALID'}
 if([Text.Encoding]::UTF8.GetByteCount($Csv) -gt 4194304){throw 'SUPERVISED_MAPPING_TOO_LARGE'}
 $rows=@(ConvertFrom-Csv -InputObject $Csv -ErrorAction Stop)
 if($rows.Count -eq 0 -or $rows.Count -gt 30000){throw 'SUPERVISED_MAPPING_ROWS_INVALID'}
 foreach($name in @('security_id','symbol','exchange','series','segment','instrument_type')){
  if(-not $rows[0].PSObject.Properties[$name]){throw 'SUPERVISED_MAPPING_SCHEMA_INVALID'}
 }
 $matchingRows=@($rows|Where-Object {$_.symbol -ceq $Symbol -and $_.exchange -ceq 'NSE' -and $_.series -ceq 'EQ' -and $_.segment -ceq 'E' -and $_.instrument_type -ceq 'ES'})
 if($matchingRows.Count -ne 1 -or $matchingRows[0].security_id -cnotmatch '^[1-9][0-9]{0,7}$'){throw 'SUPERVISED_MAPPING_NOT_UNIQUE'}
 $id=$matchingRows[0].security_id
 if(@($rows|Where-Object {$_.exchange -ceq 'NSE' -and $_.security_id -ceq $id}).Count -ne 1){throw 'SUPERVISED_MAPPING_ID_CONFLICT'}
 return [ordered]@{symbol=$Symbol;securityId=[int]$id;exchange='NSE';series='EQ';segment='E';instrumentType='ES';source='PAYTM_PUBLIC_EQUITY_MASTER';sha256=$Sha256;localUniverseVerified=$false}
}
function Get-PaytmQuoteMapping {
 param([Parameter(Mandatory)][string]$Symbol)
 # Public reference data only. No broker credentials; no fallback URL or redirects.
 $handler=[Net.Http.HttpClientHandler]::new();$handler.AllowAutoRedirect=$false
 $client=[Net.Http.HttpClient]::new($handler);$client.Timeout=[TimeSpan]::FromSeconds(25);$client.MaxResponseContentBufferSize=4194304
 $response=$null
 try {
  $response=$client.GetAsync('https://developer.paytmmoney.com/data/v1/scrips/equity_security_master.csv').GetAwaiter().GetResult()
  if([int]$response.StatusCode -ne 200){throw 'SUPERVISED_MAPPING_DOWNLOAD_FAILED'}
  $bytes=$response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
  $hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
  $csv=[Text.UTF8Encoding]::new($false,$true).GetString($bytes).TrimStart([char]0xFEFF)
  Resolve-PaytmQuoteMappingFromCsv -Csv $csv -Symbol $Symbol -Sha256 $hash
 } catch {
  if($_.Exception.Message -cmatch '^SUPERVISED_MAPPING_[A-Z_]+$'){throw}
  throw 'SUPERVISED_MAPPING_DOWNLOAD_OR_PARSE_FAILED'
 } finally {if($response){$response.Dispose()};$client.Dispose();$handler.Dispose()}
}
# Fixed saved-universe read. Only the existing local paper read token is read into
# process memory. No broker login, gateway changes, database writes or orders.
function Invoke-UniverseDocker([string[]]$Arguments) {
 $exe=(Get-Command docker.exe -CommandType Application -ErrorAction Stop|Select-Object -First 1).Source
 $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$exe;$info.UseShellExecute=$false;$info.CreateNoWindow=$true
 $info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
 foreach($arg in (@('--host','npipe:////./pipe/docker_engine')+$Arguments)){$info.ArgumentList.Add($arg)}
 $p=[Diagnostics.Process]::new();$p.StartInfo=$info
 try{
  $null=$p.Start();$stdout=$p.StandardOutput.ReadToEndAsync();$stderr=$p.StandardError.ReadToEndAsync()
  if(-not $p.WaitForExit(10000)){try{$p.Kill($true)}catch{};throw 'UNIVERSE_DOCKER_TIMEOUT'}
  if($p.ExitCode -ne 0){throw 'UNIVERSE_DOCKER_FAILED'}
  $value=$stdout.GetAwaiter().GetResult()
  if($value.Length -gt 4096){throw 'UNIVERSE_DOCKER_OUTPUT_REJECTED'}
  return $value.Trim()
 }finally{$p.Dispose()}
}
function Invoke-SupervisedUniverseProbe {
 $r=[ordered]@{version=1;test='SUPERVISED_SAVED_UNIVERSE_PROBE';passed=$false;ordersEnabled=$false;brokerCredentialsUsed=$false;failure=$null}
 $token=$null;$headers=$null
 try{
  $id=Invoke-UniverseDocker -Arguments @('ps','-q','--filter','label=com.docker.compose.service=marketbrain-service','--filter','status=running')
  if($id -cnotmatch '^[a-f0-9]{12,64}$'){throw 'UNIVERSE_APPLICATION_NOT_UNIQUE'}
  $token=Invoke-UniverseDocker -Arguments @('exec',$id,'printenv','MARKETBRAIN_PAPER_READ_TOKEN')
  if($token -cnotmatch '^[A-Za-z0-9_-]{32,128}$'){throw 'UNIVERSE_LOCAL_TOKEN_INVALID'}
  $headers=@{'X-MarketBrain-Paper-Read-Token'=$token;'X-MarketBrain-Paytm-Supervised'='supervised-paper'}
  $v=Invoke-RestMethod -Uri 'http://127.0.0.1:8080/api/v1/paytm/supervised/universe-match' -Method Post -NoProxy -TimeoutSec 10 -MaximumRedirection 0 -Headers $headers -ContentType 'application/json' -Body '{"symbol":"IDEA"}'
  if($v.status -cnotmatch '^[A-Z_]{1,100}$' -or $v.ordersEnabled -ne $false -or $v.snapshotMatched -isnot [bool]){throw 'UNIVERSE_RESPONSE_INVALID'}
  $safe=[ordered]@{status=[string]$v.status;snapshotMatched=$v.snapshotMatched;ordersEnabled=$false}
  $patterns=@{symbol='^IDEA$';snapshotId='^[a-f0-9-]{36}$';observedOn='^[0-9]{4}-[0-9]{2}-[0-9]{2}$';isin='^[A-Z]{2}[A-Z0-9]{9}[0-9]$';instrumentId='^[1-9][0-9]{0,18}$'}
  foreach($name in $patterns.Keys){if($v.PSObject.Properties[$name]){if([string]$v.$name -cnotmatch $patterns[$name]){throw 'UNIVERSE_RESPONSE_INVALID'};$safe[$name]=$v.$name}}
  foreach($name in @('currentMembershipVerified','providerIsinVerified')){if($v.PSObject.Properties[$name]){if($v.$name -isnot [bool] -or $v.$name){throw 'UNIVERSE_RESPONSE_INVALID'};$safe[$name]=$false}}
  $r.universeMatch=$safe
  $r.passed=($v.status -ceq 'LOCAL_SNAPSHOT_SYMBOL_ISIN_MATCHED' -and $v.snapshotMatched -eq $true -and $v.symbol -ceq 'IDEA')
 }catch{$r.failure=if($_.Exception.Message -cmatch '^UNIVERSE_[A-Z_]+$'){$_.Exception.Message}else{'UNIVERSE_PROBE_FAILED'}}
 finally{$token=$null;$headers=$null}
 return $r
}
# Public master plus existing saved-universe endpoint. No broker login or writes.
function Invoke-SupervisedIdentityProbe {
 $r=[ordered]@{test='PROVIDER_AND_SAVED_UNIVERSE_IDENTITY';passed=$false;ordersEnabled=$false;currentMembershipVerified=$false;providerIsinVerified=$false;failure=$null}
 try{
  $m=Get-PaytmQuoteMapping -Symbol IDEA
  $u=Invoke-SupervisedUniverseProbe
  if(-not $u.passed -or $u.universeMatch.symbol -cne $m.symbol -or $m.exchange -cne 'NSE' -or $m.series -cne 'EQ' -or $m.instrumentType -cne 'ES'){throw 'IDENTITY_CORROBORATION_FAILED'}
  # Explicit fields only: no raw CSV, local token, or unknown provider values.
  if($m.symbol -cne 'IDEA' -or [string]$m.securityId -cnotmatch '^[1-9][0-9]{0,7}$' -or $m.sha256 -cnotmatch '^[A-F0-9]{64}$'){throw 'IDENTITY_MAPPING_REJECTED'}
  $r.mapping=@{symbol=$m.symbol;securityId=[int]$m.securityId;exchange='NSE';series='EQ';sha256=$m.sha256;source='PAYTM_PUBLIC_EQUITY_MASTER'}
  $r.savedUniverse=$u.universeMatch
  $r.passed=$true;$r.status='SYMBOL_CORROBORATED_FULL_IDENTITY_PENDING'
 }catch{$r.status='REVIEW_REQUIRED';$r.failure='IDENTITY_PROBE_FAILED'}
 return $r
}

 $r=Invoke-SupervisedIdentityProbe; $r|ConvertTo-Json -Depth 5|Set-Content -LiteralPath $ResultPath; if(!$r.passed){exit 1}