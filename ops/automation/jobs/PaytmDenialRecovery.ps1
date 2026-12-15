param([string]$ResultPath,[ValidateSet('Observe')][string]$Mode)
$ErrorActionPreference='Stop'
$f=Get-Item -LiteralPath 'C:\MarketBrainData\Review\paytm-scheduled-signing-20261215-124226-9f9bc9dd79b54e61aa044166f35b9f69.json'
$a=$f.CreationTimeUtc.AddSeconds(-5).ToString('o');$b=$f.LastWriteTimeUtc.AddSeconds(5).ToString('o')
$q="*[System[EventID=4625 and TimeCreated[@SystemTime>='$a' and @SystemTime<='$b']] and EventData[Data[@Name='TargetUserName']='marketbrain-gateway']]"
$r=@{test='SIGNING_LOGON_EVENT';passed=$true;ordersEnabled=$false;codes=@()}
try{
 $events=@(Get-WinEvent -LogName Security -FilterXPath $q -MaxEvents 8 -ErrorAction Stop)
 foreach($e in $events){
  foreach($d in ([xml]$e.ToXml()).Event.EventData.Data){if($d.Name -in 'Status','SubStatus' -and $d.InnerText -match '^0x[0-9a-f]{1,8}$'){$r.codes+=$d.InnerText}}
 }
 $r.state='CAPTURED'
}catch{$r.state=if($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*'){'NO_MATCH'}else{'UNAVAILABLE'}}
$r|ConvertTo-Json|Set-Content -LiteralPath $ResultPath