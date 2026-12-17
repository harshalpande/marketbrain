#requires -Version 7.5
param([string]$ResultPath,[ValidateSet('Observe')][string]$Mode)
$ErrorActionPreference='Stop'
$name='MarketBrain-Marketaux-Free-Coverage'
$t=Get-ScheduledTask -TaskName $name -TaskPath '\'
$i=Get-ScheduledTaskInfo -TaskName $name -TaskPath '\'
$exe=$t.Actions[0].Execute
$r=@{passed=$true;ordersEnabled=$false;state=[string]$t.State;enabled=$t.Settings.Enabled;last=$i.LastRunTime.ToString('o');next=$i.NextRunTime.ToString('o');code=$i.LastTaskResult;exePresent=(Test-Path -LiteralPath $exe -PathType Leaf);installedTriggers=$t.Triggers.Count}
[IO.File]::WriteAllText($ResultPath,($r|ConvertTo-Json))
