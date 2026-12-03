#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'WorkspaceCleanup.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'ManagementTargets.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'Providers.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'TempMaintenance.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'InstallerApps.psm1') -DisableNameChecking

$script:ActionDefinitions=@{
    'WinCare.Cache.Quarantine'=@{Title='Quarantine generated cache file';Risk='Low';Privilege='Current user';Ready=$true;RecoveryAction='WinCare.Cache.Restore';Recovery='Restore the exact file while its original path is free.';Effect='Move one validated cache file into same-folder custody. Disk space is not reclaimed.'}
    'WinCare.Cache.Restore'=@{Title='Restore generated cache file';Risk='Low';Privilege='Current user';Ready=$true;Recovery='Requires the original protected custody record and an empty destination.';Effect='Return the retained file to its original cache path.'}
    'WinCare.Cache.Purge'=@{Title='Permanently remove retained cache file';Risk='Medium';Privilege='Current user';Ready=$true;Recovery='No recovery through WinCare after permanent removal.';Effect='Delete one verified generated cache file from WinCare custody. A regenerated original remains untouched.'}
    'WinCare.Temp.Clean'=@{Title='Permanently clean one temporary file';Risk='Medium';Privilege='Current user';Ready=$true;Recovery='An unremoved staged file is returned when its original path is free.';Effect='Stage the exact approved temporary file and run the pinned LSDR cleanup on its isolated folder.'}
    'WinCare.Process.Close'=@{Title='Close application gracefully';Risk='Medium';Privilege='Current user';Ready=$true;Recovery='Reopen the application manually if needed. The application may ask to save work.';Effect='Send a close request to the exact application window.'}
    'WinCare.Process.Terminate'=@{Title='Terminate one graphical application';Risk='Medium';Privilege='Current user';Ready=$true;Recovery='Reopen the application manually. Unsaved in-memory work can be lost.';Effect='Force the exact current-user application process to exit.'}
    'WinCare.Startup.Remove'=@{Title='Disable one startup registration';Risk='Medium';Privilege='Current user';Ready=$true;RecoveryAction='WinCare.Startup.Restore';Recovery='Restore the original value and registry type while the name is free.';Effect='Remove one current-user Run entry and retain its original registration.'}
    'WinCare.Startup.Restore'=@{Title='Restore one startup registration';Risk='Medium';Privilege='Current user';Ready=$true;Recovery='The restored registration can be disabled again.';Effect='Restore one current-user Run entry. Windows still applies its own startup approval state.'}
    'WinCare.Task.Toggle'=@{Title='Change scheduled task enablement';Risk='Medium';Privilege='Current user task access';Ready=$true;RecoveryAction='WinCare.Task.Restore';Recovery='Restore the previous enablement while the task definition is unchanged.';Effect='Set the exact task to the proposed enabled state. When enabled, its existing triggers can run it.'}
    'WinCare.Task.Restore'=@{Title='Restore scheduled task enablement';Risk='Medium';Privilege='Current user task access';Ready=$true;Recovery='A fresh task review can change the enabled state again.';Effect='Return the exact task to its previously recorded enabled state.'}
    'WinCare.Service.Restart'=@{Title='Restart one service';Risk='Medium';Privilege='Service control rights';Ready=$false;Recovery='Service availability and dependents must be checked; no general rollback.';Effect='Restart only the exact service after dependency review.'}
    'WinCare.App.Remove'=@{Title='Remove one installed application';Risk='Medium';Privilege='Depends on the application scope';Ready=$false;Recovery='Reinstallation may require the original installer or store entitlement.';Effect='Use the appropriate native package mechanism for the verified registration. Uninstall strings are never dispatched.'}
    'WinCare.App.RemoveMsi'=@{Title='Uninstall one current-user MSI application';Risk='Medium';Privilege='Current user';Ready=$true;Recovery='Reinstall from the original trusted package if needed. App data recovery depends on the installer.';Effect='Invoke Windows Installer for one eligible exact product code with restart suppressed.'}
    'WinCare.Settings.Preview'=@{Title='Change one Explorer preference';Risk='Low';Privilege='Current user';Ready=$false;Recovery='Restore the previous value or absence when the operation is qualified.';Effect='Change the exact current-user registry preference shown in the preview.'}
    'WinCare.Settings.Extensions'=@{Title='Change known file extension visibility';Risk='Low';Privilege='Current user';Ready=$true;RecoveryAction='WinCare.Settings.RestoreExtensions';Recovery='Restore the recorded value of the file-extension preference.';Effect='Change the exact current-user Explorer setting. The effect may require refreshing an Explorer window.'}
    'WinCare.Settings.RestoreExtensions'=@{Title='Restore known file extension visibility';Risk='Low';Privilege='Current user';Ready=$true;Recovery='A fresh review can change the preference again.';Effect='Restore the original current-user file-extension preference.'}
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
    if ($Outcome -and $Id -in @('WinCare.Cache.Restore','WinCare.Cache.Purge','WinCare.Startup.Restore','WinCare.Task.Restore','WinCare.Settings.RestoreExtensions') -and $Outcome.RecoveryId) {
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
        'WinCare.Temp.Clean' { Get-WinCareUserTempTarget -Path $Target }
        'WinCare.Startup.Restore' {
            $record=Read-WinCareProtectedAction -Store $Store -Id $Target -Kind recovery
            if (-not $record.PSObject.Properties['SourceAction'] -or $record.SourceAction -cne 'WinCare.Startup.Remove') {
                throw 'Select a startup recovery record.'
            }
            Test-WinCareStartupRecovery -Snapshot $record.Snapshot
            $record.Snapshot | Add-Member -NotePropertyName RecoveryId -NotePropertyValue $Target
            $record.Snapshot
        }
        'WinCare.Task.Restore' {
            $record=Read-WinCareProtectedAction -Store $Store -Id $Target -Kind recovery
            if (-not $record.PSObject.Properties['SourceAction'] -or $record.SourceAction -cne 'WinCare.Task.Toggle') {
                throw 'Select a scheduled task recovery record.'
            }
            $fresh=Get-WinCareWindowsActionReview -Id 'WinCare.Task.Toggle' -Target $record.Snapshot.Path
            if ($fresh.DefinitionHash -cne $record.Snapshot.DefinitionHash -or $fresh.Enabled -ne $record.Snapshot.ProposedEnabled) {
                throw 'The preview is stale. The scheduled task no longer matches the previous action.'
            }
            $fresh | Add-Member -NotePropertyName RecoveryId -NotePropertyValue $Target
            $fresh
        }
        'WinCare.Settings.RestoreExtensions' {
            $record=Read-WinCareProtectedAction -Store $Store -Id $Target -Kind recovery
            if (-not $record.PSObject.Properties['SourceAction'] -or $record.SourceAction -cne 'WinCare.Settings.Extensions') {
                throw 'Select a file-extension preference recovery record.'
            }
            $fresh=Get-WinCareWindowsActionReview -Id 'WinCare.Settings.Extensions' -Target 'extensions'
            if ($fresh.CurrentValue -ne $record.Snapshot.ProposedValue) { throw 'The preview is stale. The file-extension preference changed.' }
            $fresh | Add-Member -NotePropertyName RecoveryId -NotePropertyValue $Target
            $fresh
        }
        'WinCare.App.Remove' { Get-WinCareApplicationReview -Target $Target }
        'WinCare.App.RemoveMsi' { Get-WinCareMsiTarget -Code $Target }
        default { Get-WinCareWindowsActionReview -Id $ActionId -Target $Target }
    }
    $expires=[datetime]::UtcNow.AddMinutes(5).ToString('o')
    $state=if ($definition.Ready) {'Ready for review'} else {'Preview only'}
    if ($definition.Ready) {
        $record=[pscustomobject]@{Version='1.0';Id=$id;ActionId=$ActionId;Snapshot=$snapshot;ExpiresUtc=$expires}
        Write-WinCareProtectedAction -Store $Store -Record $record -Kind plan
    }
    Write-WinCareActionAudit -Store $Store -Id $ActionId -Reference $id -Status 'Previewed' -Risk $definition.Risk
    $publicTarget=if ($snapshot.PSObject.Properties['PrivateCommand']) { $snapshot | Select-Object * -ExcludeProperty PrivateCommand } else { $snapshot }
    [pscustomobject]@{Kind='Action preview';Name=$definition.Title;State=$state;Detail=$definition.Effect;Risk=$definition.Risk
        SupportedEnvironment='Windows PowerShell 5.1. Operational qualification is scoped to the tested Windows workstation and target types.'
        Privilege=$definition.Privilege;Recovery=$definition.Recovery;Target=$publicTarget;ActionId=$ActionId
        Verification=if($ActionId -ceq 'WinCare.Cache.Purge'){'Verify the exact custody file and its allocation before removal, then verify its absence.'}
            elseif($ActionId -ceq 'WinCare.Temp.Clean'){'Verify the exact file identity, age and hash. Require the LSDR result and verification for one staged deletion.'}
            elseif($ActionId -ceq 'WinCare.App.RemoveMsi'){'Verify the cached MSI and confirm the exact installed product is absent.'}
            elseif($ActionId -like 'WinCare.Process.*'){'Verify the current-user application identity and observe whether the exact process exits.'}
            elseif($ActionId -like 'WinCare.Task.*'){'Check the task definition and original enabled state, then verify the new enabled state.'}
            elseif($ActionId -like 'WinCare.Startup.*'){'Verify the exact registry name, value type, and registration presence or absence.'}
            elseif($ActionId -in @('WinCare.Settings.Extensions','WinCare.Settings.RestoreExtensions')){'Read back the original value type and applied DWORD.'}
            elseif($definition.Ready){'Check the source path, destination path, and exact SHA-256.'}else{'System-changing execution requires isolated qualification.'}
        PlanId=if($definition.Ready){$id};ExpiresUtc=if($definition.Ready){$expires};
        ConfirmWithButton=($definition.Ready -and $definition.Risk -ceq 'Low');
        ApproveText=if($definition.Ready){"APPROVE $id"}}
}

function Invoke-WinCareApprovedAction {
    param([string]$Store,[string]$Id,[string]$Approval,[object]$Proof)
    $plan=Read-WinCareProtectedAction -Store $Store -Id $Id -Kind plan
    $definition=$script:ActionDefinitions[$plan.ActionId]
    if (-not $definition -or -not $definition.Ready -or $plan.ActionId -cnotin @($script:ActionDefinitions.Keys)) {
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
    $recoveryAction=$definition['RecoveryAction']
    $priorId=if($plan.Snapshot.PSObject.Properties['RecoveryId']){$plan.Snapshot.RecoveryId}
    $quarantine=$plan.ActionId -ceq 'WinCare.Cache.Quarantine'
    try {
        if ($priorId -and -not (Test-Path -LiteralPath (Join-Path $Store "$priorId.recovery") -PathType Leaf)) {
            throw 'The preview or recovery record is missing or has already been used.'
        }
        if ($recoveryAction) {
            $record=[pscustomobject]@{Version='1.0';Id=$Id;SourceAction=$plan.ActionId;Snapshot=$plan.Snapshot}
            Write-WinCareProtectedAction -Store $Store -Kind recovery -Record $record
        }
        $result=switch -CaseSensitive ($plan.ActionId) {
            'WinCare.Process.Close' { Close-WinCareApplication -Snapshot $plan.Snapshot }
            'WinCare.Process.Terminate' { Close-WinCareApplication -Snapshot $plan.Snapshot -Terminate }
            'WinCare.Startup.Remove' { Set-WinCareStartupRegistration -Snapshot $plan.Snapshot }
            'WinCare.Startup.Restore' {
                Test-WinCareStartupRecovery -Snapshot $plan.Snapshot
                Set-WinCareStartupRegistration -Snapshot $plan.Snapshot -Restore
            }
            {$_ -in @('WinCare.Task.Toggle','WinCare.Task.Restore')} { Set-WinCareTaskEnabled -Snapshot $plan.Snapshot }
            {$_ -in @('WinCare.Settings.Extensions','WinCare.Settings.RestoreExtensions')} { Set-WinCareExtensionPreference -Snapshot $plan.Snapshot }
            'WinCare.Cache.Purge' {
                $null=Get-WinCareCacheTarget -Path $plan.Snapshot.Path -RecoveryId $priorId -InspectCustody
                Measure-WinCareCustodyRemoval -Snapshot $plan.Snapshot -Apply
            }
            'WinCare.Cache.Quarantine' { Move-WinCareCacheArtifact -Snapshot $plan.Snapshot -OperationId $Id }
            'WinCare.Cache.Restore' { Move-WinCareCacheArtifact -Snapshot $plan.Snapshot -OperationId $Id -Restore }
            'WinCare.Temp.Clean' { Invoke-WinCareTempCleanup -Snapshot $plan.Snapshot -OperationId $Id -Proof $Proof -Store $Store }
            'WinCare.App.RemoveMsi' { Remove-WinCareMsiApplication -Snapshot $plan.Snapshot }
            default { throw 'Select a qualified action. This operation is preview only.' }
        }
        $status=if($result.Verified){'Verified'}else{'Verification failed'}
        $message=if($result.PSObject.Properties['Detail']){$result.Detail}
            elseif(-not $result.Verified){'Review the custody record. The final file state could not be verified.'}
            elseif($plan.ActionId -ceq 'WinCare.Cache.Purge'){"Removal verified. The file used $($result.RemovedAllocationBytes) bytes of NTFS allocation before removal. Volume-wide free space is not measured."}
            else{'The destination hash and source absence were verified.'}
        if ($priorId -and $result.Verified) {
            $source=Resolve-WinCareLocalPath -Path (Join-Path $Store "$priorId.recovery")
            try { [IO.File]::Move($source,(Join-Path $Store "$priorId.recovered")) }
            catch { $status='Verification failed';$message='The action executed. The recovery record could not be retired. Review the final state before continuing.' }
        }
    } catch {
        $status='Failed'
        $message=Get-WinCareActionFailure $_
        $result=[pscustomobject]@{Verified=$false}
    }
    $recoveryId=if($priorId){$priorId}elseif($recoveryAction){$Id}
    if(-not $result.PSObject.Properties['RecoveryId']) { $result | Add-Member -NotePropertyName RecoveryId -NotePropertyValue $recoveryId }
    try { Write-WinCareActionAudit -Store $Store -Id $plan.ActionId -Reference $Id -Status $status -Approval $approvalKind -Risk $definition.Risk -Outcome $result }
    catch {
        $status='Audit incomplete'
        $message='The final audit entry could not be recorded. Inspect the current target and any recovery record before continuing.'
    }
    return [pscustomobject]@{Kind='Action result';Name=$definition.Title;State=$status;Detail=$message;
        OperationId=$Id;Verified=($result.Verified -and $status -eq 'Verified');RecoveryId=$recoveryId;
        Bytes=if($result.PSObject.Properties['Bytes']){$result.Bytes};
        ReclaimedBytes=if($result.PSObject.Properties['ReclaimedBytes']){$result.ReclaimedBytes};
        RemovedAllocationBytes=if($result.PSObject.Properties['RemovedAllocationBytes']){$result.RemovedAllocationBytes};
        CloseRequested=if($result.PSObject.Properties['CloseRequested']){$result.CloseRequested};
        StagedPath=if($result.PSObject.Properties['StagedPath']){$result.StagedPath};
        ActionId=if($recoveryAction -and $status -eq 'Verified'){$recoveryAction};ActionTarget=$recoveryId;
        PurgeTarget=if($quarantine -and $status -eq 'Verified'){$recoveryId}}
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
        $recoveryAction=$null
        if ($entry.action -and $script:ActionDefinitions.ContainsKey($entry.action) -and
            $entry.result -in @('Verified','Verification failed') -and -not $closed.Contains($entry.target)) {
            $recoveryAction=$script:ActionDefinitions[$entry.action]['RecoveryAction']
        }
        [pscustomobject]@{Kind='Audited action';Name=$entry.action;State=$entry.result;Detail=$entry.timestampUtc;Sequence=$entry.sequence;
            Risk=$entry.riskLevel;Approval=$entry.approvalState;Reference=if($entry.target -cmatch '^[a-f0-9]{32}$'){$entry.target};
            RemovedAllocationBytes=if($details -and $details.PSObject.Properties['RemovedAllocationBytes']){$details.RemovedAllocationBytes};
            ActionId=$recoveryAction;ActionTarget=if($recoveryAction){$entry.target};
            PurgeTarget=if($recoveryAction -eq 'WinCare.Cache.Restore' -and $entry.result -eq 'Verified'){$entry.target}}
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
            $row=Invoke-WinCareApprovedAction -Store $store -Id $InputValue -Approval $OtherInput -Proof $Proof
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
