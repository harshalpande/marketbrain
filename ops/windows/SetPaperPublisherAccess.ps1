#Requires -Version 7.0
[CmdletBinding()]
param([string]$OutputDirectory='C:\MarketBrainData\Review',[string]$PostgreSqlBin='C:\Program Files\PostgreSQL\18\bin')
$ErrorActionPreference='Stop'
foreach($f in 'NumericalHistoryEvidence','PaperWriterCustody','PaperWriterRestriction','PaperWriterHbaStage','PaperWriterInstallation'){. (Join-Path $PSScriptRoot "$f.ps1")}
$id=[guid]::NewGuid().ToString('N')
$timer=[Diagnostics.Stopwatch]::StartNew()
$out=Assert-PaperCustodyPath $OutputDirectory
$reportFile=Join-Path $out ('paper-publisher-access-{0}-{1}.json' -f (Get-Date -Format yyyyMMdd-HHmmss),$id.Substring(0,12))
$secure=$null
$r=[ordered]@{recoveryStatus=$null;version='PAPER_PUBLISHER_ACCESS_V1';runId=$id;status='RUNNING';failure=$null;failureCode=$null;actionExecutionEnabled=$false;catalog=@{}}
function ProgressAt($percent,$message){
    $r.elapsedSeconds=$timer.Elapsed.TotalSeconds
    Save-NumericalHistoryReport $r $reportFile -Compact
    Write-Progress -Activity 'Publisher access rules' -PercentComplete $percent -Status $message
    Write-Host "[$percent%] $message"
}
function Observe {
    $sql=@"
BEGIN READ ONLY;
SET LOCAL search_path=pg_catalog;
SELECT json_build_object('target',current_setting('hba_file'),'cluster',(SELECT system_identifier::text FROM pg_control_system()),
'oid',(SELECT oid::int FROM pg_database WHERE datname=current_database()),
'hash',upper(encode(sha256(pg_read_binary_file(current_setting('hba_file'),0,1048577)),'hex')),
'roles',(SELECT count(*)=2 AND bool_and(NOT rolcanlogin) FROM pg_roles WHERE rolname IN ('marketbrain-paper-publisher','marketbrain-paper-publisher-helper')),
'valid',NOT EXISTS(SELECT FROM pg_hba_file_rules WHERE error IS NOT NULL),
'publisherRules',(SELECT count(*) FROM pg_hba_file_rules WHERE 'marketbrain-paper-publisher'=ANY(user_name)),
'firstFour',(SELECT count(*) FROM (SELECT user_name FROM pg_hba_file_rules ORDER BY rule_number LIMIT 4) x WHERE user_name=ARRAY['marketbrain-paper-publisher']));
ROLLBACK;
"@
    $p=Invoke-PaperInstallerPsql $psql marketbrain 5432 $admin ([Net.NetworkCredential]::new('',$secure).Password) $sql
    if($p.exitCode -ne 0 -or $p.timedOut){throw 'ACCESS_CATALOG_READ_FAILED'}
    $v=$p.stdout.Trim()|ConvertFrom-Json
    if($v.cluster -cne '7679149914381758260' -or $v.oid -ne 16389 -or $v.valid -ne $true -or $v.roles -ne $true){throw 'ACCESS_TARGET_DRIFT'}
    return $v
}
try {
    ProgressAt 0 'Checking the accepted plan and current database configuration.'
    $file=Join-Path $out 'paper-publisher-credential-20261128-003753-43fad658d983.json'
    if((Get-FileHash -LiteralPath $file).Hash -cne '2D43F5EFCE68835264510F0D0606F3044966F908D00B408F9CC5F148BD35663B'){throw 'ACCESS_PLAN_CHANGED'}
    $plan=(Get-Content -LiteralPath $file -Raw|ConvertFrom-Json).catalog
    $psql=Join-Path $PostgreSqlBin 'psql.exe'
    $admin=Read-Host 'PostgreSQL administrator username'
    $secure=Read-Host 'PostgreSQL administrator password' -AsSecureString
    $current=Observe
    if($current.hash -ceq $plan.candidateHash -and $current.firstFour -eq 4 -and $current.publisherRules -eq 4){
        $r.status='PUBLISHER_RULES_VERIFIED_LOGIN_DISABLED'
    }else{
        if($current.hash -cne $plan.originalHash -or $current.publisherRules -ne 0){throw 'ACCESS_SOURCE_DRIFT'}
        $target=Assert-PaperCustodyPath ($current.target.Replace('/','\'))
        $original=Read-PaperHbaBytes $target
        $candidate=New-PaperHbaBackupCandidate $original $plan.originalHash 'publisher'
        if((Get-PaperRestrictionHash $candidate) -cne $plan.candidateHash){throw 'ACCESS_CANDIDATE_DRIFT'}
        ProgressAt 40 'Saving a private recovery copy and checking the file permissions.'
        $aclHash=Get-PaperRestrictionHash ([Text.Encoding]::UTF8.GetBytes((Get-PaperHbaSddl $target)))
        $spec=@{kind='publisher';originalHash=$plan.originalHash;candidateHash=$plan.candidateHash;candidateBytes=$candidate.Length;aclFingerprint=$aclHash}
        $backup=New-PaperHbaBackup $target $spec 'C:\MarketBrainData\Secrets\PaperPublisherHba' $id
        ProgressAt 65 'Applying the accepted rules and verifying them with a new database connection.'
        Invoke-PaperHbaTransaction $backup {
            $post=Observe
            if($post.hash -cne $plan.candidateHash -or $post.firstFour -ne 4 -or $post.publisherRules -ne 4){throw 'ACCESS_READBACK_FAILED'}
        } $r
        $r.status='PUBLISHER_RULES_VERIFIED_LOGIN_DISABLED'
    }
    $r.catalog=@{candidateHash=$plan.candidateHash;disabledStateVerified=$true;loginEnabled=$false}
}catch{
    $r.status='STOPPED_REVIEW_REQUIRED'
    $r.failure='Review the saved report before retrying.'
    $r.failureCode=if($_.Exception.Message -cmatch '^[A-Z_]{4,80}$'){$_.Exception.Message}else{'ACCESS_STAGE_FAILED'}
    if($r.recoveryStatus){$r.catalog=@{status=$r.recoveryStatus}}
}finally{
    if($secure){$secure.Dispose()}
    ProgressAt 100 $r.status
    Write-Progress -Activity 'Publisher access rules' -Completed
    Write-Host "Automatic collection report: $reportFile"
}
if($r.failure){throw $r.failureCode}
