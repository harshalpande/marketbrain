#Requires -Version 7.2
[CmdletBinding()]param([switch]$RankOnly,[switch]$TelegramPaperPilot)
$ErrorActionPreference='Stop'
$culture=[Globalization.CultureInfo]::InvariantCulture
$members=@((Invoke-RestMethod 'https://www.niftyindices.com/IndexConstituent/ind_nifty500list.csv' -TimeoutSec 20) | ConvertFrom-Csv)
$byListing=@{}
foreach($member in $members){
 $listing="$($member.Symbol.Trim())/$($member.Series.Trim())"
 $byListing.Add($listing,$member)
}
if($byListing.Count -ne 500 -or @($members.'ISIN Code'|Sort-Object -Unique).Count -ne 500){throw 'Incomplete Nifty 500 constituent list.'}
$today=[DatetimeOffset]::UtcNow.ToOffset([TimeSpan]::FromMinutes(330)).Date
for($offset=0;$offset -lt 8;$offset++){
 $date=$today.AddDays(-$offset)
 $url="https://archives.nseindia.com/products/content/sec_bhavdata_full_$($date.ToString('ddMMyyyy',$culture)).csv"
 try{$response=Invoke-WebRequest $url -TimeoutSec 20;break}
 catch{if([int]$_.Exception.Response.StatusCode -ne 404){throw}}
}
if(!$response){throw 'No recent NSE closing-price report found.'}
$seen=@{}
$eligible=foreach($row in ($response.Content|ConvertFrom-Csv)){
 $symbol=$row.SYMBOL.Trim();$series=$row.SERIES.Trim();$listing="$symbol/$series"
 if(!$byListing.ContainsKey($listing)){continue}
 $price=[decimal]::Parse($row.CLOSE_PRICE.Trim(),$culture)
 if($price -le 0 -or $row.DATE1.Trim() -ine $date.ToString('dd-MMM-yyyy',$culture)){throw 'Invalid price or session.'}
 $seen.Add($listing,$true)
 if($series -ceq 'EQ'){
  [pscustomobject]@{symbol=$symbol;isin=$byListing[$listing].'ISIN Code';close=$price}
 }
}
if($seen.Count -ne 500 -or !$eligible){throw 'Incomplete constituent price coverage.'}
$first=$eligible|Sort-Object close,symbol|Select-Object -First 1
Write-Host ("Matched 500/500 for {0:yyyy-MM-dd}. Lowest NSE EQ close: {1} ({2}), INR {3}." -f $date,$first.symbol,$first.isin,$first.close)
if(!$RankOnly){
 & "$PSScriptRoot/StartPaytmSupervisedLogin.ps1" -TelegramPaperPilot:$TelegramPaperPilot -UsePersistentGateway -TestQuotes -RequireFreshQuotes -BindReviewIdentity -QuoteSymbol $first.symbol -ExpectedPilotIsin $first.isin
}
