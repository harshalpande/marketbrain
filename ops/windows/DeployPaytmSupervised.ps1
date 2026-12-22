#Requires -Version 7.2
[CmdletBinding()]param([string]$OutputDirectory='C:\MarketBrainData\Review',[switch]$StageLockedPublisher)
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
Set-Location $root
$run=[guid]::NewGuid().ToString('N');$timer=[Diagnostics.Stopwatch]::StartNew();$saved=@{}
$null=New-Item -ItemType Directory -Path $OutputDirectory -Force
$path=Join-Path $OutputDirectory "paytm-supervised-deployment-$run.json"
$report=[ordered]@{version=1;runId=$run;status='REVIEW_REQUIRED';stage='PREPARATION';failure=$null;cleanup=@();elapsedSeconds=0;clockSource='VPS_ANCHORED_MONOTONIC';vpsAccuracyAssumed=$true;windowsClockGate=$false;readAccessVerified=$false;quotesTested=$false;ordersEnabled=$false;deploymentAttempted=$false;commands=@()}
function Save-DeploymentReport {$report.elapsedSeconds=$timer.Elapsed.TotalSeconds;[IO.File]::WriteAllText($path,($report|ConvertTo-Json -Depth 5))}
function Invoke-SupervisedDocker([string[]]$Arguments,[string]$Stage,[int]$Limit=30) {
 $report.stage=$Stage;Save-DeploymentReport
 # inspect/config can contain secrets: never print or persist their output.
 $v=Invoke-PaperRuntimeProcess $docker $Arguments $root $Limit
 $report.commands+=@{stage=$Stage;exitCode=$v.exitCode;elapsedSeconds=$v.elapsedSeconds}
 if($v.exitCode -ne 0){throw "SUPERVISED_DEPLOY_NATIVE_$Stage"}
 return $v.stdout.Trim()
}
try{
 Save-DeploymentReport
 . "$PSScriptRoot/PaytmSupervisedDeployment.ps1"
 $docker=(Get-Command docker.exe -CommandType Application|Select-Object -First 1).Source
 if(-not $docker){throw 'SUPERVISED_DEPLOY_DOCKER_MISSING'}
 if($env:DOCKER_HOST -or $env:DOCKER_CONTEXT){throw 'SUPERVISED_DEPLOY_LOCAL_DOCKER_REQUIRED'}
 $context=Invoke-SupervisedDocker @('context','show') 'CONTEXT'
 if((Invoke-SupervisedDocker @('context','inspect',$context,'--format','{{.Endpoints.docker.Host}}') 'ENDPOINT') -notmatch '^npipe://'){throw 'SUPERVISED_DEPLOY_LOCAL_DOCKER_REQUIRED'}
 Write-Host '[10%] Resolving deployment and preserving existing environment and protected mounts.'
 $ids=@((Invoke-SupervisedDocker @('ps','-aq','--filter','label=com.docker.compose.service=marketbrain-service') 'DISCOVERY') -split '\r?\n'|Where-Object {$_})
 if($ids.Count -ne 1){throw 'SUPERVISED_DEPLOY_CONTAINER_AMBIGUOUS'}
 $before=@((Invoke-SupervisedDocker @('inspect',$ids[0]) 'INSPECT')|ConvertFrom-Json)[0]
 $labels=$before.Config.Labels
 if((ConvertTo-PaperHostMount $labels.'com.docker.compose.project.working_dir') -cne (ConvertTo-PaperHostMount $root)){throw 'SUPERVISED_DEPLOY_WORKSPACE'}
 $files=@($labels.'com.docker.compose.project.config_files' -split ',')
 $override=Join-Path $root 'compose.paytm-supervised.yaml'
 if(@($files|Where-Object {(ConvertTo-PaperHostMount $_) -ceq (ConvertTo-PaperHostMount $override)}).Count -eq 0){$files+=$override}
 $expectedBefore=$before
 if($StageLockedPublisher){
  $access=Join-Path $OutputDirectory 'paper-publisher-credential-20261209-122050-2b1c76f7ab3b.json'
  if((Get-FileHash -LiteralPath $access).Hash -cne 'E8157FA870063AB3B61C44C4F1BA2A9828A131E6D3EF167089D6E6C81191CD6C'){throw 'PUBLISHER_CONNECTION_EVIDENCE_REQUIRED'}
  $expectedBefore=Get-LockedPublisherBaseline $before
  $overlay=Join-Path $root 'compose.paper-publisher.yaml'
  if($files -notcontains $overlay){$files+=$overlay}
 }
 $composeArgs=@('compose','--project-name',[string]$labels.'com.docker.compose.project')
 foreach($file in $files){
  $full=[IO.Path]::GetFullPath($file)
  if(-not $full.StartsWith($root+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $full -PathType Leaf)){throw 'SUPERVISED_DEPLOY_COMPOSE_FILE'}
  $composeArgs+=@('-f',$full)
 }
 $image="marketbrain-supervised-${run}:review"
 $values=Get-SupervisedDeploymentEnvironment $before $image
 if(-not (Test-Path -LiteralPath $values.MARKETBRAIN_PAPER_APPROVAL_KEY_HOST_FILE -PathType Leaf) -or -not (Test-Path -LiteralPath $values.MARKETBRAIN_REVIEW_HOST_DIRECTORY -PathType Container)){throw 'SUPERVISED_DEPLOY_EXISTING_MOUNT_MISSING'}
 Set-SupervisedProcessEnvironment $values $saved
 $plan=(Invoke-SupervisedDocker ($composeArgs+@('config','--format','json')) 'PLAN')|ConvertFrom-Json
 Assert-SupervisedComposePlan $plan $expectedBefore $image
 Write-Host '[30%] Configuration verified. Building a separate image; existing service remains running.'
 $null=Invoke-SupervisedDocker @('build','-f','marketbrain-service/Dockerfile','-t',$image,'marketbrain-service') 'BUILD' 1800
 $imageId=Invoke-SupervisedDocker @('image','inspect','--format','{{.Id}}',$image) 'IMAGE'
 $current=@((Invoke-SupervisedDocker @('inspect',$before.Id) 'BASELINE')|ConvertFrom-Json)[0]
 if($current.Image -cne $before.Image -or $current.State.StartedAt -cne $before.State.StartedAt){throw 'SUPERVISED_DEPLOY_BASELINE_CHANGED'}
 if($StageLockedPublisher){
  $client=@('java','-cp','/app/control','in.marketbrain.paper.PaperRuntimeControl','STATUS')
  $targets=@('writer')
  if((ConvertTo-PaperRuntimeEnvironment $before.Config.Env).MARKETBRAIN_PAPER_PUBLISHER_ENABLED -ceq 'true'){$targets+='publisher'}
  foreach($target in $targets){
   $argsForStatus=@('exec',$before.Id)+$client
   if($target -ceq 'publisher'){$argsForStatus+='--publisher'}
   if(((Invoke-SupervisedDocker $argsForStatus 'EXISTING_LOCK')|ConvertFrom-Json).state -cne 'LOCKED'){throw 'PUBLISHER_EXISTING_SESSION_ACTIVE'}
  }
 }
 Write-Host '[75%] Recreating only the application service with its existing mounts.'
 $report.deploymentAttempted=$true;Save-DeploymentReport
 $null=Invoke-SupervisedDocker ($composeArgs+@('up','-d','--no-deps','--no-build','--pull','never','marketbrain-service')) 'DEPLOY' 180
 $newId=Invoke-SupervisedDocker ($composeArgs+@('ps','-q','marketbrain-service')) 'NEW_CONTAINER'
 $after=@((Invoke-SupervisedDocker @('inspect',$newId) 'VERIFY')|ConvertFrom-Json)[0]
 if($after.Image -cne $imageId){throw 'SUPERVISED_DEPLOY_IMAGE_MISMATCH'}
 Assert-SupervisedDeploymentEnvironment $expectedBefore (ConvertTo-PaperRuntimeEnvironment $after.Config.Env)
 $baseline=$expectedBefore|ConvertTo-Json -Depth 50|ConvertFrom-Json
 $baseline.Config.Env=@($baseline.Config.Env|Where-Object {$_ -notmatch '^MARKETBRAIN_PAYTM_(SUPERVISED_ENABLED|AUTH_REHEARSAL_ENABLED)='})
 Assert-PaperRuntimePreserved $baseline $after
 $report.stage='HEALTH';Save-DeploymentReport
 $watch=[Diagnostics.Stopwatch]::StartNew();$ready=$false
 do{
  try{$r=Invoke-RestMethod 'http://127.0.0.1:8080/actuator/health' -NoProxy -TimeoutSec 5;if($r.status -eq 'UP'){$ready=$true;break}}catch{}
  Write-Progress -Activity 'Application startup' -PercentComplete 90 -Status "$([int]$watch.Elapsed.TotalSeconds)/180 seconds"
  Start-Sleep -Seconds 3
 }while($watch.Elapsed.TotalSeconds -lt 180)
 if(-not $ready){throw 'SUPERVISED_DEPLOY_HEALTH_TIMEOUT'}
 $report.status='SUPERVISED_DEPLOYMENT_PASSED_LOGIN_PENDING'
 if($StageLockedPublisher){
  $report.status='REVIEW_REQUIRED'
  foreach($target in @('writer','publisher')){
   $argsForStatus=@('exec',$after.Id)+$client
   if($target -ceq 'publisher'){$argsForStatus+='--publisher'}
   $receipt=(Invoke-SupervisedDocker $argsForStatus 'VERIFY_LOCK')|ConvertFrom-Json
   if($receipt.version -cne 'PAPER_RUNTIME_CONTROL_V1' -or $receipt.state -cne 'LOCKED' -or $receipt.actionExecutionEnabled -ne $false){throw 'PUBLISHER_CONTROL_LOCK_UNVERIFIED'}
  }
  $operator=(Invoke-SupervisedDocker @('exec',$after.Id,'java','-cp','/app/control','in.marketbrain.paper.PaperRuntimeControl','CHECK','--operator') 'VERIFY_OPERATOR')|ConvertFrom-Json
  if($operator.version -cne 'PAPER_RUNTIME_CONTROL_V1' -or $operator.state -cne 'LOCKED' -or $operator.actionExecutionEnabled -ne $false){throw 'PUBLISHER_OPERATOR_LOCK_UNVERIFIED'}
  $report.status='PUBLISHER_OPERATOR_DEPLOYED_LOCKED'
 }
}catch{$report.failure=if($_.Exception.Message -cmatch '^[A-Z][A-Z0-9_]+$'){$_.Exception.Message}else{'SUPERVISED_DEPLOY_STEP_FAILED'};$report.failureLine=$_.InvocationInfo.ScriptLineNumber;$report.failureScript=[IO.Path]::GetFileName($_.InvocationInfo.ScriptName);$report.failureType=$_.Exception.GetType().Name}
finally{
 if($saved.Count){Restore-SupervisedProcessEnvironment $saved}
 $report.cleanup+='PROCESS_ENVIRONMENT_RESTORED'
 Save-DeploymentReport;Write-Progress -Activity 'Application startup' -Completed
 Write-Host "[100%] $($report.status). Automatic collection report: $path"
}
if($report.failure){throw "Deployment stopped at $($report.stage): $($report.failure). Existing service replaced only if deploymentAttempted=true in the report."}
