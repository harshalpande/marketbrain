# Generated files only. Exercise the operator entry point without a database or secrets.
$ErrorActionPreference='Stop'
foreach($f in 'NumericalHistoryEvidence','PaperWriterCustody','PaperWriterRestriction','PaperWriterHbaStage'){. (Join-Path $PSScriptRoot "$f.ps1")}
function Read-Host {param($Prompt,[switch]$AsSecureString);if($AsSecureString){return ConvertTo-SecureString 'fixture' -AsPlainText -Force};return 'fixture'}
function Invoke-PaperInstallerPsql {
    $hash=Get-PaperRestrictionHash (Read-PaperHbaBytes $targetFile)
    $rules=if($hash -ceq $candidateHash){4}else{0}
    $v=@{target=$targetFile;cluster='7679149914381758260';oid=16389;hash=$hash;valid=$true;roles=$true;publisherRules=$rules;firstFour=$rules}
    if($scenario -eq 'rollback' -and $rules){$v.valid=$false}
    return @{exitCode=0;timedOut=$false;stdout=($v|ConvertTo-Json)}
}
$root=Join-Path ([IO.Path]::GetTempPath()) ('mb-publisher-access-test-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$targetFile=Join-Path $root 'pg_hba.conf'
$bytes=[Text.Encoding]::UTF8.GetBytes("# fixture`r`nhost all all 127.0.0.1/32 scram-sha-256`r`n")
[IO.File]::WriteAllBytes($targetFile,$bytes)
$originalHash=Get-PaperRestrictionHash $bytes
$candidateHash=Get-PaperRestrictionHash (New-PaperHbaBackupCandidate $bytes $originalHash publisher)
$source=Get-Content (Join-Path $PSScriptRoot 'SetPaperPublisherAccess.ps1') -Raw
$source=$source -replace '(?m)^#Requires[^\r\n]*','' -replace '(?m)^foreach\(\$f in [^\r\n]*',''
$source=$source.Replace('C:\MarketBrainData\Secrets\PaperPublisherHba',(Join-Path $root 'backups'))
foreach($scenario in 'apply','already','drift','rollback'){
    $out=Join-Path $root $scenario;[void][IO.Directory]::CreateDirectory($out)
    $file=Join-Path $out 'paper-publisher-credential-20261128-003753-43fad658d983.json'
    @{catalog=@{originalHash=$originalHash;candidateHash=$candidateHash}}|ConvertTo-Json|Set-Content $file
    $launcher=[scriptblock]::Create($source.Replace('2D43F5EFCE68835264510F0D0606F3044966F908D00B408F9CC5F148BD35663B',(Get-FileHash $file).Hash))
    if($scenario -eq 'drift'){[IO.File]::WriteAllText($targetFile,'# changed')}
    if($scenario -eq 'rollback'){[IO.File]::WriteAllBytes($targetFile,$bytes)}
    $failed=$false;try{& $launcher -OutputDirectory $out}catch{$failed=$true}
    $r=Get-Content (Get-ChildItem $out -Filter 'paper-publisher-access-*').FullName -Raw|ConvertFrom-Json
    if($failed -ne ($scenario -in 'drift','rollback')){throw "Unexpected result: $scenario $($r.failureCode)"}
    if(!$failed -and $r.status -cne 'PUBLISHER_RULES_VERIFIED_LOGIN_DISABLED'){throw 'Expected verified readback'}
    if($scenario -eq 'rollback' -and ((Get-FileHash $targetFile).Hash -cne $originalHash -or !$r.rollbackFileVerified)){throw 'Rollback failed'}
    if($scenario -eq 'drift' -and [IO.File]::ReadAllText($targetFile) -cne '# changed'){throw 'External edit lost'}
}
Write-Host 'PASS: apply, already installed, drift rejection and rollback with generated files.'
