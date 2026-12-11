param([string]$ResultPath,[ValidateSet('FailureFixture')][string]$Mode)
$ErrorActionPreference='Stop'
$d=@(Get-Command docker.exe -CommandType Application)[0].Source
function Docker([string[]]$a){
 $out=& $d --host 'npipe:////./pipe/docker_engine' @a 2>$null
 if($LASTEXITCODE){throw ('FIXTURE_DOCKER_'+$a[0])}
 $out
}
$tag=[guid]::NewGuid().ToString('N');$schema="paper_verify_$tag";$network="mb-fixture-$tag"
$result=@{passed=$false;test='SINGLE_SHARE_PAPER_ROUND_TRIP';ordersEnabled=$false}
try{
 $app=@(Docker @('ps','-q','--filter','label=com.docker.compose.service=marketbrain-service'))
 if($app.Count -ne 1){throw 'APP_IDENTITY'}
 $image=Docker @('inspect','--format','{{.Image}}',$app[0])
 $postgres=Docker @('image','inspect','--format','{{.Id}}','postgres:18')
 if($postgres -cnotmatch '^sha256:[0-9a-f]{64}$' -or $image -cnotmatch '^sha256:[0-9a-f]{64}$'){throw 'IMAGE_IDENTITY'}
 $file=Join-Path $env:TEMP ('mb-one-share-'+$tag+'.jar')
[IO.File]::WriteAllBytes($file,[Convert]::FromBase64String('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'))
 $net=Docker @('network','create','--internal',$network)
 $db=Docker @('run','-d','--pull','never','--network',$network,'--network-alias','db','--memory','512m','--cpus','1','-e','POSTGRES_USER=paper_fixture','-e','POSTGRES_DB=paper_fixture','-e','POSTGRES_PASSWORD=isolated_fixture_only','-e','POSTGRES_INITDB_ARGS=--auth-host=scram-sha-256 --auth-local=trust',$postgres)
 if($db -cnotmatch '^[a-f0-9]{64}$'){throw 'DB_IDENTITY'}
 foreach($phase in 'prepare','recover'){
  if($phase -eq 'recover'){$null=Docker @('restart','--time','10',$db)}
  $ready=$false
  for($i=0;$i -lt 35;$i++){try{$null=Docker @('exec',$db,'pg_isready','-h','127.0.0.1','-U','paper_fixture','-d','paper_fixture');$ready=$true;break}catch{Start-Sleep -Seconds 1}}
  if(!$ready){throw 'DB_NOT_READY'}
  $raw=Docker @('run','--rm','--pull','never','--network',"container:$db",'--read-only','--tmpfs','/tmp:rw,size=32m','--mount',"type=bind,source=$file,target=/probe.jar,readonly",'--entrypoint','java',$image,'-Dloader.path=/probe.jar','-Dloader.main=in.marketbrain.paper.PaperSingleShareProbe','-cp','/app/app.jar','org.springframework.boot.loader.launch.PropertiesLauncher',"--$phase",$schema)
  $expected=if($phase -eq 'prepare'){'BUY_PERSISTED'}else{'RESTART_AND_SELL_RECONCILED'}
  if($raw -cnotcontains $expected){throw 'INVALID_RECEIPT'}
  $result[$phase]=$expected
 }
 $result.passed=$true
}catch{$result.failure=if($_.Exception.Message -cmatch '^[A-Za-z_]{1,64}$'){$_.Exception.Message}else{'FIXTURE_FAILED'}}
finally{
 if($file){[IO.File]::Delete($file)}
 try{if($db -cmatch '^[a-f0-9]{64}$'){$null=Docker @('rm','-f','-v',$db)};if($net -cmatch '^[a-f0-9]{64}$'){$null=Docker @('network','rm',$net)};$result.cleanupVerified=$true}catch{$result.passed=$false;$result.cleanupVerified=$false}
 $result|ConvertTo-Json -Depth 4|Set-Content -LiteralPath $ResultPath
}