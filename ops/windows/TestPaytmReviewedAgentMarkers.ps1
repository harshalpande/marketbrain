#Requires -Version 7.2
$ErrorActionPreference='Stop'
foreach($file in 'PaytmGatewayAccount','PaytmSupervisorHost','PaytmSupervisedGatewayStartup'){. "$PSScriptRoot/$file.ps1"}
$instance='c04ec8b977c04dcbbfc83ac53395db02'
foreach($scenario in 'recover','resume','newer','held','repeatTimeout'){
 $instance=if($scenario -eq 'repeatTimeout'){'c664f1f438da44d9b1162e369a3bef3b'}else{'c04ec8b977c04dcbbfc83ac53395db02'}
 $work=New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N')))
 $held=$null
 try{
  $state=@{instanceId=$instance;failure='HOST_AGENT_UNAVAILABLE';installationId='ea8b91471cf048aa97a0f6b939b355c7';ordersEnabled=$false;phase='BLOCKED';agentProbe=@{operation='LIST_IDENTITIES';classification='TIMEOUT';elapsedMilliseconds=12581}}
  if($scenario -eq 'repeatTimeout'){$state.agentProbe.elapsedMilliseconds=16043}
  $json=$state|ConvertTo-Json
  foreach($name in 'status','startup-failure','blocked'){[IO.File]::WriteAllText((Join-Path $work "$name.json"),$json)}
  $lock=Join-Path $work 'instance.lock'
  [IO.File]::WriteAllText($lock,'')
  $startup=Join-Path $work 'startup-failure.json'
  $archive=Join-Path $work "startup-failure.$instance.archived.json"
  if($scenario -eq 'resume'){[IO.File]::Move($startup,$archive)}
  if($scenario -eq 'newer'){[IO.File]::WriteAllText((Join-Path $work 'blocked.json'),$json.Replace($instance,'b'*32))}
  if($scenario -eq 'held'){$held=[IO.File]::Open($lock,'Open','ReadWrite','None')}
  $failed=$false
  try{Move-SupervisedReviewedAgentMarkers $work.FullName}catch{$failed=$true}
  if($failed -ne ($scenario -in 'newer','held')){throw "Unexpected result for $scenario"}
  if($failed){
   if(![IO.File]::Exists($startup) -or [IO.File]::Exists($archive)){throw 'Changed incident was moved'}
  }else{
   foreach($name in 'blocked','startup-failure'){
    if([IO.File]::Exists((Join-Path $work "$name.json")) -or [IO.File]::ReadAllText((Join-Path $work "$name.$instance.archived.json")) -cne $json){throw 'Archive mismatch'}
   }
  }
  if([IO.File]::ReadAllText((Join-Path $work 'status.json')) -cne $json){throw 'Status baseline changed'}
 }finally{
  if($held){$held.Dispose()}
  foreach($name in 'status.json','instance.lock','blocked.json','startup-failure.json',"startup-failure.$instance.archived.json","blocked.$instance.archived.json"){[IO.File]::Delete((Join-Path $work $name))}
  [IO.Directory]::Delete($work.FullName)
 }
}
Write-Host 'PASS: exact incident archive, interrupted recovery, newer failure and active lease.'
