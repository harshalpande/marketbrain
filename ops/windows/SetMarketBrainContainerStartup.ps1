#Requires -Version 7.2
[CmdletBinding()]
param([switch]$VerifyOnly)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
function Invoke-Docker([string[]]$Arguments) {
    $output = & docker.exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Docker command failed: $($Arguments[0])" }
    $output
}
if ($env:DOCKER_HOST -or $env:DOCKER_CONTEXT) { throw 'Use the local Docker Desktop context.' }
$context = Invoke-Docker @('context','show')
$endpoint = Invoke-Docker @('context','inspect',$context,'--format','{{.Endpoints.docker.Host}}')
if ($endpoint -notlike 'npipe://*') { throw 'Local Docker Desktop required.' }
$containers = [ordered]@{}
foreach ($service in 'marketbrain-service','marketbrain-ui') {
    $ids = @(Invoke-Docker @('ps','-aq','--filter',"label=com.docker.compose.service=$service",
        '--filter',"label=com.docker.compose.project.working_dir=$root"))
    if ($ids.Count -ne 1) { throw "Expected one existing $service container for $root, found $($ids.Count)." }
    $containers[$service] = $ids[0]
}
foreach ($entry in $containers.GetEnumerator()) {
    if (!$VerifyOnly) {
        $null = Invoke-Docker @('update','--restart=always',$entry.Value)
        $running = Invoke-Docker @('inspect','--format','{{.State.Running}}',$entry.Value)
        if ($running -eq 'false') { $null = Invoke-Docker @('start',$entry.Value) }
    }
    $state = Invoke-Docker @('inspect','--format','{{.State.Running}} {{.HostConfig.RestartPolicy.Name}}',$entry.Value)
    if ($state -ne 'true always') { throw "$($entry.Key) startup check failed: $state" }
    Write-Host "$($entry.Key) running, restart policy always"
}
$timer = [Diagnostics.Stopwatch]::StartNew()
do {
    try {
        $health = Invoke-RestMethod 'http://127.0.0.1:8080/actuator/health' -NoProxy -TimeoutSec 5
        $ui = Invoke-WebRequest 'http://127.0.0.1:8081/' -NoProxy -TimeoutSec 5
        if ($health.status -eq 'UP' -and $ui.StatusCode -eq 200 -and $ui.Content -match '(?i)<html') {
            Write-Host '[100%] MARKETBRAIN_BACKEND_AND_UI_VERIFIED'
            return
        }
    } catch { Write-Verbose $_.Exception.Message }
    Write-Progress -Activity 'Checking backend and UI' -Status "$([int]$timer.Elapsed.TotalSeconds) seconds"
    Start-Sleep -Seconds 3
} while ($timer.Elapsed.TotalSeconds -lt 120)
throw 'Containers have the expected restart policy but the application or UI failed its HTTP readiness check.'
