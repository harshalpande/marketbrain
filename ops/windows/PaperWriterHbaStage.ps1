# Guarded file operations. Callers supply fresh server/route checks; no database writes here.
function Set-PaperHbaAclObject([string]$Path,$Acl,[switch]$Directory) {
    # Use SID-based .NET APIs, not Set-Acl's account-name resolution on domain-joined hosts.
    $null=Assert-PaperCustodyPath $Path
    if(([Management.Automation.PSTypeName]'System.IO.FileSystemAclExtensions').Type){
        if($Directory){[IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]::new($Path),$Acl)}
        else{[IO.FileSystemAclExtensions]::SetAccessControl([IO.FileInfo]::new($Path),$Acl)}
    }elseif($Directory){[IO.Directory]::SetAccessControl($Path,$Acl)}else{[IO.File]::SetAccessControl($Path,$Acl)}
}
function Protect-PaperHbaBackupAcl([string]$Path,[switch]$Directory) {
    $acl=if($Directory){[Security.AccessControl.DirectorySecurity]::new()}else{[Security.AccessControl.FileSecurity]::new()}
    $acl.SetAccessRuleProtection($true,$false)
    $inherit=if($Directory){[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'}else{[Security.AccessControl.InheritanceFlags]::None}
    foreach($sid in @([Security.Principal.WindowsIdentity]::GetCurrent().User.Value,'S-1-5-18')){
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),'FullControl',$inherit,'None','Allow'))
    }
    Set-PaperHbaAclObject $Path $acl -Directory:$Directory
    Assert-PaperPrivateAcl $Path
}
function Read-PaperHbaAcceptedPlan([string]$Path) {
    $full=Assert-PaperCustodyPath $Path
    if((Get-Item -LiteralPath $full).Length -gt 2MB){throw 'HBA_STAGE_EVIDENCE_SIZE'}
    $bytes=[IO.File]::ReadAllBytes($full)
    if((Get-PaperRestrictionHash $bytes) -cne 'C5D159FB8703627F2560BD139EF9AD00278197C52D4021B326C2C78C44B1FD64'){throw 'HBA_STAGE_EVIDENCE_HASH_MISMATCH'}
    $v=[Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF)|ConvertFrom-Json
    if($v.status -cne 'HBA_PLAN_CAPTURED_APPLY_BLOCKED' -or $v.failureCode -or -not $v.cleanupComplete){throw 'HBA_STAGE_PLAN_INCOMPLETE'}
    Assert-PaperHbaMetadata $v.metadata
    Assert-PaperHbaRoute $v.route $v.metadata $v.runId
    return $v
}
function Get-PaperHbaSddl([string]$Path) {
    $null=Assert-PaperCustodyPath $Path
    return (Get-Acl -LiteralPath $Path).GetSecurityDescriptorSddlForm([Security.AccessControl.AccessControlSections]'Owner,Group,Access')
}
function Read-PaperHbaBytes([string]$Path) {
    $null=Assert-PaperCustodyPath $Path
    $stream=[IO.File]::Open($Path,'Open','Read','Read')
    try {
        if($stream.Length -lt 1 -or $stream.Length -gt 1MB){throw 'HBA_STAGE_FILE_SIZE'}
        $bytes=New-Object byte[] ([int]$stream.Length);$offset=0
        while($offset -lt $bytes.Length){$n=$stream.Read($bytes,$offset,$bytes.Length-$offset);if($n -eq 0){throw 'HBA_STAGE_TRUNCATED_FILE'};$offset+=$n}
        return ,$bytes
    }finally{$stream.Dispose()}
}
function Write-PaperHbaNewFile([string]$Path,[byte[]]$Bytes) {
    $null=Assert-PaperCustodyPath $Path
    $stream=[IO.File]::Open($Path,'CreateNew','Write','None')
    try {$stream.Write($Bytes,0,$Bytes.Length);$stream.Flush($true)}finally{$stream.Dispose()}
    Protect-PaperHbaBackupAcl $Path
}
function Test-PaperHbaAutoInheritedOnly([string]$ExpectedSddl,[string]$ActualSddl) {
    # Permit only the resource-manager-owned 0x400 descriptor bit, not ACE inheritance flags.
    # No sorting, SID translation, rights merging, protection changes or textual stripping.
    $expected=[Security.AccessControl.RawSecurityDescriptor]::new($ExpectedSddl)
    $actual=[Security.AccessControl.RawSecurityDescriptor]::new($ActualSddl)
    $bit=[int][Security.AccessControl.ControlFlags]::DiscretionaryAclAutoInherited
    if(([int]$expected.ControlFlags -bxor [int]$actual.ControlFlags) -ne $bit){return $false}
    $expected.SetFlags([Security.AccessControl.ControlFlags]([int]$expected.ControlFlags -band (-bnot $bit)))
    $actual.SetFlags([Security.AccessControl.ControlFlags]([int]$actual.ControlFlags -band (-bnot $bit)))
    $left=New-Object byte[] $expected.BinaryLength;$right=New-Object byte[] $actual.BinaryLength
    $expected.GetBinaryForm($left,0);$actual.GetBinaryForm($right,0)
    return [Convert]::ToBase64String($left) -ceq [Convert]::ToBase64String($right)
}
function Assert-PaperHbaFileState([string]$Path,[string]$Hash,[string]$Sddl,[string]$Phase='FILE_STATE',[switch]$AllowAutoInheritedMetadata,[System.Collections.IList]$AclObservations=$null) {
    $actualHash=Get-PaperRestrictionHash (Read-PaperHbaBytes $Path)
    $actualSddl=Get-PaperHbaSddl $Path
    $ownedPhases=@('PREPARED_TEMPORARY_FILE','AFTER_REPLACEMENT','POST_VALIDATION','RECOVERY_CANDIDATE','RECOVERY_BEFORE_REPLACEMENT','RECOVERY_ORIGINAL')
    if($actualHash -ceq $Hash -and $actualSddl -cne $Sddl -and $AllowAutoInheritedMetadata -and $Phase -cin $ownedPhases -and (Test-PaperHbaAutoInheritedOnly $Sddl $actualSddl)){
        if($null -ne $AclObservations){[void]$AclObservations.Add([ordered]@{phase=$Phase;difference='DACL_AUTO_INHERITED_METADATA_ONLY';allOtherDescriptorBytesMatch=$true;contentMatches=$true})}
        return
    }
    if($actualHash -cne $Hash -or $actualSddl -cne $Sddl){
        # Fingerprints and component equality only: never emit private HBA bytes or raw SIDs.
        $expected=[Security.AccessControl.RawSecurityDescriptor]::new($Sddl)
        $actual=[Security.AccessControl.RawSecurityDescriptor]::new($actualSddl)
        $detail=[ordered]@{phase=$Phase;contentMatches=($actualHash -ceq $Hash);sddlMatches=($actualSddl -ceq $Sddl);ownerMatches=($expected.Owner.Value -ceq $actual.Owner.Value);groupMatches=($expected.Group.Value -ceq $actual.Group.Value);daclMatches=($expected.GetSddlForm('Access') -ceq $actual.GetSddlForm('Access'));expectedAclHash=(Get-PaperRestrictionHash ([Text.Encoding]::UTF8.GetBytes($Sddl)));actualAclHash=(Get-PaperRestrictionHash ([Text.Encoding]::UTF8.GetBytes($actualSddl)))}
        $detail.expectedControlFlags=$expected.ControlFlags.ToString();$detail.actualControlFlags=$actual.ControlFlags.ToString()
        $detail.expectedAceCount=if($null -eq $expected.DiscretionaryAcl){-1}else{$expected.DiscretionaryAcl.Count}
        $detail.actualAceCount=if($null -eq $actual.DiscretionaryAcl){-1}else{$actual.DiscretionaryAcl.Count}
        $detail.callers=@(Get-PSCallStack|Select-Object -First 6 FunctionName,ScriptLineNumber)
        $stateError=[InvalidOperationException]::new('HBA_STAGE_FILE_OR_ACL_DRIFT')
        $stateError.Data['fileState']=$detail
        throw $stateError
    }
}
function New-PaperHbaBackupCandidate([byte[]]$Original,[string]$ExpectedHash,[string]$Kind) {
    if(!$Kind -or $Kind -ceq 'writer'){return ,(New-PaperRestrictionCandidate $Original $ExpectedHash)}
    if($Kind -cne 'publisher' -or (Get-PaperRestrictionHash $Original) -cne $ExpectedHash){throw 'HBA_STAGE_PLAN_DRIFT'}
    $encoding=[Text.UTF8Encoding]::new($false,$true)
    $text=$encoding.GetString($Original)
    if(!$text -or $text.Contains([char]0) -or $text.Contains('marketbrain-paper-publisher')){throw 'HBA_STAGE_SOURCE_UNSUPPORTED'}
    $nl=if($text.Contains("`r`n")){"`r`n"}else{"`n"}
    $lines=@('# BEGIN MARKETBRAIN PAPER PUBLISHER',
        'host marketbrain marketbrain-paper-publisher 127.0.0.1/32 scram-sha-256',
        'local all,replication marketbrain-paper-publisher reject',
        'host all,replication marketbrain-paper-publisher 0.0.0.0/0 reject',
        'host all,replication marketbrain-paper-publisher ::/0 reject',
        '# END MARKETBRAIN PAPER PUBLISHER','')
    $offset=[int]($text[0] -eq [char]0xfeff)
    return ,$encoding.GetBytes($text.Insert($offset,($lines -join $nl)))
}
function New-PaperHbaBackup([string]$Target,$Plan,[string]$BackupRoot,[string]$RunId) {
    if($RunId -cnotmatch '^[a-f0-9]{32}$'){throw 'HBA_STAGE_RUN_ID_INVALID'}
    $targetFull=Assert-PaperCustodyPath $Target
    $base=Assert-PaperCustodyPath $BackupRoot
    if([IO.Path]::GetPathRoot($base) -ine [IO.Path]::GetPathRoot($targetFull)){throw 'HBA_STAGE_SAME_VOLUME_REQUIRED'}
    if(-not(Test-Path -LiteralPath $base)){[void][IO.Directory]::CreateDirectory($base);Protect-PaperHbaBackupAcl $base -Directory}
    Assert-PaperPrivateAcl $base
    $dir=Join-Path $base $RunId
    if(Test-Path -LiteralPath $dir){throw 'HBA_STAGE_BACKUP_ALREADY_EXISTS'}
    [void][IO.Directory]::CreateDirectory($dir);Protect-PaperHbaBackupAcl $dir -Directory
    $original=Read-PaperHbaBytes $targetFull;$sddl=Get-PaperHbaSddl $targetFull
    if((Get-PaperRestrictionHash $original) -cne $Plan.originalHash -or (Get-PaperRestrictionHash ([Text.Encoding]::UTF8.GetBytes($sddl))) -cne $Plan.aclFingerprint){throw 'HBA_STAGE_FILE_OR_ACL_DRIFT'}
    $kind=if($Plan -is [Collections.IDictionary] -or $Plan.PSObject.Properties['kind']){$Plan.kind}else{'writer'}
    $candidate=New-PaperHbaBackupCandidate $original $Plan.originalHash $kind
    if((Get-PaperRestrictionHash $candidate) -cne $Plan.candidateHash -or $candidate.Length -ne $Plan.candidateBytes){throw 'HBA_STAGE_CANDIDATE_MISMATCH'}
    Write-PaperHbaNewFile (Join-Path $dir 'original.bin') $original
    Write-PaperHbaNewFile (Join-Path $dir 'candidate.bin') $candidate
    $journal=[ordered]@{version='PAPER_HBA_BACKUP_V1';kind=$kind;runId=$RunId;target=$targetFull;originalHash=$Plan.originalHash;candidateHash=$Plan.candidateHash;originalSddl=$sddl;aclFingerprint=$Plan.aclFingerprint;createdAtUtc=[DateTime]::UtcNow.ToString('o')}
    Write-PaperHbaNewFile (Join-Path $dir 'recovery.json') ([Text.Encoding]::UTF8.GetBytes(($journal|ConvertTo-Json -Compress)))
    # Journal and both independently re-read byte copies are durable before touching the target.
    $null=Read-PaperHbaBackup $dir
    Assert-PaperHbaFileState $targetFull $Plan.originalHash $sddl
    return $dir
}
function Read-PaperHbaBackup([string]$Directory) {
    $dir=Assert-PaperCustodyPath $Directory;Assert-PaperPrivateAcl $dir
    foreach($name in @('original.bin','candidate.bin','recovery.json')){$f=Assert-PaperCustodyPath (Join-Path $dir $name);Assert-PaperPrivateAcl $f;if((Get-Item -LiteralPath $f).Length -gt 1MB){throw 'HBA_STAGE_BACKUP_SIZE'}}
    $j=[IO.File]::ReadAllText((Join-Path $dir 'recovery.json'))|ConvertFrom-Json
    if($j.version -cne 'PAPER_HBA_BACKUP_V1' -or $j.runId -cnotmatch '^[a-f0-9]{32}$' -or [IO.Path]::GetFileName($dir) -cne $j.runId){throw 'HBA_STAGE_BACKUP_INVALID'}
    $null=Assert-PaperCustodyPath $j.target
    if([IO.Path]::GetFileName($j.target) -ine 'pg_hba.conf'){throw 'HBA_STAGE_TARGET_INVALID'}
    if((Get-PaperRestrictionHash (Read-PaperHbaBytes (Join-Path $dir 'original.bin'))) -cne $j.originalHash -or
       (Get-PaperRestrictionHash (Read-PaperHbaBytes (Join-Path $dir 'candidate.bin'))) -cne $j.candidateHash -or
       (Get-PaperRestrictionHash ([Text.Encoding]::UTF8.GetBytes($j.originalSddl))) -cne $j.aclFingerprint){throw 'HBA_STAGE_BACKUP_HASH_MISMATCH'}
    $kind=if($j.PSObject.Properties['kind']){$j.kind}else{'writer'}
    $rebuilt=New-PaperHbaBackupCandidate (Read-PaperHbaBytes (Join-Path $dir 'original.bin')) $j.originalHash $kind
    if((Get-PaperRestrictionHash $rebuilt) -cne $j.candidateHash){throw 'HBA_STAGE_BACKUP_INVALID'}
    return $j
}
function Set-PaperHbaFileFromBackup([string]$Directory,[switch]$Restore,[System.Collections.IList]$AclObservations=$null) {
    $j=Read-PaperHbaBackup $Directory
    $expected=if($Restore){$j.candidateHash}else{$j.originalHash}
    $desired=if($Restore){$j.originalHash}else{$j.candidateHash}
    $source=Join-Path $Directory $(if($Restore){'original.bin'}else{'candidate.bin'})
    $beforePhase=if($Restore){'RECOVERY_CANDIDATE'}else{'BEFORE_REPLACEMENT'}
    Assert-PaperHbaFileState $j.target $expected $j.originalSddl $beforePhase -AllowAutoInheritedMetadata:$Restore -AclObservations $AclObservations
    # Same parent keeps inherited ACEs comparable to the original target.
    $temp=Join-Path ([IO.Path]::GetDirectoryName($j.target)) ('.mb-hba-replace-'+[Guid]::NewGuid().ToString('N')+'.tmp')
    try {
        Write-PaperHbaNewFile $temp (Read-PaperHbaBytes $source)
        $acl=[Security.AccessControl.FileSecurity]::new();$acl.SetSecurityDescriptorSddlForm($j.originalSddl,[Security.AccessControl.AccessControlSections]'Owner,Group,Access')
        Set-PaperHbaAclObject $temp $acl
        Assert-PaperHbaFileState $temp $desired $j.originalSddl 'PREPARED_TEMPORARY_FILE' -AllowAutoInheritedMetadata -AclObservations $AclObservations
        # Last check immediately before the same-volume replacement. No delete-then-move fallback.
        $lastPhase=if($Restore){'RECOVERY_BEFORE_REPLACEMENT'}else{'IMMEDIATELY_BEFORE_REPLACEMENT'}
        Assert-PaperHbaFileState $j.target $expected $j.originalSddl $lastPhase -AllowAutoInheritedMetadata:$Restore -AclObservations $AclObservations
        [IO.File]::Replace($temp,$j.target,[Management.Automation.Language.NullString]::Value,$false)
        Assert-PaperHbaFileState $j.target $desired $j.originalSddl 'AFTER_REPLACEMENT' -AllowAutoInheritedMetadata -AclObservations $AclObservations
    }finally{if(Test-Path -LiteralPath $temp){$null=Assert-PaperCustodyPath $temp;Remove-Item -LiteralPath $temp}}
}
function Restore-PaperHbaBackup([string]$Directory,[System.Collections.IList]$AclObservations=$null) {
    $j=Read-PaperHbaBackup $Directory
    $current=Get-PaperRestrictionHash (Read-PaperHbaBytes $j.target)
    if($current -ceq $j.originalHash){Assert-PaperHbaFileState $j.target $j.originalHash $j.originalSddl 'RECOVERY_ORIGINAL' -AllowAutoInheritedMetadata -AclObservations $AclObservations;return 'ORIGINAL_ALREADY_PRESENT'}
    if($current -cne $j.candidateHash){throw 'HBA_STAGE_RECOVERY_OWNERSHIP_LOST'}
    # Unknown ACL changes also require review; never overwrite another administrator's edits.
    Set-PaperHbaFileFromBackup $Directory -Restore -AclObservations $AclObservations
    return 'ORIGINAL_RESTORED'
}
function Invoke-PaperHbaTransaction([string]$Directory,[scriptblock]$Validate,[System.Collections.IDictionary]$State) {
    $State.aclMetadataObservations=[Collections.ArrayList]::new()
    $State.replacementAttempted=$true
    try {
        Set-PaperHbaFileFromBackup $Directory -AclObservations $State.aclMetadataObservations
        $State.hbaChanged=$true
        & $Validate
        $State.postValidationPassed=$true
    }catch {
        $originalFailure=$_
        try {$State.recoveryStatus=Restore-PaperHbaBackup $Directory -AclObservations $State.aclMetadataObservations;$State.rollbackFileVerified=$true}
        catch {$State.recoveryStatus='MANUAL_RECOVERY_REQUIRED'}
        throw $originalFailure
    }
}
