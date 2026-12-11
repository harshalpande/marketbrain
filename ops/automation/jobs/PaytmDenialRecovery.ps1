param([string]$ResultPath,[ValidateSet("Observe")][string]$Mode)
$ErrorActionPreference='Stop'
$d=@(Get-Command docker.exe -CommandType Application)[0].Source
$engine=@('--host','npipe:////./pipe/docker_engine')
$id=@(& $d @engine ps -q --no-trunc --filter 'label=com.docker.compose.service=marketbrain-service')
if($LASTEXITCODE -or $id.Count -ne 1 -or $id[0] -cnotmatch '^[a-f0-9]{64}$'){throw 'CONTAINER_UNAVAILABLE'}
$c=$id[0]
if((& $d @engine exec $c cat /proc/1/comm) -cne 'java' -or $LASTEXITCODE){throw 'JVM_REQUIRED'}
$out=@()
foreach($n in 1,2){
 $since=(& $d @engine exec $c date -u '+%Y-%m-%dT%H:%M:%SZ')
 & $d @engine exec $c kill -QUIT 1
 if($LASTEXITCODE){throw 'DUMP_UNAVAILABLE'}
 Start-Sleep -Seconds 2
 $reading=$false;$frames=@()
 & $d @engine logs --since $since --tail 12000 $c 2>&1|ForEach-Object {
 $line=[string]$_
 if($line -match '^"'){$reading=$line -match '^"scheduling-[0-9]+"'}
 if($reading -and $line -match '^\s+at (?:[A-Za-z0-9.@_-]+/)?([\w.$]+)\('){if($frames.Count -lt 100){$frames+=$Matches[1]}}
 }
 if($LASTEXITCODE){throw 'DUMP_LOG_UNAVAILABLE'}
 $out+=@{frames=$frames;utc=$since}
 if($n -eq 1){Start-Sleep -Seconds 12}
}
@{test='TELEGRAM_SCHEDULER_STACK';passed=$true;ordersEnabled=$false;samples=$out}|ConvertTo-Json -Depth 5|Set-Content -LiteralPath $ResultPath