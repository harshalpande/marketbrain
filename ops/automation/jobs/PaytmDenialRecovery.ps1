param([string]$ResultPath,[ValidateSet('Observe')][string]$Mode)
$ErrorActionPreference='Stop'
$rows=foreach($file in (Get-ChildItem 'C:\MarketBrainData\Review\paytm-supervised-login-*.json' -File|Sort-Object LastWriteTimeUtc -Descending|Select-Object -First 8)){
 if($file.Length -gt 16384 -or $file.Attributes -band [IO.FileAttributes]::ReparsePoint){continue}
 $v=Get-Content -LiteralPath $file.FullName -Raw|ConvertFrom-Json
 if($v.runId -cnotmatch '^[a-f0-9]{32}$' -or $v.ordersEnabled -ne $false){continue}
 [pscustomobject]@{run=$v.runId;time=$file.LastWriteTimeUtc.ToString('o');failure=if($v.failure -cmatch '^[A-Z0-9_]{1,100}$'){$v.failure};trace=@($v.gatewayTrace|Where-Object {$_ -cmatch '^\d_\d{1,4}_[A-Z0-9_]{1,125}$'}|Select-Object -Last 6)}
}
@{test='SUPERVISED_RECENT_FAILURES';passed=$true;rows=@($rows);ordersEnabled=$false}|ConvertTo-Json -Depth 5|Set-Content -LiteralPath $ResultPath