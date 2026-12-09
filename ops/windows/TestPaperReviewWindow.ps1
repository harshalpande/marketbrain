#Requires -Version 7.0
[CmdletBinding()]
param([string]$OutputDirectory='C:\MarketBrainData\Review',
      [string]$PostgreSqlBin='C:\Program Files\PostgreSQL\18\bin')
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'PaperWriterInstallation.ps1')
. (Join-Path $PSScriptRoot 'NumericalHistoryEvidence.ps1')
$run=[guid]::NewGuid().ToString('N')
$file=Join-Path $OutputDirectory ('paper-publisher-window-{0}-{1}.json' -f (Get-Date -Format yyyyMMdd-HHmmss),$run.Substring(0,12))
$report=[ordered]@{version='PAPER_REVIEW_WINDOW_V1';runId=$run;status='RUNNING';failure=$null;stage='PREPARE';catalog=@{rollbackVerified=$false;disabledStateVerified=$false};steps=@();manifest=@{};actionExecutionEnabled=$false}
$timer=[Diagnostics.Stopwatch]::StartNew()
$secret=$null
function ReportProgress($percent,$message){
    $report.elapsedSeconds=$timer.Elapsed.TotalSeconds
    Save-NumericalHistoryReport $report $file -Compact
    Write-Progress -Activity 'Paper review database rehearsal' -PercentComplete $percent -Status $message
    Write-Host "[$percent%] $message"
}
function Invoke-WindowCheck($sql,$expected){
    $p=Invoke-PaperInstallerPsql $exe marketbrain 5432 $admin ([Net.NetworkCredential]::new('',$secret).Password) $sql
    $step=@{stage=$report.stage;exitCode=$p.exitCode;timedOut=$p.timedOut}
    if($p.sqlStates.Count -gt 0){$step.sqlState=$p.sqlStates[0]}
    $report.steps+=$step
    if($p.exitCode -ne 0 -or $p.timedOut -or $p.stdout.Trim() -cne $expected){
        foreach($tag in @('Target drift','Concurrent credential operation','Credential baseline drift','Joint window mismatch')){
            if($tag -cin $p.assertionFailures){$report.failureCode=$tag.Replace(' ','_').ToUpperInvariant();break}
        }
        throw 'WINDOW_CHECK_FAILED'
    }
}
$guard=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'PaperReviewWindowGuard.sql'))
$exercise=@'
DO $exercise$
DECLARE deadline timestamptz := clock_timestamp()+interval '5 minutes';
BEGIN
 EXECUTE format('ALTER ROLE "marketbrain-paper-publisher" LOGIN VALID UNTIL %L',deadline);
 EXECUTE format('ALTER ROLE marketbrain_paper_review_writer LOGIN VALID UNTIL %L',deadline);
 IF (SELECT count(*) FROM pg_authid WHERE rolname IN ('marketbrain-paper-publisher','marketbrain_paper_review_writer')
 AND rolcanlogin AND rolvaliduntil=deadline)<>2 THEN RAISE EXCEPTION 'Joint window mismatch'; END IF;
END $exercise$;
ROLLBACK;
SELECT 'WINDOW_ROLLED_BACK';
'@
try{
    ReportProgress 10 'Checking the local PostgreSQL client.'
    $exe=(Get-Item -LiteralPath (Join-Path $PostgreSqlBin 'psql.exe')).FullName
    $admin=Read-Host 'Local PostgreSQL administrator username'
    if($admin -cnotmatch '^[a-zA-Z_][a-zA-Z0-9_]{0,62}$'){throw 'WINDOW_ADMIN_REQUIRED'}
    $secret=Read-Host 'Local PostgreSQL administrator password' -AsSecureString
    $report.stage='REHEARSE'
    ReportProgress 35 'Rehearsing the two five-minute role expirations in one transaction and rolling it back.'
    Invoke-WindowCheck ($guard+"`n"+$exercise) 'WINDOW_ROLLED_BACK'
    $report.catalog.rollbackVerified=$true
    $report.stage='READBACK'
    ReportProgress 80 'Checking both disabled roles from a fresh database connection.'
    Invoke-WindowCheck ($guard+"`nROLLBACK;`nSELECT 'BOTH_DISABLED';") 'BOTH_DISABLED'
    $report.catalog.disabledStateVerified=$true
    $report.status='JOINT_WINDOW_ROLLBACK_VERIFIED'
}catch{
    $report.status='REVIEW_REQUIRED'
    $report.failure='WINDOW_CHECK_FAILED'
    if(!$report.Contains('failureCode')){$report.failureCode=$report.stage}
}finally{
    if($secret){$secret.Dispose()}
    ReportProgress 100 $report.status
    Write-Progress -Activity 'Paper review database rehearsal' -Completed
    Write-Host "Report: $file"
}
if($report.failure){throw "Paper review window stopped at $($report.stage). See $file"}
