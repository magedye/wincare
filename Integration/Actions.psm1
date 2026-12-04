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
    'WinCare.Lsdr.ClearDns'=@{Title='Clear the host DNS client cache';Risk='Medium';Privilege='Current user';Ready=$true;Recovery='Applications repopulate the cache through subsequent name lookups.';Effect='Flush the DNS client cache for the workstation. Existing network settings remain in place.'}
    'WinCare.Process.Close'=@{Title='Close application gracefully';Risk='Medium';Privilege='Current user';Ready=$true;Recovery='Reopen the application manually if needed. The application may ask to save work.';Effect='Send a close request to the exact application window.'}
    'WinCare.Process.Terminate'=@{Title='Terminate one graphical application';Risk='Medium';Privilege='Current user';Ready=$true;Recovery='Reopen the application manually. Unsaved in-memory work can be lost.';Effect='Force the exact current-user application process to exit.'}
    'WinCare.Startup.Remove'=@{Title='Disable one startup registration';Risk='Medium';Privilege='Current user';Ready=$true;RecoveryAction='WinCare.Startup.Restore';Recovery='Restore the original value and registry type while the name is free.';Effect='Remove one current-user Run entry and retain its original registration.'}
    'WinCare.Startup.Restore'=@{Title='Restore one startup registration';Risk='Medium';Privilege='Current user';Ready=$true;Recovery='The restored registration can be disabled again.';Effect='Restore one current-user Run entry. Windows still applies its own startup approval state.'}
    'WinCare.Task.Toggle'=@{Title='Change scheduled task enablement';Risk='Medium';Privilege='Current user task access';Ready=$true;RecoveryAction='WinCare.Task.Restore';Recovery='Restore the previous enablement while the task definition is unchanged.';Effect='Set the exact task to the proposed enabled state. When enabled, its existing triggers can run it.'}
    'WinCare.Task.Restore'=@{Title='Restore scheduled task enablement';Risk='Medium';Privilege='Current user task access';Ready=$true;Recovery='A fresh task review can change the enabled state again.';Effect='Return the exact task to its previously recorded enabled state.'}
    'WinCare.Service.Restart'=@{Title='Restart one service';Risk='Medium';Privilege='Service control rights';Ready=$false;Recovery='Service availability and dependents must be checked; no general rollback.';Effect='Restart only the exact service after dependency review.'}
    'WinCare.Service.Manage'=@{Title='Change one service';Risk='Medium';Privilege='Explicit elevated session';Ready=$true;RecoveryAction='WinCare.Service.Restore';Recovery='Restore the recorded running state or startup mode while the registration is unchanged.';Effect='Apply one approved operation to the exact eligible Local Service registration.'}
    'WinCare.Service.Restore'=@{Title='Restore one service';Risk='Medium';Privilege='Explicit elevated session';Ready=$true;Recovery='A subsequent change requires a new review.';Effect='Return the exact service to its previously recorded running state and startup mode.'}
    'WinCare.App.Remove'=@{Title='Remove one installed application';Risk='Medium';Privilege='Depends on the application scope';Ready=$false;Recovery='Reinstallation may require the original installer or store entitlement.';Effect='Use the appropriate native package mechanism for the verified registration. Uninstall strings are never dispatched.'}
    'WinCare.App.RemoveMsi'=@{Title='Uninstall one current-user MSI application';Risk='Medium';Privilege='Current user';Ready=$true;Recovery='Reinstall from the original trusted package if needed. App data recovery depends on the installer.';Effect='Invoke Windows Installer for one eligible exact product code with restart suppressed.'}
    'WinCare.App.RemoveAppx'=@{Title='Remove one current-user AppX application';Risk='Medium';Privilege='Current user';Ready=$true;Recovery='Reinstall from the original trusted source. Standard package removal can delete app data.';Effect='Remove the exact eligible current-user registration. Windows keeps development app data where supported.'}
    'WinCare.Settings.Preview'=@{Title='Change one Explorer preference';Risk='Low';Privilege='Current user';Ready=$false;Recovery='Restore the previous value or absence when the operation is qualified.';Effect='Change the exact current-user registry preference shown in the preview.'}
    'WinCare.Settings.Extensions'=@{Title='Change known file extension visibility';Risk='Low';Privilege='Current user';Ready=$true;RecoveryAction='WinCare.Settings.RestoreExtensions';Recovery='Restore the recorded value of the file-extension preference.';Effect='Change the exact current-user Explorer setting. The effect may require refreshing an Explorer window.'}
    'WinCare.Settings.RestoreExtensions'=@{Title='Restore known file extension visibility';Risk='Low';Privilege='Current user';Ready=$true;Recovery='A fresh review can change the preference again.';Effect='Restore the original current-user file-extension preference.'}
    'WinCare.Settings.Preference'=@{Title='Change one Explorer preference';Risk='Low';Privilege='Current user';Ready=$true;RecoveryAction='WinCare.Settings.RestorePreference';Recovery='Restore the recorded value while the changed value is still present.';Effect='Save the selected current-user preference. Refresh Explorer if needed.'}
    'WinCare.Settings.RestorePreference'=@{Title='Restore one Explorer preference';Risk='Low';Privilege='Current user';Ready=$true;Recovery='A fresh review can change the preference again.';Effect='Restore the exact previous Explorer preference.'}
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
    if ($message -match '^(Select |Type the exact approval phrase|The process observation is stale|The process is protected|The preview or recovery|The preview has expired|The preview is stale|Restore blocked|The destination is occupied|A protected |The setting is unavailable|The task is no longer|The service is no longer|The startup entry is no longer|The application is protected|The current-user AppX|The file does not have|Another WinCare action is in progress)') {
        return $message
    }
    return 'The target or its state could not be verified. Refresh the inventory and review your exact target.'
}

function Remove-WinCareExpiredPlans {
    param([Parameter(Mandatory)][string]$Store)
    $now = [datetime]::UtcNow
    foreach ($planFile in @(Get-ChildItem -LiteralPath $Store -File -Filter '*.plan' -ErrorAction SilentlyContinue)) {
        if ($planFile.Name -notmatch '^[0-9a-f]{32}\.plan$') { continue }
        # Only prune clearly expired plans (> 10 minutes old); never touch .used or .recovery.
        if (($now - $planFile.LastWriteTimeUtc).TotalMinutes -gt 10) {
            try { [IO.File]::Delete((Resolve-WinCareLocalPath -Path $planFile.FullName)) } catch { $null = $_ }
        }
    }
}

function Write-WinCareActionAudit {
    param([string]$Store,[string]$Id,[string]$Reference,[string]$Status,[string]$Risk='Low',[string]$Approval='None',[object]$Outcome)
    $details=[pscustomobject]@{kind='WinCareAction';qualified=($script:ActionDefinitions.ContainsKey($Id) -and $script:ActionDefinitions[$Id].Ready)}
    if ($Outcome -and $Outcome.PSObject.Properties['RemovedAllocationBytes']) {
        $details | Add-Member -NotePropertyName RemovedAllocationBytes -NotePropertyValue $Outcome.RemovedAllocationBytes
    }
    if ($Outcome -and $Id -in @('WinCare.Cache.Restore','WinCare.Cache.Purge','WinCare.Startup.Restore','WinCare.Task.Restore','WinCare.Settings.RestoreExtensions','WinCare.Settings.RestorePreference','WinCare.Service.Restore') -and $Outcome.RecoveryId) {
        $details | Add-Member -NotePropertyName RecoveryId -NotePropertyValue $Outcome.RecoveryId
    }
    $arguments=@{AuditPath=$Store;Action=$Id;Target=$Reference;Result=$Status;RiskLevel=$Risk;ApprovalState=$Approval;PreviewShown=($Status -ne 'Rejected');Details=$details}
    Write-LsdrAuditEntry @arguments | Out-Null
}

function Get-WinCareLSDRActionCatalog {
    foreach ($entry in (Get-LsdrModuleRegistry) | Where-Object Kind -eq Remediation) {
        $manifest=$entry.Manifest
        $enabled=-not $manifest.PSObject.Properties['enabled'] -or [bool]$manifest.enabled
        $dns=$enabled -and $entry.ModuleId -ceq 'LSDR.REM.ClearDnsCache'
        [pscustomobject]@{Kind='LSDR remediation';Name=$entry.DisplayName;Id=$entry.ModuleId;State=if($dns){'Available for review'}elseif($enabled){'Preview only'}else{'Restricted'}
            Detail=$manifest.description;Risk=$manifest.riskLevel;RequiresAdmin=$manifest.requiresAdmin;Recovery=$manifest.reversibility
            ActionId=if($dns){'WinCare.Lsdr.ClearDns'}elseif($enabled){$entry.ModuleId};ActionTarget=''}
    }
}

function Invoke-WinCareDnsRemediation {
    param([string]$Store,[string]$Reference)
    $root=Join-Path $Store "$Reference.dnswork"
    $null=New-Item -ItemType Directory -Path $root -ErrorAction Stop
    try {
        $context=[pscustomobject]@{RunId=[guid]::NewGuid().ToString();AuditPath=$Store;TempPath=$root;Mode='Operator';IsElevated=(Test-LsdrElevation)}
        $config=Get-LsdrEffectiveConfig -DataRoot $root
        $result=Invoke-LsdrRemediation -RuntimeContext $context -RemediationId 'LSDR.REM.ClearDnsCache' -Config $config -Target $Reference -ApproveRisk Low -Force
        $status=$result.verification.PSObject.Properties['status']
        $verified=$result.executionStatus -ceq 'Completed' -and $status -and $status.Value -ceq 'Verified'
        $detail=if($verified){'LSDR confirmed the flush and verified that the DNS Client service is running.'}
            else{"LSDR reported $($result.executionStatus). Review the audited result before trying again."}
        return [pscustomobject]@{Verified=$verified;Detail=$detail}
    } finally {
        foreach($file in Get-ChildItem -LiteralPath $root -File -Force) {
            if ($file.Name -match '^[a-f0-9-]{36}-(?:rem-input|rem-output|verify-output)\.json$') {
                [IO.File]::Delete((Resolve-WinCareLocalPath -Path $file.FullName))
            }
        }
        if (@(Get-ChildItem -LiteralPath $root -Force).Count -eq 0) { [IO.Directory]::Delete($root) }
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
        'WinCare.Lsdr.ClearDns' {
            if ($Target) { throw 'Select the host DNS cache action from Maintenance.' }
            $preview=Get-WinCareLSDRActionPreview -Store $Store -ActionId 'LSDR.REM.ClearDnsCache' -Target ''
            [pscustomobject]@{Name='Local DNS client cache';Scope='Entire local workstation';EnginePreview=$preview.EnginePreview}
        }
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
        {$_ -in @('WinCare.Settings.RestoreExtensions','WinCare.Settings.RestorePreference')} {
            $record=Read-WinCareProtectedAction -Store $Store -Id $Target -Kind recovery
            $expected=if($ActionId -eq 'WinCare.Settings.RestoreExtensions'){'WinCare.Settings.Extensions'}else{'WinCare.Settings.Preference'}
            if (-not $record.PSObject.Properties['SourceAction'] -or $record.SourceAction -cne $expected) {
                throw 'Select a matching Explorer preference recovery record.'
            }
            $fresh=Get-WinCareWindowsActionReview -Id $expected -Target $record.Snapshot.ActionTarget
            $wasAbsent = $record.Snapshot.PSObject.Properties['WasAbsent'] -and [bool]$record.Snapshot.WasAbsent
            if ($fresh.CurrentValue -ne $record.Snapshot.ProposedValue) {
                throw 'The preview is stale. The Explorer preference changed.'
            }
            if ($wasAbsent) {
                $fresh | Add-Member -NotePropertyName RestoreToAbsent -NotePropertyValue $true -Force
            } elseif ($fresh.ProposedValue -ne $record.Snapshot.CurrentValue) {
                throw 'The preview is stale. The Explorer preference changed.'
            }
            $fresh | Add-Member -NotePropertyName RecoveryId -NotePropertyValue $Target
            $fresh
        }
        'WinCare.Service.Restore' {
            $record=Read-WinCareProtectedAction -Store $Store -Id $Target -Kind recovery
            if (-not $record.PSObject.Properties['SourceAction'] -or $record.SourceAction -cne 'WinCare.Service.Manage') {
                throw 'Select a service recovery record.'
            }
            $fresh=Get-WinCareServiceTarget -Name $record.Snapshot.Name
            if ($fresh.RegistrationHash -cne $record.Snapshot.RegistrationHash -or $fresh.State -cne $record.Snapshot.ProposedState -or
                $fresh.StartupMode -cne $record.Snapshot.ProposedMode) { throw 'The preview is stale. The service no longer matches the previous action.' }
            $fresh | Add-Member -NotePropertyMembers @{Operation='Recovery';ProposedState=$record.Snapshot.State;
                ProposedMode=$record.Snapshot.StartupMode;RecoveryId=$Target}
            $fresh
        }
        'WinCare.App.Remove' { Get-WinCareApplicationReview -Target $Target }
        'WinCare.App.RemoveMsi' { Get-WinCareMsiTarget -Code $Target }
        'WinCare.App.RemoveAppx' { Get-WinCareAppxTarget -Target $Target }
        default { Get-WinCareWindowsActionReview -Id $ActionId -Target $Target }
    }
    $expires=[datetime]::UtcNow.AddMinutes(5).ToString('o')
    $isServiceAction=$ActionId -in @('WinCare.Service.Manage','WinCare.Service.Restore')
    $ready=$definition.Ready -and (-not $isServiceAction -or $snapshot.Elevated)
    $state=if($ready){'Ready for review'}elseif($isServiceAction){'Elevation required'}else{'Preview only'}
    $planId=$null
    $approvalText=$null
    if ($ready) {
        $planId=$id
        $approvalText="APPROVE $id"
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
            elseif($ActionId -ceq 'WinCare.Lsdr.ClearDns'){'Require the pinned LSDR operation result and verification of the DNS Client service.'}
            elseif($ActionId -ceq 'WinCare.App.RemoveMsi'){'Verify the cached MSI and confirm the exact installed product is absent.'}
            elseif($ActionId -ceq 'WinCare.App.RemoveAppx'){'Verify the exact current-user package, dependency eligibility and registration absence.'}
            elseif($ActionId -like 'WinCare.Process.*'){'Verify the current-user application identity and observe whether the exact process exits.'}
            elseif($ActionId -like 'WinCare.Task.*'){'Check the task definition and original enabled state, then verify the new enabled state.'}
            elseif($isServiceAction){'Verify exact service identity, dependencies, startup mode and running state.'}
            elseif($ActionId -like 'WinCare.Startup.*'){'Verify the exact registry name, value type, and registration presence or absence.'}
            elseif($ActionId -like 'WinCare.Settings.*'){'Read back the original value type and applied DWORD.'}
            elseif($definition.Ready){'Check the source path, destination path, and exact SHA-256.'}else{'System-changing execution requires isolated qualification.'}
        PlanId=$planId;ExpiresUtc=if($ready){$expires};
        ConfirmWithButton=($ready -and $definition.Risk -ceq 'Low');
        ApproveText=$approvalText}
}

function Invoke-WinCareApprovedAction {
    param([string]$Store,[string]$Id,[string]$Approval,[object]$Proof)
    $plan=Read-WinCareProtectedAction -Store $Store -Id $Id -Kind plan
    $definition=$script:ActionDefinitions[$plan.ActionId]
    if (-not $definition -or -not $definition.Ready -or $plan.ActionId -cnotin @($script:ActionDefinitions.Keys)) {
        throw 'Select a qualified action. This operation is preview only.'
    }
    if ($plan.ActionId -in @('WinCare.Service.Manage','WinCare.Service.Restore') -and -not (Test-LsdrElevation)) {
        throw 'Select an elevated WinCare session for this exact service action.'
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
    if ($plan.ActionId -eq 'WinCare.Service.Manage' -and $plan.Snapshot.Operation -eq 'Restart') { $recoveryAction=$null }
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
            {$_ -in @('WinCare.Service.Manage','WinCare.Service.Restore')} { Set-WinCareServiceState -Snapshot $plan.Snapshot }
            {$_ -in @('WinCare.Settings.Extensions','WinCare.Settings.RestoreExtensions','WinCare.Settings.Preference','WinCare.Settings.RestorePreference')} {
                Set-WinCareExplorerPreference -Snapshot $plan.Snapshot
            }
            'WinCare.Cache.Purge' {
                $null=Get-WinCareCacheTarget -Path $plan.Snapshot.Path -RecoveryId $priorId -InspectCustody
                Measure-WinCareCustodyRemoval -Snapshot $plan.Snapshot -Apply
            }
            'WinCare.Cache.Quarantine' { Move-WinCareCacheArtifact -Snapshot $plan.Snapshot -OperationId $Id }
            'WinCare.Cache.Restore' { Move-WinCareCacheArtifact -Snapshot $plan.Snapshot -OperationId $Id -Restore }
            'WinCare.Temp.Clean' { Invoke-WinCareTempCleanup -Snapshot $plan.Snapshot -OperationId $Id -Proof $Proof -Store $Store }
            'WinCare.Lsdr.ClearDns' { Invoke-WinCareDnsRemediation -Store $Store -Reference $Id }
            'WinCare.App.RemoveMsi' { Remove-WinCareMsiApplication -Snapshot $plan.Snapshot }
            'WinCare.App.RemoveAppx' { Remove-WinCareAppxApplication -Snapshot $plan.Snapshot }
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
    param([Parameter(Mandatory)][string]$Store)
    # Read bounded cross-month & multi-segment audit entries (not limited to current month!).
    $entries=@(Get-LsdrAuditEntries -AuditPath $Store -AllPeriods -Limit 500)
    $closed=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $seenRecoveryTargets=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $rows=[Collections.Generic.List[object]]::new()

    foreach($entry in $entries) {
        $details=$entry.details
        if ($entry.result -eq 'Verified' -and $details -and $details.PSObject.Properties['RecoveryId'] -and $details.RecoveryId) {
            $null=$closed.Add([string]$details.RecoveryId)
        }
    }

    foreach($entry in $entries) {
        $details=$entry.details
        $recoveryAction=$null
        $recoveryFile = if ($entry.target -cmatch '^[a-f0-9]{32}$') { Join-Path $Store "$($entry.target).recovery" } else { $null }
        $hasRecoveryFile = $recoveryFile -and (Test-Path -LiteralPath $recoveryFile -PathType Leaf)
        if ($entry.action -and $script:ActionDefinitions.ContainsKey($entry.action) -and
            $entry.result -in @('Verified','Verification failed','Failed') -and
            -not $closed.Contains([string]$entry.target) -and $hasRecoveryFile) {
            $recoveryAction=$script:ActionDefinitions[$entry.action]['RecoveryAction']
            if ($recoveryAction) { $null=$seenRecoveryTargets.Add([string]$entry.target) }
        }
        $periodLabel = if ($entry.PSObject.Properties['auditPeriod']) { " [$($entry.auditPeriod)]" } else { '' }
        $rows.Add([pscustomobject]@{
            Kind='Audited action'; Name=$entry.action; State=$entry.result;
            Detail="$($entry.timestampUtc)$periodLabel"; Sequence=$entry.sequence;
            AuditPeriod=if($entry.PSObject.Properties['auditPeriod']){$entry.auditPeriod};
            Risk=$entry.riskLevel; Approval=$entry.approvalState;
            Reference=if($entry.target -cmatch '^[a-f0-9]{32}$'){$entry.target};
            RemovedAllocationBytes=if($details -and $details.PSObject.Properties['RemovedAllocationBytes']){$details.RemovedAllocationBytes};
            ActionId=$recoveryAction; ActionTarget=if($recoveryAction){$entry.target};
            PurgeTarget=if($recoveryAction -eq 'WinCare.Cache.Restore' -and $entry.result -eq 'Verified'){$entry.target}
        })
    }

    # Reconcile ANY remaining active *.recovery records on disk from older periods beyond the 500-entry page!
    foreach ($recFile in @(Get-ChildItem -LiteralPath $Store -File -Filter '*.recovery' -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc -Descending)) {
        if ($recFile.Name -notmatch '^([0-9a-f]{32})\.recovery$') { continue }
        $recId = $Matches[1]
        if ($seenRecoveryTargets.Contains($recId) -or $closed.Contains($recId)) { continue }
        try {
            $rec = Read-WinCareProtectedAction -Store $Store -Id $recId -Kind recovery
            $srcAction = [string]$rec.SourceAction
            $recAction = if ($script:ActionDefinitions.ContainsKey($srcAction)) { $script:ActionDefinitions[$srcAction]['RecoveryAction'] } else { $null }
            if ($recAction) {
                $rows.Add([pscustomobject]@{
                    Kind='Active recovery record'; Name=$srcAction; State='Recoverable';
                    Detail="Active recovery custody from $($recFile.LastWriteTimeUtc.ToString('o'))";
                    Risk='Low'; Approval='PreviouslyApproved'; Reference=$recId;
                    ActionId=$recAction; ActionTarget=$recId;
                    PurgeTarget=if($recAction -eq 'WinCare.Cache.Restore'){$recId}
                })
            }
        }
        catch { $null = $_ }
    }

    return $rows.ToArray()
}

function Invoke-WinCareActionRequest {
    [CmdletBinding()]
    param([object]$Proof,[ValidateSet('ActionPreview','ActionApply','ActionHistory','Maintenance')][string]$Route,[string]$InputValue,[string]$OtherInput)
    foreach($name in @('Audit','Bootstrap','Security','Storage','ModuleRegistry','Config','Contracts','ModuleRunner','RemediationEngine','HistoryStore')) {
        $mPath = Join-Path $Proof.Root "Core/$name.psm1"
        if (Test-Path -LiteralPath $mPath -PathType Leaf) {
            Import-Module $mPath -Scope Global -DisableNameChecking -ErrorAction Stop
        }
    }
    if ($Route -eq 'Maintenance') { return [pscustomobject]@{Status='Completed';Rows=@(Get-WinCareLSDRActionCatalog);Private=$false} }
    $store=Get-WinCareActionStore
    Add-Type -AssemblyName System.Security
    $lockPath=Join-Path $store 'operations.lock'
    if (Test-Path -LiteralPath $lockPath) { $lockPath=Resolve-WinCareLocalPath -Path $lockPath }
    $lock=$null
    $lockWatch=[Diagnostics.Stopwatch]::StartNew()
    while ($null -eq $lock) {
        try {
            $lock=[IO.File]::Open($lockPath,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
        } catch [IO.IOException] {
            if ($lockWatch.ElapsedMilliseconds -ge 3000) {
                return [pscustomobject]@{Status='Blocked';Private=$true;Rows=@([pscustomobject]@{Kind='Action decision';Name='Lock contention';State='Blocked';Detail='Another WinCare action is in progress. Try again once it completes.'})}
            }
            Start-Sleep -Milliseconds 50
        }
    }
    try {
        Remove-WinCareExpiredPlans -Store $store
        $chainCheck = Test-LsdrAuditChain -AuditPath $store -AllPeriods
        if (-not $chainCheck.IsValid) {
            return [pscustomobject]@{Status='Blocked';Private=$true;Rows=@([pscustomobject]@{Kind='Action audit';Name='Audit verification';State='Blocked';Detail='The action audit chain failed integrity verification. Review audit records before continuing.'})}
        }
        if ($Route -eq 'ActionHistory') {
            $rows=@(Get-WinCareActionHistory -Store $store)
            return [pscustomobject]@{Status='Completed';Rows=$rows;Private=$false}
        }
        try {
            if ($Route -eq 'ActionPreview') {
                $row=New-WinCareActionPreview -Store $store -ActionId $InputValue -Target $OtherInput
                return [pscustomobject]@{Status='Completed';Rows=@($row);Private=$true}
            }
            $row=Invoke-WinCareApprovedAction -Store $store -Id $InputValue -Approval $OtherInput -Proof $Proof
            $status=if($row.Verified){'Completed'}else{'Failed'}
            # Index action reference in shared SQLite DB (best-effort; native audit remains authoritative).
            if (Get-Command -Name 'Register-LsdrHistoryActionReference' -ErrorAction SilentlyContinue) {
                try {
                    $recState = if ($row.ActionId) { 'Active' } elseif ($row.Verified) { 'Completed' } else { 'NeedsReconciliation' }
                    Register-LsdrHistoryActionReference -ReferenceId $row.OperationId -ActionId $row.Name -Status $row.State `
                        -AuditPeriod ([datetime]::UtcNow.ToString('yyyy-MM')) -RecoveryId $row.RecoveryId -RecoveryState $recState -Summary $row.Detail | Out-Null
                } catch { $null = $_ }
            }
            return [pscustomobject]@{Status=$status;Rows=@($row);Private=$true}
        } catch {
            $reference=if ($InputValue -cmatch '^[a-f0-9]{32}$') {$InputValue} else {[guid]::NewGuid().ToString('N')}
            Write-WinCareActionAudit -Store $store -Id 'WinCare.ActionRequest' -Reference $reference -Status Rejected -Risk None -Approval Rejected
            $row=[pscustomobject]@{Kind='Action decision';Name='Request blocked';State='Blocked';Detail=(Get-WinCareActionFailure $_)}
            return [pscustomobject]@{Status='Blocked';Rows=@($row);Private=$true}
        }
    } finally { if ($lock) { $lock.Dispose() } }
}

Export-ModuleMember -Function Invoke-WinCareActionRequest
