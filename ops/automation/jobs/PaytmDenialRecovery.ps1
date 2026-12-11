param([string]$ResultPath,[ValidateSet('FailureFixture')][string]$Mode)
$ErrorActionPreference='Stop'
$d=@(Get-Command docker.exe -CommandType Application)[0].Source
function Docker([string[]]$a){
 $out=& $d --host 'npipe:////./pipe/docker_engine' @a 2>$null
 if($LASTEXITCODE){throw ('FIXTURE_DOCKER_'+$a[0])}
 $out
}
$tag=[guid]::NewGuid().ToString('N');$schema="paper_verify_$tag";$network="mb-fixture-$tag"
$result=@{passed=$false;test='ISOLATED_PAPER_CALLBACKS';ordersEnabled=$false}
try{
 $app=@(Docker @('ps','-q','--filter','label=com.docker.compose.service=marketbrain-service'))
 if($app.Count -ne 1){throw 'APP_IDENTITY'}
 $image=Docker @('inspect','--format','{{.Image}}',$app[0])
 $postgres=Docker @('image','inspect','--format','{{.Id}}','postgres:18')
 if($postgres -cnotmatch '^sha256:[0-9a-f]{64}$' -or $image -cnotmatch '^sha256:[0-9a-f]{64}$'){throw 'IMAGE_IDENTITY'}
 $net=Docker @('network','create','--internal',$network)
 $db=Docker @('run','-d','--pull','never','--network',$network,'--network-alias','db','--memory','512m','--cpus','1','-e','POSTGRES_USER=paper_fixture','-e','POSTGRES_DB=paper_fixture','-e','POSTGRES_PASSWORD=isolated_fixture_only','-e','POSTGRES_INITDB_ARGS=--auth-host=scram-sha-256 --auth-local=trust',$postgres)
 if($db -cnotmatch '^[a-f0-9]{64}$'){throw 'DB_IDENTITY'}
 foreach($phase in 'prepare','recover'){
  if($phase -eq 'recover'){$null=Docker @('restart','--time','10',$db)}
  $ready=$false
  for($i=0;$i -lt 35;$i++){try{$null=Docker @('exec',$db,'pg_isready','-h','127.0.0.1','-U','paper_fixture','-d','paper_fixture');$ready=$true;break}catch{Start-Sleep -Seconds 1}}
  if(!$ready){throw 'DB_NOT_READY'}
  $raw=Docker @('run','--rm','--pull','never','--network',"container:$db",'--read-only','--tmpfs','/tmp:rw,size=32m','--entrypoint','java',$image,'-Dloader.main=in.marketbrain.paper.PaperTelegramVerification','-cp','/app/app.jar','org.springframework.boot.loader.launch.PropertiesLauncher',"--$phase",$schema)
  $r=$raw|ConvertFrom-Json
  if($r.status -cne 'ISOLATED_TELEGRAM_REVIEW_PASSED' -or $r.failedCount -ne 0 -or $r.actionExecutionEnabled -ne $false -or $r.applicationDatabaseAccessed -ne $false -or $r.orderCount -ne 0 -or $r.fillCount -ne 0 -or $r.reservedCashPaise -ne 0){throw 'ISOLATED_CALLBACK_CHECK_FAILED'}
  $result[$phase]=@($r.checks.name)
 }
 $result.passed=$true
}catch{$result.failure=if($_.Exception.Message -cmatch '^[A-Za-z_]{1,64}$'){$_.Exception.Message}else{'FIXTURE_FAILED'}}
finally{
 try{if($db -cmatch '^[a-f0-9]{64}$'){$null=Docker @('rm','-f','-v',$db)};if($net -cmatch '^[a-f0-9]{64}$'){$null=Docker @('network','rm',$net)};$result.cleanupVerified=$true}catch{$result.passed=$false;$result.cleanupVerified=$false}
 $result|ConvertTo-Json -Depth 4|Set-Content -LiteralPath $ResultPath
}