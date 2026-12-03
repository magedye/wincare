#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'WorkspaceCleanup.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'ManagementTargets.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'Providers.psm1') -DisableNameChecking

$script:ActionDefinitions=@{
    'WinCare.Cache.Quarantine'=@{Title='Quarantine generated cache file';Risk='Low';Privilege='Current user';Ready=$true;Recovery='Restore the exact file while its original path is free.';Effect='Move one validated cache file into same-folder custody. Disk space is not reclaimed.'}
    'WinCare.Cache.Restore'=@{Title='Restore generated cache file';Risk='Low';Privilege='Current user';Ready=$true;Recovery='Requires the original protected custody record and an empty destination.';Effect='Return the retained file to its original cache path.'}
    'WinCare.Cache.Purge'=@{Title='Permanently remove retained cache file';Risk='Medium';Privilege='Current user';Ready=$true;Recovery='No recovery through WinCare after permanent removal.';Effect='Delete one verified generated cache file from WinCare custody. A regenerated original remains untouched.'}
    'WinCare.Process.Close'=@{Title='Close application gracefully';Risk='Medium';Privilege='Current user';Ready=$true;Recovery='Reopen the application manually if needed. The application may ask to save work.';Effect='Send a close request to the exact application window.'}
    'WinCare.Process.Terminate'=@{Title='Terminate one process';Risk='Medium';Privilege='Current user';Ready=$false;Recovery='No recovery of in-memory state.';Effect='Terminate only the exact confirmed process instance.'}
    'WinCare.Startup.Remove'=@{Title='Remove one startup entry';Risk='Medium';Privilege='Current user';Ready=$false;Recovery='Requires a validated capture of the exact registry value and type.';Effect='Remove one current-user Run registration.'}
    'WinCare.Task.Toggle'=@{Title='Change scheduled task enablement';Risk='Medium';Privilege='Task access rights';Ready=$false;Recovery='Requires a validated capture of the previous enabled state.';Effect='Toggle the exact task enabled state.'}
    'WinCare.Service.Restart'=@{Title='Restart one service';Risk='Medium';Privilege='Service control rights';Ready=$false;Recovery='Service availability and dependents must be checked; no general rollback.';Effect='Restart only the exact service after dependency review.'}
    'WinCare.App.Remove'=@{Title='Remove one installed application';Risk='Medium';Privilege='Depends on the application scope';Ready=$false;Recovery='Reinstallation may require the original installer or store entitlement.';Effect='Use the appropriate native package mechanism for the verified registration. Uninstall strings are never dispatched.'}
    'WinCare.Settings.Preview'=@{Title='Change one Explorer preference';Risk='Low';Privilege='Current user';Ready=$false;Recovery='Restore the previous value or absence when the operation is qualified.';Effect='Change the exact current-user registry preference shown in the preview.'}
}

function Get-WinCareActionStore {
    $path=Resolve-WinCareLocalPath -Path ([Environment]::GetFolderPath('LocalApplicationData')) -Directory
    foreach($segment in @('WinCare','Actions-v1')) {
        $path=Join-Path $path $segment
        if(-not (Test-Path -LiteralPath $path)) { $null=[IO.Directory]::CreateDirectory($path) }
        $path=Resolve-WinCareLocalPath -Path $path -Directory
    }
    return $path
}

function Read-WinCareProtectedAction {
    param([string]$Store,[string]$Id,[ValidateSet('plan','recovery')][string]$Kind)
    if ($Id -cnotmatch '^[0-9a-f]{32}$') { throw 'Select a valid action or recovery identifier.' }
    $path=Join-Path $Store "$Id.$Kind"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw 'The preview or recovery record is missing or has already been used.' }
    $path=Resolve-WinCareLocalPath -Path $path
    if ((Get-Item -LiteralPath $path -Force).Length -gt 32KB) { throw 'The protected action record is invalid.' }
    $scope=[Security.Cryptography.DataProtectionScope]::CurrentUser
    $entropy=[Text.Encoding]::UTF8.GetBytes("WinCare.Actions/v1/$Kind/$Id")
    $clear=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($path),$entropy,$scope)
    $record=[Text.Encoding]::UTF8.GetString($clear) | ConvertFrom-Json
    if ($record.Id -cne $Id -or $record.Version -cne '1.0') { throw 'The protected action record is invalid.' }
    return $record
}

function Write-WinCareProtectedAction {
    param([string]$Store,[object]$Record,[ValidateSet('plan','recovery')][string]$Kind)
    $path=Join-Path $Store "$($Record.Id).$Kind"
    $data=[Text.Encoding]::UTF8.GetBytes(($Record | ConvertTo-Json -Depth 10 -Compress))
    $entropy=[Text.Encoding]::UTF8.GetBytes("WinCare.Actions/v1/$Kind/$($Record.Id)")
    $protected=[Security.Cryptography.ProtectedData]::Protect($data,$entropy,[Security.Cryptography.DataProtectionScope]::CurrentUser)
    $stream=[IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $stream.Write($protected,0,$protected.Length);$stream.Flush($true) }
    finally { $stream.Dispose() }
}

function Get-WinCareActionFailure {
    param([object]$ErrorRecord)
    $message=$ErrorRecord.Exception.Message
    if ($message -match '^(Select |Type the exact approval phrase|The process observation is stale|The process is protected|The preview or recovery|The preview has expired|The preview is stale|Restore blocked|The destination is occupied|A protected |The setting is unavailable|The task is no longer|The service is no longer|The startup entry is no longer|The application is protected|The current-user AppX|The file does not have)') {
        return $message
    }
    return 'The target or its state could not be verified. Refresh the inventory and review your exact target.'
}

function Write-WinCareActionAudit {
    param([string]$Store,[string]$Id,[string]$Reference,[string]$Status,[string]$Risk='Low',[string]$Approval='None',[object]$Outcome)
    $details=[pscustomobject]@{kind='WinCareAction';qualified=($script:ActionDefinitions.ContainsKey($Id) -and $script:ActionDefinitions[$Id].Ready)}
    if ($Outcome -and $Outcome.PSObject.Properties['RemovedAllocationBytes']) {
        $details | Add-Member -NotePropertyName RemovedAllocationBytes -NotePropertyValue $Outcome.RemovedAllocationBytes
    }
    if ($Outcome -and $Id -in @('WinCare.Cache.Restore','WinCare.Cache.Purge') -and $Outcome.RecoveryId) {
        $details | Add-Member -NotePropertyName RecoveryId -NotePropertyValue $Outcome.RecoveryId
    }
    $arguments=@{AuditPath=$Store;Action=$Id;Target=$Reference;Result=$Status;RiskLevel=$Risk;ApprovalState=$Approval;PreviewShown=($Status -ne 'Rejected');Details=$details}
    Write-LsdrAuditEntry @arguments | Out-Null
}

function Get-WinCareLSDRActionCatalog {
    foreach ($entry in (Get-LsdrModuleRegistry) | Where-Object Kind -eq Remediation) {
        $manifest=$entry.Manifest
        $enabled=-not $manifest.PSObject.Properties['enabled'] -or [bool]$manifest.enabled
        [pscustomobject]@{Kind='LSDR remediation';Name=$entry.DisplayName;Id=$entry.ModuleId;State=if($enabled){'Preview only'}else{'Restricted'}
            Detail=$manifest.description;Risk=$manifest.riskLevel;RequiresAdmin=$manifest.requiresAdmin;Recovery=$manifest.reversibility
            ActionId=if($enabled){$entry.ModuleId};ActionTarget=''}
    }
}

function Get-WinCareLSDRActionPreview {
    param([string]$Store,[string]$ActionId,[string]$Target)
    $item=Get-LsdrModuleById -ModuleId $ActionId
    if ($item.Kind -ne 'Remediation' -or ($item.Manifest.PSObject.Properties['enabled'] -and -not $item.Manifest.enabled)) {
        throw 'Select an available LSDR remediation. This operation is restricted.'
    }
    $config=Get-LsdrEffectiveConfig
    if ($Target -and ($ActionId -ne 'LSDR.REM.RestartAllowedService' -or $Target -cnotin $config.remediation.allowedServices)) {
        throw 'Select a registered, allowlisted LSDR service target.'
    }
    if ($ActionId -eq 'LSDR.REM.RestartAllowedService' -and -not $Target) {
        throw ('Select an exact LSDR allowlisted service: '+($config.remediation.allowedServices -join ', ')+'.')
    }
    $context=[pscustomobject]@{RunId=[guid]::NewGuid().ToString();AuditPath=$Store;Mode='ReadOnly';IsElevated=(Test-LsdrElevation)}
    $preview=Invoke-LsdrRemediation -RuntimeContext $context -RemediationId $ActionId -Config $config -Target $Target -WhatIf
    if ($preview.executionStatus -cne 'Previewed') { throw 'The LSDR engine could not produce a preview.' }
    Write-WinCareActionAudit -Store $Store -Id $ActionId -Reference $context.RunId -Status 'Previewed' -Risk $item.Manifest.riskLevel
    return [pscustomobject]@{Kind='Action preview';Name=$item.DisplayName;State='Preview only';Detail=$item.Manifest.description;
        RequiresAdmin=$item.Manifest.requiresAdmin;Preconditions=$item.Manifest.preconditions;Verification=$item.Manifest.verificationEntryPoint;EnginePreview=$preview}
}

function New-WinCareActionPreview {
    param([string]$Store,[string]$ActionId,[string]$Target)
    if ($ActionId -cmatch '^LSDR\.REM\.[A-Za-z]{1,100}$') { return (Get-WinCareLSDRActionPreview -Store $Store -ActionId $ActionId -Target $Target) }
    $definition=$script:ActionDefinitions[$ActionId]
    if (-not $definition -or $ActionId -cnotin @($script:ActionDefinitions.Keys)) { throw 'Select a registered action.' }
    $id=[guid]::NewGuid().ToString('N')
    $snapshot=switch ($ActionId) {
        'WinCare.Cache.Quarantine' { Get-WinCareCacheTarget -Path $Target }
        {$_ -in @('WinCare.Cache.Restore','WinCare.Cache.Purge')} {
            $purge=$ActionId -ceq 'WinCare.Cache.Purge'
            $record=Read-WinCareProtectedAction -Store $Store -Id $Target -Kind recovery
            $fresh=Get-WinCareCacheTarget -Path $record.Snapshot.Path -RecoveryId $Target -InspectCustody:$purge
            if ($fresh.Hash -cne $record.Snapshot.Hash -or $fresh.Length -ne $record.Snapshot.Length) {
                throw 'The preview is stale or the recovery file was changed.'
            }
            if ($purge) { Measure-WinCareCustodyRemoval -Snapshot $fresh } else { $fresh }
        }
        'WinCare.App.Remove' { Get-WinCareApplicationReview -Target $Target }
        default { Get-WinCareWindowsActionReview -Id $ActionId -Target $Target }
    }
    $expires=[datetime]::UtcNow.AddMinutes(5).ToString('o')
    $state=if ($definition.Ready) {'Ready for review'} else {'Preview only'}
    if ($definition.Ready) {
        $record=[pscustomobject]@{Version='1.0';Id=$id;ActionId=$ActionId;Snapshot=$snapshot;ExpiresUtc=$expires}
        Write-WinCareProtectedAction -Store $Store -Record $record -Kind plan
    }
    Write-WinCareActionAudit -Store $Store -Id $ActionId -Reference $id -Status 'Previewed' -Risk $definition.Risk
    [pscustomobject]@{Kind='Action preview';Name=$definition.Title;State=$state;Detail=$definition.Effect;Risk=$definition.Risk
        SupportedEnvironment='Windows 10 22H2 or Windows 11 with Windows PowerShell 5.1; per-target checks apply.'
        Privilege=$definition.Privilege;Recovery=$definition.Recovery;Target=$snapshot;ActionId=$ActionId
        Verification=if($ActionId -ceq 'WinCare.Cache.Purge'){'Verify the exact custody file and its allocation before removal, then verify its absence.'}
            elseif($ActionId -ceq 'WinCare.Process.Close'){'Verify the current-user application identity and observe whether the exact process exits.'}
            elseif($definition.Ready){'Check the source path, destination path, and exact SHA-256.'}else{'System-changing execution requires isolated qualification.'}
        PlanId=if($definition.Ready){$id};ExpiresUtc=if($definition.Ready){$expires};
        ConfirmWithButton=($definition.Ready -and $definition.Risk -ceq 'Low');
        ApproveText=if($definition.Ready){"APPROVE $id"}}
}

function Invoke-WinCareApprovedAction {
    param([string]$Store,[string]$Id,[string]$Approval)
    $plan=Read-WinCareProtectedAction -Store $Store -Id $Id -Kind plan
    $definition=$script:ActionDefinitions[$plan.ActionId]
    if (-not $definition -or -not $definition.Ready -or
        $plan.ActionId -cnotin @('WinCare.Cache.Quarantine','WinCare.Cache.Restore','WinCare.Cache.Purge','WinCare.Process.Close')) {
        throw 'Select a qualified action. This operation is preview only.'
    }
    $approvalKind=if($Approval -ceq "APPROVE $Id"){'ExactPhrase'}elseif($definition.Risk -ceq 'Low' -and $Approval -ceq "CONFIRM $Id"){'Confirmed'}
    if (-not $approvalKind) {
        Write-WinCareActionAudit -Store $Store -Id $plan.ActionId -Reference $Id -Status Rejected -Approval Invalid -Risk $definition.Risk
        throw 'Type the exact approval phrase shown in the preview.'
    }
    if ([datetimeoffset]::Parse($plan.ExpiresUtc).UtcDateTime -le [datetime]::UtcNow) {
        throw 'The preview has expired. Collect a new preview.'
    }
    $claim=Join-Path $Store "$Id.used"
    [IO.File]::Move((Resolve-WinCareLocalPath -Path (Join-Path $Store "$Id.plan")),$claim)
    Write-WinCareActionAudit -Store $Store -Id $plan.ActionId -Reference $Id -Status Started -Approval $approvalKind -Risk $definition.Risk
    $restore=$plan.ActionId -ceq 'WinCare.Cache.Restore'
    $quarantine=$plan.ActionId -ceq 'WinCare.Cache.Quarantine'
    $purge=$plan.ActionId -ceq 'WinCare.Cache.Purge'
    $close=$plan.ActionId -ceq 'WinCare.Process.Close'
    try {
        if ($quarantine) {
            Write-WinCareProtectedAction -Store $Store -Kind recovery -Record ([pscustomobject]@{Version='1.0';Id=$Id;Snapshot=$plan.Snapshot})
        }
        $result=if ($close) {
            Close-WinCareApplication -Snapshot $plan.Snapshot
        } elseif ($purge) {
            $null=Get-WinCareCacheTarget -Path $plan.Snapshot.Path -RecoveryId $plan.Snapshot.RecoveryId -InspectCustody
            Measure-WinCareCustodyRemoval -Snapshot $plan.Snapshot -Apply
        } else {
            Move-WinCareCacheArtifact -Snapshot $plan.Snapshot -OperationId $Id -Restore:$restore
        }
        $status=if($result.Verified){'Verified'}else{'Verification failed'}
        $message=if($close){$result.Detail}
            elseif(-not $result.Verified){'Review the custody record. The final file state could not be verified.'}
            elseif($purge){"Removal verified. The file used $($result.RemovedAllocationBytes) bytes of NTFS allocation before removal. Volume-wide free space is not measured."}
            else{'The destination hash and source absence were verified.'}
    } catch {
        $status='Failed'
        $message=Get-WinCareActionFailure $_
        $result=[pscustomobject]@{Verified=$false;Bytes=0;ReclaimedBytes=0;RecoveryId=if($restore){$plan.Snapshot.RecoveryId}else{$Id}}
    }
    try { Write-WinCareActionAudit -Store $Store -Id $plan.ActionId -Reference $Id -Status $status -Approval $approvalKind -Risk $definition.Risk -Outcome $result }
    catch {
        $status='Audit incomplete'
        $message='The final audit entry could not be recorded. Inspect the protected custody record and the filesystem state before continuing.'
    }
    return [pscustomobject]@{Kind='Action result';Name=$definition.Title;State=$status;Detail=$message;
        OperationId=$Id;Verified=($result.Verified -and $status -eq 'Verified');Bytes=$result.Bytes;ReclaimedBytes=$result.ReclaimedBytes;RecoveryId=$result.RecoveryId;
        RemovedAllocationBytes=if($result.PSObject.Properties['RemovedAllocationBytes']){$result.RemovedAllocationBytes};
        CloseRequested=if($result.PSObject.Properties['CloseRequested']){$result.CloseRequested};
        ActionId=if($quarantine -and $status -eq 'Verified'){'WinCare.Cache.Restore'};ActionTarget=$result.RecoveryId;
        PurgeTarget=if($quarantine -and $status -eq 'Verified'){$result.RecoveryId}}
}

function Get-WinCareActionHistory {
    param([string]$AuditFile)
    if (-not (Test-Path -LiteralPath $AuditFile -PathType Leaf)) { return }
    $entries=@(Get-Content -LiteralPath $AuditFile -Tail 200 -Encoding UTF8 | Where-Object {$_} | ForEach-Object {$_ | ConvertFrom-Json})
    $closed=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($entry in @($entries | Sort-Object sequence -Descending)) {
        $details=$entry.details
        if ($entry.result -eq 'Verified' -and $details -and $details.PSObject.Properties['RecoveryId']) {
            $null=$closed.Add($details.RecoveryId)
        }
        $hasRecovery=$entry.action -ceq 'WinCare.Cache.Quarantine' -and $entry.result -in @('Verified','Verification failed') -and -not $closed.Contains($entry.target)
        [pscustomobject]@{Kind='Audited action';Name=$entry.action;State=$entry.result;Detail=$entry.timestampUtc;Sequence=$entry.sequence;
            Risk=$entry.riskLevel;Approval=$entry.approvalState;Reference=if($entry.target -cmatch '^[a-f0-9]{32}$'){$entry.target};
            RemovedAllocationBytes=if($details -and $details.PSObject.Properties['RemovedAllocationBytes']){$details.RemovedAllocationBytes};
            ActionId=if($hasRecovery){'WinCare.Cache.Restore'};ActionTarget=if($hasRecovery){$entry.target};
            PurgeTarget=if($hasRecovery -and $entry.result -eq 'Verified'){$entry.target}}
    }
}

function Invoke-WinCareActionRequest {
    [CmdletBinding()]
    param([object]$Proof,[ValidateSet('ActionPreview','ActionApply','ActionHistory','Maintenance')][string]$Route,[string]$InputValue,[string]$OtherInput)
    foreach($name in @('Audit','Bootstrap','Security','Storage','ModuleRegistry','Config','Contracts','RemediationEngine')) {
        Import-Module (Join-Path $Proof.Root "Core/$name.psm1") -Scope Global -DisableNameChecking -ErrorAction Stop
    }
    if ($Route -eq 'Maintenance') { return [pscustomobject]@{Status='Completed';Rows=@(Get-WinCareLSDRActionCatalog);Private=$false} }
    $store=Get-WinCareActionStore
    Add-Type -AssemblyName System.Security
    $lockPath=Join-Path $store 'operations.lock'
    if (Test-Path -LiteralPath $lockPath) { $lockPath=Resolve-WinCareLocalPath -Path $lockPath }
    $lock=[IO.File]::Open($lockPath,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    try {
        $audit=Get-LsdrAuditFilePath -AuditPath $store
        if (Test-Path -LiteralPath $audit) {
            $audit=Resolve-WinCareLocalPath -Path $audit
            if ((Get-Item -LiteralPath $audit -Force).Length -gt 8MB -or -not (Test-LsdrAuditChain -AuditPath $store).IsValid) {
                return [pscustomobject]@{Status='Blocked';Private=$true;Rows=@([pscustomobject]@{Kind='Action audit';Name='Audit verification';State='Blocked';Detail='The current audit file failed integrity or size checks.'})}
            }
        }
        if ($Route -eq 'ActionHistory') {
            $rows=@(Get-WinCareActionHistory -AuditFile $audit)
            return [pscustomobject]@{Status='Completed';Rows=$rows;Private=$false}
        }
        try {
            if ($Route -eq 'ActionPreview') {
                $row=New-WinCareActionPreview -Store $store -ActionId $InputValue -Target $OtherInput
                return [pscustomobject]@{Status='Completed';Rows=@($row);Private=$true}
            }
            $row=Invoke-WinCareApprovedAction -Store $store -Id $InputValue -Approval $OtherInput
            $status=if($row.Verified){'Completed'}else{'Failed'}
            return [pscustomobject]@{Status=$status;Rows=@($row);Private=$true}
        } catch {
            $reference=if ($InputValue -cmatch '^[a-f0-9]{32}$') {$InputValue} else {[guid]::NewGuid().ToString('N')}
            Write-WinCareActionAudit -Store $store -Id 'WinCare.ActionRequest' -Reference $reference -Status Rejected -Risk None -Approval Rejected
            $row=[pscustomobject]@{Kind='Action decision';Name='Request blocked';State='Blocked';Detail=(Get-WinCareActionFailure $_)}
            return [pscustomobject]@{Status='Blocked';Rows=@($row);Private=$true}
        }
    } finally { $lock.Dispose() }
}

Export-ModuleMember -Function Invoke-WinCareActionRequest
