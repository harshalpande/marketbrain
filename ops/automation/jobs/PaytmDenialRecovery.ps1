#requires -Version 7.5
param([string]$ResultPath,[ValidateSet('Observe')][string]$Mode)
$ErrorActionPreference='Stop'
$r=@{passed=$false;ordersEnabled=$false;reports=@()}
try {
 foreach($pattern in 'daily-chunks-*.json','daily-500-coverage-*.json','paytm-supervised-deployment-*.json'){
  $file=Get-ChildItem 'C:\MarketBrainData\Review' -Filter $pattern -File|Sort-Object LastWriteTimeUtc -Descending|Select-Object -First 1
  if($file -and $file.Length -lt 262144){
   $j=Get-Content -LiteralPath $file.FullName -Raw|ConvertFrom-Json
   $r.reports+=@{file=$file.Name;written=$file.LastWriteTimeUtc;data=($j|Select-Object tradingDate,run,passed,stage,status,plan,bosch,result,failure)}
  }
 }
 try {$r.backend=(Invoke-RestMethod 'http://127.0.0.1:8080/actuator/health' -NoProxy -TimeoutSec 6).status}catch{$r.backend='UNAVAILABLE'}
 try {$r.ui=(Invoke-WebRequest 'http://127.0.0.1:8081/' -NoProxy -TimeoutSec 6).StatusCode}catch{$r.ui='UNAVAILABLE'}
 $r.passed=$r.reports.Count -gt 0
} finally {[IO.File]::WriteAllText($ResultPath,($r|ConvertTo-Json -Depth 9))}
if(!$r.passed){exit 1}
