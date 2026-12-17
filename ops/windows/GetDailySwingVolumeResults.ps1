#Requires -Version 7.5
[CmdletBinding()]
param([string]$Directory='C:\MarketBrainData\Review\daily-swing-shadow')
$ErrorActionPreference='Stop'
$groups=[ordered]@{}
foreach($name in 'ABOVE_AVERAGE','AT_OR_BELOW_AVERAGE','UNKNOWN'){
    $groups[$name]=@{Candidates=0;Closed=0;Wins=0;TargetExits=0;SumPct=[decimal]0;WorstPct=$null}
}
function Get-VolumeGroup($signal){
    if($null -eq $signal){return 'UNKNOWN'}
    if(!$groups.Contains($signal.group)){throw 'Unrecognised volume group'}
    return $signal.group
}
$files=@(Get-ChildItem -LiteralPath $Directory -File -Filter '*.json' |
    Where-Object Name -Match '^\d{4}-\d{2}-\d{2}\.json$' | Sort-Object Name)
foreach($file in $files){
    $report=Get-Content -Raw -LiteralPath $file.FullName | ConvertFrom-Json -AsHashtable
    if($report.version -cne 'DAILY_SMA20_SHADOW_V1' -or $report.ordersEnabled -ne $false -or $report.day -ne $file.BaseName){
        throw "Unexpected daily swing report: $($file.Name)"
    }
    foreach($item in $report.items.Values){
        if($item.assessment.decision -ceq 'BUY'){
            $groups[(Get-VolumeGroup $item.buySignal)].Candidates++
        }
        if($item.assessment.openingEvent -cne 'PAPER_SELL'){continue}
        if($null -eq $item.assessment.realisedPct){throw "Missing realised return: $($file.Name)"}
        $group=$groups[(Get-VolumeGroup $item.closedTrade.entrySignal)]
        $pct=[decimal]$item.assessment.realisedPct
        $group.Closed++
        $group.SumPct+=$pct
        if($pct -gt 0){$group.Wins++}
        if($item.closedTrade.exitReason -ceq 'NET_TARGET'){$group.TargetExits++}
        if($null -eq $group.WorstPct -or $pct -lt $group.WorstPct){$group.WorstPct=$pct}
    }
}
foreach($name in $groups.Keys){
    $g=$groups[$name]
    [pscustomobject]@{Group=$name;Reports=$files.Count;BuyCandidates=$g.Candidates;ClosedTrades=$g.Closed
        WinRatePct=if($g.Closed){[Math]::Round(100*$g.Wins/$g.Closed,2)}
        MeanNetReturnPct=if($g.Closed){[Math]::Round($g.SumPct/$g.Closed,3)}
        WorstNetReturnPct=$g.WorstPct;ConfirmedTargetExits=$g.TargetExits}
}
