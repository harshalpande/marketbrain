#requires -Version 7.5
param([Parameter(Mandatory)][string]$ResultPath,[ValidateSet('Observe')][string]$Mode='Observe')
$ErrorActionPreference='Stop'
$docker=@(Get-Command docker.exe -CommandType Application)[0].Source
$engine=@('--host','npipe:////./pipe/docker_engine')
$id=@(& $docker @engine ps -q --no-trunc --filter 'label=com.docker.compose.service=marketbrain-service')
if($LASTEXITCODE -or $id.Count -ne 1 -or $id[0] -cnotmatch '^[a-f0-9]{64}$'){throw 'CONTAINER_UNAVAILABLE'}
$target=$id[0]
$report=Get-Item -LiteralPath 'C:\MarketBrainData\Review\paytm-supervised-login-e0dccbeb03954823893c94e264edcd23.json'
$end=$report.LastWriteTimeUtc
$counts=@{};$events=@()
& $docker @engine logs --timestamps --since ($end.AddMinutes(-60).ToString('o')) --until ($end.AddMinutes(1).ToString('o')) --tail 5000 $target 2>&1 | ForEach-Object {
 $line=[string]$_
 if($line -match 'Telegram poll failed; retrying safely in (\d+) seconds \((\w+)\)'){
  $kind=switch($matches[2]){'TelegramTransportException'{'TRANSPORT'} 'IllegalStateException'{'STATE'} default{'OTHER'}}
  $counts[$kind]=1+[int]$counts[$kind]
  if($events.Count -lt 70){$events+=@{utc=$line.Substring(0,19);kind=$kind}}
 }
}
$ok=$LASTEXITCODE -eq 0
@{passed=$ok;ordersEnabled=$false;test='EXPIRY_POLL_LOG_OBSERVATION';untilUtc=$end.ToString('o');counts=$counts;events=$events}|ConvertTo-Json -Depth 5|Set-Content -LiteralPath $ResultPath
if(!$ok){exit 1}