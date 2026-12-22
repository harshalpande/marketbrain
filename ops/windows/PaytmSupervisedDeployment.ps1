# Definitions only. Reuse guarded environment and Docker Desktop mount conversion.
. (Join-Path $PSScriptRoot 'PaperRuntimeDeployment.ps1')
function Get-LockedPublisherBaseline($Before) {
 $baseline=$Before|ConvertTo-Json -Depth 50|ConvertFrom-Json
 $old=ConvertTo-PaperRuntimeEnvironment $baseline.Config.Env
 if($old.MARKETBRAIN_EXECUTION_MODE -cne 'PAPER' -or $old.MARKETBRAIN_PAPER_REVIEW_ENABLED -cne 'true' -or
    $old.MARKETBRAIN_PAPER_REVIEW_CREDENTIAL_MODE -cne 'PROCESS_MEMORY' -or $old.MARKETBRAIN_PAYTM_SUPERVISED_ENABLED -cne 'true'){
    throw 'PUBLISHER_EXISTING_PAPER_REVIEW_REQUIRED'
 }
 $settings=@{MARKETBRAIN_PAPER_REVIEW_QUOTE_PROVIDER='PAYTM';MARKETBRAIN_PAPER_REVIEW_POLICY_ID='PAPER_PAYTM_TEST_100S_V1';MARKETBRAIN_PAPER_PUBLISHER_ENABLED='true';MARKETBRAIN_PAPER_PUBLISHER_ACTIVATION='REVIEW_ONLY';MARKETBRAIN_PAPER_PUBLISHER_CREDENTIAL_MODE='PROCESS_MEMORY'}
 $baseline.Config.Env=@($baseline.Config.Env|Where-Object {-not $settings.ContainsKey(($_ -split '=',2)[0])})
 foreach($key in $settings.Keys){$baseline.Config.Env+=($key+'='+$settings[$key])}
 $mount='/run/marketbrain-publisher'
 $options='rw,noexec,nosuid,nodev,size=65536,mode=0700,uid=0,gid=0'
 if(@($Before.Mounts|Where-Object { $_.Destination -ceq $mount -and $_.Type -cne 'tmpfs' }).Count){throw 'PUBLISHER_MOUNT_CONFLICT'}
 if($baseline.HostConfig.Tmpfs.PSObject.Properties[$mount] -and $baseline.HostConfig.Tmpfs.$mount -cne $options){throw 'PUBLISHER_TMPFS_CONFLICT'}
 $baseline.HostConfig.Tmpfs|Add-Member NoteProperty $mount $options -Force
 return $baseline
}
function Get-SupervisedDeploymentEnvironment($Before,[string]$Image) {
 $old=ConvertTo-PaperRuntimeEnvironment $Before.Config.Env
 if($old.MARKETBRAIN_EXECUTION_MODE -cne 'PAPER'){throw 'SUPERVISED_DEPLOY_PAPER_REQUIRED'}
 $result=@{}
 foreach($key in $old.Keys){if($key -clike 'MARKETBRAIN_*'){$result[$key]=$old[$key]}}
 foreach($pair in @(@('/run/secrets/paper-approval.key','MARKETBRAIN_PAPER_APPROVAL_KEY_HOST_FILE',$false),@('/marketbrain-review','MARKETBRAIN_REVIEW_HOST_DIRECTORY',$true))){
  $mount=@($Before.Mounts|Where-Object Destination -CEQ $pair[0])
  if($mount.Count -ne 1 -or $mount[0].Type -cne 'bind' -or $mount[0].RW -ne $pair[2]){throw 'SUPERVISED_DEPLOY_MOUNT_INVALID'}
  $result[$pair[1]]=ConvertTo-PaperHostMount $mount[0].Source
 }
 $result.MARKETBRAIN_PAPER_REVIEW_IMAGE=$Image
 $result.MARKETBRAIN_PAYTM_SUPERVISED_ENABLED='true'
 $result.MARKETBRAIN_PAYTM_AUTH_REHEARSAL_ENABLED='false'
 return $result
}
function Assert-SupervisedDeploymentEnvironment($Before,$Desired) {
 $old=ConvertTo-PaperRuntimeEnvironment $Before.Config.Env
 $expected=@{};foreach($key in $old.Keys){if($key -clike 'MARKETBRAIN_*'){$expected[$key]=$old[$key]}}
 $expected.MARKETBRAIN_PAYTM_SUPERVISED_ENABLED='true';$expected.MARKETBRAIN_PAYTM_AUTH_REHEARSAL_ENABLED='false'
 foreach($key in $expected.Keys){if(-not $Desired.ContainsKey($key) -or $Desired[$key] -cne $expected[$key]){throw 'SUPERVISED_DEPLOY_ENVIRONMENT_DRIFT'}}
 if(@($Desired.Keys|Where-Object {$_ -clike 'MARKETBRAIN_*'}).Count -ne $expected.Count){throw 'SUPERVISED_DEPLOY_ENVIRONMENT_DRIFT'}
}
function Assert-SupervisedComposePlan($Plan,$Before,[string]$Image) {
 $service=$Plan.services.'marketbrain-service'
 $desired=@{};foreach($p in $service.environment.PSObject.Properties){$desired[$p.Name]=[string]$p.Value}
 Assert-SupervisedDeploymentEnvironment $Before $desired
 if($Plan.name -cne $Before.Config.Labels.'com.docker.compose.project' -or $service.image -cne $Image){throw 'SUPERVISED_DEPLOY_IMAGE_OR_PROJECT'}
 $ports=@($service.ports)
 if($ports.Count -ne 1 -or $ports[0].host_ip -cne '127.0.0.1' -or [string]$ports[0].published -cne '8080' -or [string]$ports[0].target -cne '8080'){throw 'SUPERVISED_DEPLOY_PORT'}
 $mounts=@($service.volumes);$oldMounts=@($Before.Mounts|Where-Object Type -CEQ 'bind')
 if($mounts.Count -ne $oldMounts.Count){throw 'SUPERVISED_DEPLOY_MOUNT_DRIFT'}
 foreach($m in $mounts){
  $old=@($oldMounts|Where-Object Destination -CEQ $m.target)
  $readOnly=if($m.PSObject.Properties['read_only']){[bool]$m.read_only}else{$false}
  if($old.Count -ne 1 -or $m.type -cne 'bind' -or (ConvertTo-PaperHostMount $m.source) -cne (ConvertTo-PaperHostMount $old[0].Source) -or $readOnly -eq [bool]$old[0].RW){throw 'SUPERVISED_DEPLOY_MOUNT_DRIFT'}
 }
 $expectedTmpfs=@($Before.HostConfig.Tmpfs.PSObject.Properties|ForEach-Object {$_.Name+':'+$_.Value})
 if(($expectedTmpfs|Sort-Object|ConvertTo-Json -Compress) -cne (@($service.tmpfs|Where-Object {$_})|Sort-Object|ConvertTo-Json -Compress)){throw 'SUPERVISED_DEPLOY_TMPFS_DRIFT'}
}
function Set-SupervisedProcessEnvironment([hashtable]$Values,[hashtable]$Saved) {
 foreach($key in $Values.Keys){
  if(-not $Saved.ContainsKey($key)){$Saved[$key]=[Environment]::GetEnvironmentVariable($key,'Process')}
  [Environment]::SetEnvironmentVariable($key,[string]$Values[$key],'Process')
 }
}
function Restore-SupervisedProcessEnvironment([hashtable]$Saved) {
 foreach($key in $Saved.Keys){
  $value=if($null -eq $Saved[$key]){[NullString]::Value}else{$Saved[$key]}
  [Environment]::SetEnvironmentVariable($key,$value,'Process')
 }
}
