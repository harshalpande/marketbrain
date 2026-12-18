#Requires -Version 7.5
param([Parameter(Mandatory)][string]$ResultPath,[ValidateSet('Apply','Observe')][string]$Mode)
$ErrorActionPreference='Stop'
$name='MarketBrain-Marketaux-Free-Coverage'
$revision='985f1793da82cee8a6ddf54e37d162e188ebe970'
$result=@{passed=$false;ordersEnabled=$false;stage='Inspect task'}
try{
 $task=Get-ScheduledTask -TaskName $name -TaskPath '\'
 $result.elevated=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
 if($task.Actions.Count -ne 1 -or $task.Actions[0].Arguments -notmatch '^-NoProfile -NonInteractive -File "([^"]+\\ops\\windows\\InvokeMarketauxCoverage\.ps1)"$'){throw 'Unexpected collector action'}
 $repo=Split-Path (Split-Path (Split-Path $Matches[1]))
 Push-Location $repo
 try{
  $result.stage='Verify checkout'
  if((git branch --show-current) -cne 'main' -or $LASTEXITCODE -ne 0){throw 'Unexpected checkout'}
  if((git status --porcelain --untracked-files=no) -or $LASTEXITCODE -ne 0){throw 'Tracked local changes'}
  if($Mode -eq 'Apply'){
   $result.stage='Fetch release'
   $null=git fetch origin main 2>&1
   if($LASTEXITCODE -ne 0 -or (git rev-parse FETCH_HEAD) -cne $revision){throw 'Could not verify release'}
   $null=git merge --ff-only $revision 2>&1
   if($LASTEXITCODE -ne 0){throw 'Update failed'}
  }
  $result.releaseInstalled=(git rev-parse HEAD) -ceq $revision
  if(!$result.releaseInstalled){throw 'Expected release missing'}
  if($Mode -eq 'Apply'){
   $result.stage='Upgrade task triggers'
   & .\ops\windows\InstallMarketauxCoverage.ps1 -UpgradeExisting
  }
  $current=Get-ScheduledTask -TaskName $name -TaskPath '\'
  $result.triggers=@($current.Triggers).Count
  $result.expiringTriggers=@($current.Triggers|Where-Object EndBoundary).Count
  $result.passed=$result.triggers -eq 24 -and $result.expiringTriggers -eq 0
 }finally{Pop-Location}
}catch{$result.failure=$_.FullyQualifiedErrorId}
[IO.File]::WriteAllText($ResultPath,($result|ConvertTo-Json))
if(!$result.passed){exit 1}
