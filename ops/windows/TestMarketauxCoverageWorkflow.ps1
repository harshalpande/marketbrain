#Requires -Version 7.2
$ErrorActionPreference='Stop'
. "$PSScriptRoot/MarketauxCoverage.ps1"
$root=Join-Path ([IO.Path]::GetTempPath()) ('marketaux-fixture-'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($root)
try{
 $now=1797370000L
 $clock={ $now }.GetNewClosure()
 $fixture={@{uuid='cc983cc3-4aed-4bec-acfa-9465c96131de';url='https://example.test/report';published_at='2026-12-15T06:00:00Z';title='UNRETAINED_CONTENT';entities=@(@{country='in';symbol='IDEA.NS'})}}
 function Assert-Equal($actual,$expected){if($actual -ne $expected){throw "Expected $expected, got $actual"}}
 $r=Invoke-MarketauxPoll $root $fixture -AccessCheck -Clock $clock
 Assert-Equal $r.requestsLast24h 2
 Assert-Equal $r.today.unique 1
 $r=Invoke-MarketauxPoll $root {@{uuid='cc983cc3-4aed-4bec-acfa-9465c96131de';url='https://example.test/updated'}} -AccessCheck -Clock $clock
 Assert-Equal $r.today.duplicates 1
 $state=Get-MarketauxState $root $now
 $item=@($state.articles.Values)[0]
 Assert-Equal $item.providerSymbols[0] 'IDEA.NS'
 Assert-Equal $r.today.timedUnique 1
 Assert-Equal $item.firstSeen $now
 Assert-Equal $item.published ([datetimeoffset]'2026-12-15T06:00:00Z').ToUnixTimeSeconds()
 if([IO.File]::ReadAllText((Join-Path $root 'coverage.json')).Contains('UNRETAINED_CONTENT')){throw 'Unexpected retained field'}
 $s=Get-MarketauxState $root $now;$s.pilotStart=$now;Write-MarketauxJson (Join-Path $root 'coverage.json') $s
 $r=Invoke-MarketauxPoll $root {throw 'Should not fetch'} -Clock $clock
 Assert-Equal $r.status 'RECENT_POLL'
 $r=Invoke-MarketauxPoll $root {throw 'MARKETAUX_CONNECTION_FAILED'} -AccessCheck -Clock $clock
 Assert-Equal $r.today.failures 1
 Assert-Equal $r.requestsLast24h 4
 for($i=0;$i -lt 21;$i++){$r=Invoke-MarketauxPoll $root {} -AccessCheck -Clock $clock}
 Assert-Equal $r.requestsLast24h 25
 $r=Invoke-MarketauxPoll $root {throw 'Budget exceeded'} -AccessCheck -Clock $clock
 Assert-Equal $r.status 'BUDGET_REACHED'
 $later={1797456401L}
 $r=Invoke-MarketauxPoll $root {throw 'MARKETAUX_HTTP_429'} -Clock $later
 Assert-Equal $r.requestsLast24h 1
 $r=Invoke-MarketauxPoll $root {} -AccessCheck -Clock $later
 Assert-Equal $r.status 'PROVIDER_PAUSED'
 $r=Invoke-MarketauxPoll $root $fixture -Clock {1798670000L}
 Assert-Equal $r.status 'COLLECTED'
 Assert-Equal $r.today.duplicates 1
 Assert-Equal $r.requestsLast24h 1
 $handle=[IO.File]::Open((Join-Path $root 'coverage.lock'),'Open','ReadWrite','None')
 try{
  $blocked=$false
  try{Invoke-MarketauxPoll $root {} -Clock $later}catch [IO.IOException]{$blocked=$true}
  Assert-Equal $blocked $true
 }finally{$handle.Dispose()}
 # Exercise the normal setup entry point using Windows DPAPI and a simulated scheduler/provider.
 $profileRoot=Join-Path $root 'profile'
 $originalLocal=$env:LOCALAPPDATA
 try{
  $env:LOCALAPPDATA=$profileRoot
  function Read-Host {param($Prompt,[switch]$AsSecureString) ConvertTo-SecureString 'fixture-only' -AsPlainText -Force}
  function Get-ScheduledTask {}
  function New-ScheduledTaskTrigger {[pscustomobject]@{StartBoundary='';EndBoundary='';Enabled=$true;DaysInterval=1}}
  function New-ScheduledTaskAction { 'fixture action' }
  function New-ScheduledTaskSettingsSet { 'fixture settings' }
  function New-ScheduledTaskPrincipal { 'fixture principal' }
  function Register-ScheduledTask {param($Trigger) Assert-Equal $Trigger.Count 24; Assert-Equal @($Trigger|Where-Object EndBoundary).Count 0}
  function Start-ScheduledTask {
   $installRoot=Get-MarketauxRoot
   $key=Get-Content (Join-Path $installRoot 'token.dpapi') -Raw|ConvertTo-SecureString
   try{Assert-Equal ([Net.NetworkCredential]::new('',$key).Password) 'fixture-only'}finally{$key.Dispose()}
   $null=Invoke-MarketauxPoll $installRoot {@{url='https://example.test/fixture'}}
  }
  & "$PSScriptRoot/InstallMarketauxCoverage.ps1"
  $latest=Get-Content -Raw (Join-Path (Get-MarketauxRoot) 'latest.json')|ConvertFrom-Json
  Assert-Equal $latest.status 'COLLECTED'
  $beforeState=(Get-FileHash (Join-Path (Get-MarketauxRoot) 'coverage.json')).Hash
  $installed=[pscustomobject]@{
   Description='MarketBrain 14-day Marketaux Free coverage pilot'
   Principal=@{UserId=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value}
   Actions=@(@{Execute=(Get-Process -Id $PID).Path;Arguments=('-NoProfile -NonInteractive -File "'+(Join-Path $PSScriptRoot 'InvokeMarketauxCoverage.ps1')+'"')})
   Settings=@{Enabled=$true}
   Triggers=@(1..24|ForEach-Object {[pscustomobject]@{EndBoundary='2026-12-29T00:00:00+05:30'}})
  }
  function Get-ScheduledTask {return $installed}
  function Set-ScheduledTask {param($TaskName,$TaskPath,$Trigger) $installed.Triggers=$Trigger}
  function Read-Host {throw 'Upgrade unexpectedly requested a credential'}
  & "$PSScriptRoot/InstallMarketauxCoverage.ps1" -UpgradeExisting
  function Set-ScheduledTask {throw 'Already upgraded'}
  & "$PSScriptRoot/InstallMarketauxCoverage.ps1" -UpgradeExisting
  Assert-Equal (Get-FileHash (Join-Path (Get-MarketauxRoot) 'coverage.json')).Hash $beforeState
 }finally{$env:LOCALAPPDATA=$originalLocal}
 Write-Host 'MARKETAUX_OFFLINE_COVERAGE_CHECKS_PASSED'
}finally{
 if((Split-Path $root -Parent) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or (Split-Path $root -Leaf) -notmatch '^marketaux-fixture-[a-f0-9]{32}$'){throw 'Fixture path mismatch'}
 Remove-Item -LiteralPath $root -Recurse
}
