#Requires -Version 7.2
[CmdletBinding()]param([switch]$BookAndRestart,[string]$ReviewDirectory='C:\MarketBrainData\Review')
$ErrorActionPreference='Stop'
. "$PSScriptRoot/PaperRuntimeReview.ps1"
$root=(Resolve-Path "$PSScriptRoot/../..").Path
$source=Join-Path $ReviewDirectory 'paytm-supervised-login-06a1833fd44e447284d25916310c0af2.json'
$id=[guid]::NewGuid().ToString('N')
$file=Join-Path $ReviewDirectory "paytm-supervised-ledger-$id.json"
$report=[ordered]@{version=1;readAccessVerified=$false;quotesTested=$false;windowsClockGate=$false;vpsAccuracyAssumed=$true;cleanup=@();runId=$id;sourceRun='06a1833fd44e447284d25916310c0af2';stage='PREPARATION';status='REVIEW_REQUIRED';failure=$null;ordersEnabled=$false;checks=@()}
function Save-PilotCheckpoint([int]$Percent,[string]$Stage){
 $report.stage=$Stage
 Write-Progress -Activity 'Persistent paper portfolio' -PercentComplete $Percent -Status $Stage
 Write-Host "[$Percent%] $Stage"
 [IO.File]::WriteAllText("$file.tmp",($report|ConvertTo-Json -Depth 4))
 [IO.File]::Move("$file.tmp",$file,$true)
}
function Invoke-PilotDocker([string[]]$Arguments,[int]$Seconds=30,[byte[]]$InputBytes=$null){
 $r=Invoke-PaperRuntimeProcess $docker $Arguments $root $Seconds $InputBytes -PilotReportBase64:($null -ne $InputBytes)
 if($r.exitCode -ne 0){
  if($r.stderr -match '(?m)^PAPER_IMPORT_[A-Z0-9_]+\s*$'){throw $Matches[0].Trim()}
  throw "PILOT_DOCKER_FAILED_$($report.stage)"
 }
 $r.stdout.Trim()
}
function Invoke-Ledger([string]$Mode){
 Invoke-PilotDocker @('exec','-i',$container,'java','-Dloader.main=in.marketbrain.paper.PaperPilotLedgerImport','-cp','/app/app.jar','org.springframework.boot.loader.launch.PropertiesLauncher',$Mode) 55 $encoded
}
try{
 Save-PilotCheckpoint 5 'VERIFY_SOURCE'
 $bytes=[IO.File]::ReadAllBytes($source)
 if([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -cne 'CEAF01BB676D301272D0C38B8138E2EA6B41B427843739ABE779CB9350DAB402'){throw 'PILOT_SOURCE_CHANGED'}
 $encoded=[Text.Encoding]::ASCII.GetBytes([Convert]::ToBase64String($bytes))
 $docker=(Get-Command docker.exe -CommandType Application|Select-Object -First 1).Source
 if($env:DOCKER_HOST -or $env:DOCKER_CONTEXT){throw 'PILOT_LOCAL_DOCKER_REQUIRED'}
 $context=Invoke-PilotDocker @('context','show')
 if((Invoke-PilotDocker @('context','inspect',$context,'--format','{{.Endpoints.docker.Host}}')) -notmatch '^npipe://'){throw 'PILOT_LOCAL_DOCKER_REQUIRED'}
 $container=Invoke-PilotDocker @('ps','-q','--filter','label=com.docker.compose.service=marketbrain-service')
 if($container -cnotmatch '^[a-f0-9]{12}$'){throw 'PILOT_CONTAINER_AMBIGUOUS'}
 $work=Invoke-PilotDocker @('inspect','--format','{{index .Config.Labels "com.docker.compose.project.working_dir"}}',$container)
 if([IO.Path]::GetFullPath($work) -ine $root){throw 'PILOT_WORKSPACE_MISMATCH'}
 Save-PilotCheckpoint 25 'CHECK_TRANSACTION_AND_ROLLBACK'
 if((Invoke-Ledger preview) -cne 'PAPER_IMPORT_PREVIEW_VERIFIED'){throw 'PILOT_PREVIEW_FAILED'}
 $report.checks+='PREVIEW_VERIFIED'
 $report.status='PAPER_IMPORT_PREVIEW_VERIFIED'
 if($BookAndRestart){
  $report.status='REVIEW_REQUIRED'
  Save-PilotCheckpoint 50 'BOOK_RECONCILED_FILLS'
  $receipt=Invoke-Ledger apply
  if($receipt -cnotin 'PAPER_IMPORT_BOOKED','PAPER_IMPORT_ALREADY_BOOKED'){throw 'PILOT_BOOKING_UNCONFIRMED'}
  $report.checks+=$receipt
  Save-PilotCheckpoint 70 'RESTART_APPLICATION'
  $before=Invoke-PilotDocker @('inspect','--format','{{.State.StartedAt}}',$container)
  $null=Invoke-PilotDocker @('restart','--time','30',$container) 70
  $after=Invoke-PilotDocker @('inspect','--format','{{.State.StartedAt}}',$container)
  if(!$after -or $after -ceq $before){throw 'PILOT_RESTART_UNCONFIRMED'}
  $timer=[Diagnostics.Stopwatch]::StartNew()
  $healthy=$false
  do {
   try{$healthy=(Invoke-RestMethod 'http://127.0.0.1:8080/actuator/health' -NoProxy -TimeoutSec 5).status -ceq 'UP'}catch{}
   if(!$healthy){Start-Sleep -Seconds 2}
  }while(!$healthy -and $timer.Elapsed.TotalSeconds -lt 120)
  if(!$healthy){throw 'PILOT_APPLICATION_HEALTH'}
  Save-PilotCheckpoint 90 'READ_BOOKED_HISTORY_AFTER_RESTART'
  if((Invoke-Ledger verify) -cne 'PAPER_IMPORT_PERSISTENCE_VERIFIED'){throw 'PILOT_RESTART_READ_FAILED'}
  $report.checks+='APPLICATION_RESTART_AND_LEDGER_VERIFIED'
  $report.status='PAPER_IMPORT_PERSISTENCE_VERIFIED'
 }
}catch{
 $report.failure=if($_.Exception.Message -cmatch '^[A-Z][A-Z0-9_]{1,90}$'){$_.Exception.Message}else{"PILOT_FAILED_$($report.stage)"}
}finally{
 Save-PilotCheckpoint 100 $report.stage
 Write-Progress -Activity 'Persistent paper portfolio' -Completed
 Write-Host "$($report.status)  Report: $file"
}
if($report.failure){throw $report.failure}
