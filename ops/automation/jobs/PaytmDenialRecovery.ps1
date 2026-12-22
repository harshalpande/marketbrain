#requires -Version 7.5
param([string]$ResultPath,[ValidateSet('Observe')][string]$Mode)
$ErrorActionPreference='Stop'
$data=@{passed=$true;ordersEnabled=$false;reports=@()}
foreach($filter in 'daily-500-coverage-*.json','paytm-supervised-deployment-*.json'){
 $files=@(Get-ChildItem -LiteralPath 'C:\MarketBrainData\Review' -Filter $filter -File | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 2)
 foreach($file in $files){
  if($file.Length -gt 131072){continue}
  $j=Get-Content -LiteralPath $file.FullName -Raw|ConvertFrom-Json
  $data.reports+=@{file=$file.Name;written=$file.LastWriteTimeUtc.ToString('o');status=$j.status;stage=$j.stage;failure=([string]$j.failure).Substring(0,[math]::Min(600,([string]$j.failure).Length));line=$j.failureLine;plan=$j.plan;counts=$j.result;jsw=$j.jswDulux;attempted=$j.deploymentAttempted;lastCommand=@($j.commands|Select-Object -Last 1)}
 }
}
[IO.File]::WriteAllText($ResultPath,($data|ConvertTo-Json -Depth 7))
