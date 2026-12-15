param([string]$ResultPath,[ValidateSet('Observe')][string]$Mode)
$ErrorActionPreference='Stop'
$r=@{test='POST_GATEWAY_TIMEOUT';ordersEnabled=$false;passed=$true}
$r.agent=[string](Get-Service 'ssh-agent').Status
foreach($name in 'status','startup-failure','blocked'){
 try{
  $f=Get-Item -LiteralPath ("C:\ProgramData\MarketBrainPaytmGateway\supervisor-work-v1\"+$name+'.json') -ErrorAction Stop
  $v=Get-Content -LiteralPath $f.FullName -Raw|ConvertFrom-Json
  $data=@{modified=$f.LastWriteTimeUtc.ToString('o')}
  foreach($key in 'failure','stage','phase'){if($v.$key -cmatch '^[A-Z_]{1,80}$'){$data[$key]=$v.$key}}
  $r[$name]=$data
 }catch{$r[$name]=$_.Exception.GetType().Name}
}
$r|ConvertTo-Json -Depth 4|Set-Content -LiteralPath $ResultPath