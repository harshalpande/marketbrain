param([string]$ResultPath,[ValidateSet("Observe")][string]$Mode)
$ErrorActionPreference='Stop'
$d=@(Get-Command docker.exe -CommandType Application)[0].Source
$engine=@('--host','npipe:////./pipe/docker_engine')
$id=@(& $d @engine ps -q --no-trunc --filter 'label=com.docker.compose.service=marketbrain-service')
if($LASTEXITCODE -or $id.Count -ne 1 -or $id[0] -cnotmatch '^[a-f0-9]{64}$'){throw 'CONTAINER_UNAVAILABLE'}
$c=$id[0]
if((& $d @engine exec $c cat /proc/1/comm) -cne 'java' -or $LASTEXITCODE){throw 'JVM_REQUIRED'}
$out=@();$methods=@();$rows=0;$headers=0
function Finish {if($methods -match '(Telegram|Scheduler|Scheduling|BackfillWorker)'){$script:out+=@{frames=@($methods)}}}
& $d @engine logs --since 6m --tail 20000 $c 2>&1 |ForEach-Object {
 $rows++
 $line=[string]$_
 if($line -match '^"'){Finish;$methods=@();$headers++}
 if($line -match '\bat\s+(?:[^ (]*\/)?([a-zA-Z][\w.$]+)\(' -and $methods.Count -lt 100){$methods+=$Matches[1]}
}
Finish
$ok=$LASTEXITCODE -eq 0
@{passed=$ok;test='POLL_STACK_READBACK';ordersEnabled=$false;rows=$rows;headers=$headers;stacks=@($out|Select-Object -Last 8)}|ConvertTo-Json -Depth 6|Set-Content -LiteralPath $ResultPath