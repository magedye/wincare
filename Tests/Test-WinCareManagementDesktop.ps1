#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AppRoot,[Parameter(Mandatory)][string]$FixtureRoot,[string]$EngineRoot,
    [string]$BytecodeFixture,[switch]$IncludeProcessFixture,[switch]$Focused,[switch]$HostFixtures,
    [switch]$HostOnly,[switch]$VerifyFileExtensions,[switch]$TempFixture,[switch]$MsiFixture)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$sandbox=Join-Path ([IO.Path]::GetTempPath()) ('wincare-management-'+[Guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path (Join-Path $sandbox 'LSDR/History'),(Join-Path $sandbox 'WinCare') -Force
$env:LOCALAPPDATA=$sandbox
if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    throw 'Use Windows PowerShell 5.1 in STA.'
}
Import-Module (Join-Path $AppRoot 'Desktop/Engine.psm1') -DisableNameChecking
if (-not $EngineRoot) { $EngineRoot=Get-WinCareDefaultEngineRoot }
$fixture=Resolve-WinCareLocalPath -Path $FixtureRoot -Directory
if (@(Get-ChildItem -LiteralPath $fixture -Force).Count) { throw 'Use an empty directory dedicated to this test.' }
$project=Join-Path $fixture 'pytest-project'
$cache=Join-Path $project '.pytest_cache/v/cache'
$null=[IO.Directory]::CreateDirectory($cache)
$candidate=Join-Path $cache 'nodeids'
$second=Join-Path $cache 'lastfailed'
$protected=Join-Path $project 'credentials.env'
[IO.File]::WriteAllText((Join-Path $project 'pytest.ini'),"[pytest]`r`n")
[IO.File]::WriteAllText((Join-Path $project '.pytest_cache/CACHEDIR.TAG'),"Signature: 8a477f597d28d172789f06886806bc55`r`n")
[IO.File]::WriteAllText($candidate,'["test_sample.py::test_example"]')
[IO.File]::WriteAllText($second,'{"test_sample.py::test_example":true}')
[IO.File]::WriteAllText($protected,'synthetic preserved fixture')
$candidateHash=(Get-FileHash -LiteralPath $candidate).Hash
$protectedHash=(Get-FileHash -LiteralPath $protected).Hash
$bytecode=$null
if ($BytecodeFixture) {
    $compiled=Get-Item -LiteralPath (Resolve-WinCareLocalPath -Path $BytecodeFixture)
    if ($compiled.Name -notmatch '^test_fixture\.cpython-3\d{1,2}\.pyc$') { throw 'Use compiled CPython bytecode for test_fixture.py.' }
    $byteFolder=Join-Path $project '__pycache__'
    $null=[IO.Directory]::CreateDirectory($byteFolder)
    $bytecode=Join-Path $byteFolder $compiled.Name
    [IO.File]::Copy($compiled.FullName,$bytecode)
    [IO.File]::WriteAllText((Join-Path $project 'test_fixture.py'),'# Disposable source fixture')
    [IO.File]::WriteAllText((Join-Path $byteFolder 'missing_source.cpython-312.pyc'),'Not compiler output')
    $bytecodeHash=(Get-FileHash -LiteralPath $bytecode).Hash
}

Import-Module (Join-Path $AppRoot 'Desktop/Desktop.psm1') -DisableNameChecking
$window=New-WinCareWindow -EngineRoot $EngineRoot
$nav=$window.FindName('Navigation')
$viewResults=$window.FindName('Results')
$inputBox=$window.FindName('Input')
$otherBox=$window.FindName('Other')
$state=@{Cursor=0;Waiting=$false;Completed=$false;Error=$null;Plan=$null;Recovery=$null;Process=$null;
    ForcedProcess=$null;TaskCreated=$false;StartupCreated=$false;ExtensionApplyStarted=$false;
    ExtensionRestored=$false;FallbackRecovery=$false;RemovedAllocation=$null}
$state.InstallerFixture=$null
$watch=[Diagnostics.Stopwatch]::StartNew()
$budgetSeconds=if ($HostFixtures -and ($MsiFixture -or $TempFixture)) { 600 } else { 420 }
$checked=[Collections.Generic.List[object]]::new()
$progress=Join-Path $fixture 'gui-progress.jsonl'
$go={
    param([string]$Id)
    $nav.SelectedItem=$nav.Items | Where-Object Id -CEQ $Id | Select-Object -First 1
    if (-not $nav.SelectedItem -or $nav.SelectedItem.Id -cne $Id) { throw "Navigation failed for $Id." }
}.GetNewClosure()
$click={
    param([string]$Name='Collect')
    $button=$window.FindName($Name)
    if (-not $button.IsEnabled -or $button.Visibility -ne 'Visible') { throw "Button unavailable: $Name." }
    $button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
}.GetNewClosure()
$row={
    param([string]$Name,[string]$Status)
    $selected=$viewResults.Items | Where-Object {$_.Name -ceq $Name -and (-not $Status -or $_.State -ceq $Status)} | Select-Object -First 1
    if (-not $selected) { throw "Missing result: $Name $Status." }
    $viewResults.SelectedItem=$selected
}.GetNewClosure()
$apply={
    param([string]$Id,[string]$Phrase)
    & $go 'action-apply'
    $inputBox.Text=$Id
    $otherBox.Text=$Phrase
    & $click
}.GetNewClosure()

$steps=[Collections.Generic.List[object]]::new()
$steps.Add(@{Name='Discover the exact generated cache files';Status=$(if($bytecode){'Partial'}else{'Completed'});Before={
    & $go 'cleanup-review'; $inputBox.Text=$project; & $click
};After={
    if (@($viewResults.Items | Where-Object Kind -eq 'Cache artifact').Count -ne (2+[int][bool]$bytecode)) { throw 'Expected exact generated cache candidates.' }
    & $row 'nodeids' 'Review'
}})
$steps.Add(@{Name='Preview without modification';Before={& $click 'PreviewAction'};After={
    $state.Plan=$viewResults.SelectedItem.Raw
    if (-not $state.Plan.PlanId -or (Get-FileHash -LiteralPath $candidate).Hash -ne $candidateHash -or
        $window.FindName('ReportPanel').IsEnabled -or -not $state.Plan.ConfirmWithButton) { throw 'The preview or confidentiality boundary failed.' }
}})
$steps.Add(@{Name='Reject incorrect approval';Status='Blocked';Before={& $apply $state.Plan.PlanId 'APPROVE wrong'};After={
    if (-not (Test-Path -LiteralPath $candidate)) { throw 'Approval refusal changed the fixture.' }
}})
$steps.Add(@{Name='Confirm quarantine without typing and verify exact bytes';Before={
    & $go 'action-preview'
    & $click 'PrepareApproval'
    if ($otherBox.Text -or $otherBox.Visibility -ne 'Collapsed' -or $inputBox.Text -ne $state.Plan.PlanId -or
        -not (Test-Path -LiteralPath $candidate)) { throw 'Confirmation did not preserve the review boundary.' }
    & $click
};After={
    $outcome=$viewResults.SelectedItem.Raw
    $state.Recovery=$outcome.RecoveryId
    $held=Join-Path $cache ".wincare-$($state.Recovery).cache"
    if (-not $outcome.Verified -or $outcome.ReclaimedBytes -ne 0 -or (Test-Path -LiteralPath $candidate) -or
        (Get-FileHash -LiteralPath $held).Hash -ne $candidateHash) {throw 'Quarantine verification failed.'}
}})
if ($bytecode) {
    $steps.Add(@{Name='Reopen cleanup and select real CPython output';Status='Partial';Before={
        & $go 'cleanup-review'; $inputBox.Text=$project; & $click
    };After={
        & $row 'missing_source.cpython-312.pyc' 'Excluded'
        & $row ([IO.Path]::GetFileName($bytecode)) 'Review'
    }})
    $steps.Add(@{Name='Review exact bytecode quarantine';Before={& $click 'PreviewAction'};After={
        if ($viewResults.SelectedItem.Raw.Target.Hash -cne $bytecodeHash) {throw 'Bytecode review selected the wrong file.'}
    }})
    $steps.Add(@{Name='Quarantine CPython bytecode into verified custody';Before={& $click 'PrepareApproval'; & $click};After={
        $outcome=$viewResults.SelectedItem.Raw
        $state.BytecodeHeld=Join-Path $byteFolder ".wincare-$($outcome.RecoveryId).cache"
        $state.BytecodeRecovery=$outcome.RecoveryId
        if (-not $outcome.Verified -or $outcome.ReclaimedBytes -ne 0 -or (Test-Path -LiteralPath $bytecode) -or
            (Get-FileHash -LiteralPath $state.BytecodeHeld).Hash -cne $bytecodeHash) {throw 'Bytecode quarantine verification failed.'}
        [IO.File]::Copy($BytecodeFixture,$bytecode)
    }})
    $steps.Add(@{Name='Reject permanent removal of custody with an alternate stream';Status='Blocked';Before={
        Set-Content -LiteralPath $state.BytecodeHeld -Stream FixtureMarker -Value 'Preserve this stream'
        & $click 'PreviewPurge'
    };After={
        if (-not (Get-Item -LiteralPath $state.BytecodeHeld -Stream FixtureMarker -ErrorAction Stop)) {throw 'The alternate stream was lost.'}
        # The test owns this synthetic marker and removes it to qualify the ordinary file.
        Remove-Item -LiteralPath $state.BytecodeHeld -Stream FixtureMarker
    }})
    $steps.Add(@{Name='Measure allocation before permanent removal from custody';Before={
        & $go 'action-history'; & $click
    };After={
        $viewResults.SelectedItem=$viewResults.Items | Where-Object {$_.Raw.PSObject.Properties['PurgeTarget'] -and $_.Raw.PurgeTarget -eq $state.BytecodeRecovery} | Select-Object -First 1
        if (-not $viewResults.SelectedItem) { throw 'The custody record was missing from history.' }
    }})
    $steps.Add(@{Name='Review exact allocated bytes and require a phrase for permanent removal';Before={& $click 'PreviewPurge'};After={
        $state.Purge=$viewResults.SelectedItem.Raw
        if ($state.Purge.ConfirmWithButton -or $state.Purge.Target.AllocatedBytes -le 0 -or
            $state.Purge.Target.Hash -cne $bytecodeHash -or -not (Test-Path -LiteralPath $state.BytecodeHeld)) {throw 'Removal preview did not bind allocation and exact custody.'}
        & $click 'PrepareApproval'
        if ($otherBox.Visibility -ne 'Visible' -or $otherBox.Text) { throw 'Removal approval was filled automatically.' }
    }})
    $steps.Add(@{Name='Reject simple confirmation for permanent removal';Status='Blocked';Before={
        $otherBox.Text="CONFIRM $($state.Purge.PlanId)"; & $click
    };After={
        if (-not (Test-Path -LiteralPath $state.BytecodeHeld)) { throw 'The wrong approval removed the file.' }
    }})
    $steps.Add(@{Name='Permanently remove exact custody and preserve regenerated bytecode';Before={
        & $apply $state.Purge.PlanId $state.Purge.ApproveText
    };After={
        $outcome=$viewResults.SelectedItem.Raw
        $state.RemovedAllocation=$outcome.RemovedAllocationBytes
        if (-not $outcome.Verified -or $outcome.RemovedAllocationBytes -ne $state.Purge.Target.AllocatedBytes -or
            $null -ne $outcome.ReclaimedBytes -or (Test-Path -LiteralPath $state.BytecodeHeld) -or
            (Get-FileHash -LiteralPath $bytecode).Hash -cne $bytecodeHash) {throw 'Removal, allocation or preservation evidence was incorrect.'}
    }})
    $steps.Add(@{Name='Show completed removal and retire its recovery action';Before={
        & $go 'action-history'; & $click
    };After={
        $entry=$viewResults.Items | Where-Object {$_.Name -eq 'WinCare.Cache.Purge' -and $_.State -eq 'Verified' -and $_.Raw.Reference -eq $state.Purge.PlanId} | Select-Object -First 1
        $quarantine=$viewResults.Items | Where-Object {$_.Raw.Reference -eq $state.BytecodeRecovery -and $_.State -eq 'Verified'} | Select-Object -First 1
        if (-not $entry -or $entry.Raw.RemovedAllocationBytes -ne $state.RemovedAllocation -or -not $quarantine -or $quarantine.Raw.ActionId) {throw 'History did not reconcile completed removal.'}
    }})
}
$steps.Add(@{Name='Reject reused approval';Status='Blocked';Before={ & $apply $state.Plan.PlanId $state.Plan.ApproveText };After={}})
$steps.Add(@{Name='Find recovery in audited history';Before={& $go 'action-history'; & $click};After={
    $hit=$viewResults.Items | Where-Object {$_.Name -eq 'WinCare.Cache.Quarantine' -and $_.State -eq 'Verified' -and $_.Raw.Reference -eq $state.Recovery} | Select-Object -First 1
    if (-not $hit) { throw 'Verified recovery record missing from the audit view.' }
    $viewResults.SelectedItem=$hit
    if ($window.FindName('Evidence').Text -match [regex]::Escape($project)) { throw 'Action audit exposed the private project path.' }
}})
if (-not $Focused) {
    $steps.Add(@{Name='Refuse recovery over a regenerated cache file';Status='Blocked';Before={
        [IO.File]::WriteAllText($candidate,'["fresh_fixture.py::test_recreated"]')
        & $click 'PreviewAction'
    };After={
        if ([IO.File]::ReadAllText($candidate) -notmatch 'test_recreated') {throw 'Recovery overwrote a newer file.'}
        [IO.File]::Move($candidate,(Join-Path $fixture 'regenerated-preserved.json'))
    }})
    $steps.Add(@{Name='Reopen cached recovery record';Before={& $go 'action-history'; & $click};After={
        $historyRow=$viewResults.Items | Where-Object {$_.State -eq 'Verified' -and $_.Raw.Reference -eq $state.Recovery} | Select-Object -First 1
        if (-not $historyRow) {throw 'Cannot re-open the cached recovery record.'}
        $viewResults.SelectedItem=$historyRow
    }})
}
$steps.Add(@{Name='Preview exact recovery';Before={& $click 'PreviewAction'};After={
    $state.Plan=$viewResults.SelectedItem.Raw
    if ($state.Plan.ActionId -cne 'WinCare.Cache.Restore' -or -not $state.Plan.PlanId) {throw 'Recovery preview failed.'}
}})
$steps.Add(@{Name='Restore and verify the original artifact';Before={ & $apply $state.Plan.PlanId $state.Plan.ApproveText };After={
    if (-not $viewResults.SelectedItem.Raw.Verified -or (Get-FileHash -LiteralPath $candidate).Hash -ne $candidateHash -or
        (Get-FileHash -LiteralPath $protected).Hash -ne $protectedHash -or
        (Test-Path -LiteralPath (Join-Path $cache ".wincare-$($state.Recovery).cache"))) {throw 'Restoration or fixture preservation failed.'}
}})
$steps.Add(@{Name='Reject protected process target';Status='Blocked';Before={
    & $go 'action-preview'; $inputBox.Text='WinCare.Process.Terminate'; $otherBox.Text='4|2026-01-01T00:00:00Z'; & $click
};After={
    if ($window.FindName('PrepareApproval').Visibility -eq 'Visible') {throw 'Protected process was eligible for approval.'}
}})
if (-not $Focused) {
    $steps.Add(@{Name='Capture a review before target changes';Before={
        & $go 'action-preview'; $inputBox.Text='WinCare.Cache.Quarantine'; $otherBox.Text=$second; & $click
    };After={
        $state.Plan=$viewResults.SelectedItem.Raw
        [IO.File]::WriteAllText($second,'{"test_new.py::test_modified":true}')
    }})
    $steps.Add(@{Name='Reject stale target and preserve edited file';Status='Failed';Before={& $apply $state.Plan.PlanId $state.Plan.ApproveText};After={
        if (-not (Test-Path -LiteralPath $second) -or [IO.File]::ReadAllText($second) -notmatch 'test_modified') {throw 'Stale target handling affected edited data.'}
    }})
    $steps.Add(@{Name='Reject path outside the exact cache allowlist';Status='Blocked';Before={
        & $go 'action-preview'; $inputBox.Text='WinCare.Cache.Quarantine'; $otherBox.Text=$protected; & $click
    };After={if ((Get-FileHash -LiteralPath $protected).Hash -ne $protectedHash) {throw 'Excluded fixture changed.'}}})
    $steps.Add(@{Name='Reject a reparse-point workspace';Status='Unavailable';Before={
        $alias=Join-Path $fixture 'aliased-project'
        $null=New-Item -ItemType Junction -Path $alias -Target $project
        & $go 'cleanup-review'; $inputBox.Text=$alias; & $click
    };After={if ((Get-FileHash -LiteralPath $candidate).Hash -ne $candidateHash) {throw 'Reparse refusal changed the source.'}}})
    $steps.Add(@{Name='Read current Explorer preferences';Before={& $go 'windows-settings'; & $click};After={& $row 'Show hidden files'}})
    $steps.Add(@{Name='Review a fixed Windows preference without applying it';Before={& $click 'PreviewAction'};After={
        if ($viewResults.SelectedItem.State -ne 'Ready for review' -or -not $viewResults.SelectedItem.Raw.PlanId) {throw 'The fixed preference did not produce a review.'}
    }})
    $steps.Add(@{Name='Read protected and eligible maintenance definitions';Before={& $go maintenance; & $click};After={
        $restricted=@($viewResults.Items | Where-Object {$_.Id -eq 'LSDR.REM.ClearWindowsUpdateDownloadCache'})
        if ($restricted.Count -eq 1 -and $restricted[0].State -ne 'Restricted') {throw 'Windows Update cache was offered for execution.'}
        $selected=$viewResults.Items | Where-Object {$_.Id -eq 'LSDR.REM.RepairSystemFiles'} | Select-Object -First 1
        if (-not $selected) {throw 'Missing system-file remediation definition.'}
        $viewResults.SelectedItem=$selected
    }})
    $steps.Add(@{Name='Preview through the LSDR remediation engine';Before={& $click 'PreviewAction'};After={
        if ($viewResults.SelectedItem.State -ne 'Preview only' -or $viewResults.SelectedItem.Raw.EnginePreview.executionStatus -ne 'Previewed') {
            throw 'The LSDR preview did not return the shared contract.'
        }
    }})
}
if ($HostOnly) { $steps.Clear() }

if ($IncludeProcessFixture -or $HostFixtures) {
    $processFixture=Join-Path $fixture 'WinCareProcessFixture.exe'
    Add-Type -Language CSharp -OutputType WindowsApplication -OutputAssembly $processFixture -ReferencedAssemblies 'System.Windows.Forms' -TypeDefinition @'
using System;
using System.Windows.Forms;
public static class WinCareProcessFixture {
    [STAThread]
    public static void Main(string[] args) {
        if (args.Length == 1 && args[0] == "--exit") return;
        Application.Run(new Form { Text = "WinCare disposable process fixture", Width = 380, Height = 150 });
    }
}
'@
}
if ($IncludeProcessFixture) {
    $steps.Add(@{Name='Find a disposable graphical application through the actual shared process inventory';Statuses=@('Completed','Partial');Before={
        $state.Process=Start-Process -FilePath $processFixture -PassThru
        if (-not $state.Process.WaitForInputIdle(8000)) { throw 'The task-owned test application did not start.' }
        & $go 'inventory'; $window.Tag.Options.Source.SelectedItem='Processes'; & $click
    };After={
        $processRow=$viewResults.Items | Where-Object {$_.Kind -eq 'Process' -and $_.Raw.ProcessId -eq $state.Process.Id} | Select-Object -First 1
        if (-not $processRow) { throw 'The process collector did not report the test application.' }
        $viewResults.SelectedItem=$processRow
    }})
    $steps.Add(@{Name='Preview graceful closure of the exact current-user application';Before={& $click 'PreviewAction'};After={
        $state.Close=$viewResults.SelectedItem.Raw
        if ($state.Close.ActionId -cne 'WinCare.Process.Close' -or $state.Close.Target.ProcessId -ne $state.Process.Id -or
            $state.Close.ConfirmWithButton -or $state.Process.HasExited) {throw 'Application review was incomplete.'}
        & $click 'PrepareApproval'
    }})
    $steps.Add(@{Name='Reject a close request without precise approval';Status='Blocked';Before={& $click};After={
        if ($state.Process.HasExited) {throw 'The application exited without approval.'}
    }})
    $steps.Add(@{Name='Send a real window close request and verify the same process exited';Before={
        & $apply $state.Close.PlanId $state.Close.ApproveText
    };After={
        $row=$viewResults.SelectedItem.Raw
        if (-not $row.Verified -or -not $row.CloseRequested -or -not $state.Process.HasExited) {throw 'Graceful closure was not verified.'}
    }})
    $steps.Add(@{Name='Reject a stale observation of the application that exited';Status='Blocked';Before={
        & $go 'action-preview'; $inputBox.Text='WinCare.Process.Close'; $otherBox.Text="$($state.Close.Target.ProcessId)|$($state.Close.Target.CreationUtc)"; & $click
    };After={
        if ($window.FindName('PrepareApproval').Visibility -eq 'Visible') {throw 'The stale application was offered for execution.'}
    }})
}

if ($HostFixtures) {
    $fixtureId=[guid]::NewGuid().ToString('N')
    $startupName="WinCare-StartupFixture-$fixtureId"
    $taskName="WinCare-TaskFixture-$fixtureId"
    $startupKey='Software\Microsoft\Windows\CurrentVersion\Run'
    $startupCommand='"'+$processFixture+'" --exit'
    $readStartup={
        $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($startupKey,$false)
        try {
            if ($key -and $startupName -cin $key.GetValueNames()) {
                [pscustomobject]@{Value=$key.GetValue($startupName);Kind=$key.GetValueKind($startupName)}
            }
        } finally { if($key){$key.Dispose()} }
    }.GetNewClosure()
    $selectHistory={
        param([string]$Reference)
        $viewResults.SelectedItem=$viewResults.Items | Where-Object {
            $_.State -eq 'Verified' -and $_.Raw.Reference -ceq $Reference
        } | Select-Object -First 1
        if (-not $viewResults.SelectedItem) { throw 'The audited result was not displayed.' }
    }.GetNewClosure()
    $steps.Add(@{Name='Find the task-owned current-user startup registration';Before={
        $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($startupKey,$true)
        try {
            if (-not $key -or $startupName -in $key.GetValueNames()) {throw 'Cannot create the unique startup fixture.'}
            $key.SetValue($startupName,$startupCommand,[Microsoft.Win32.RegistryValueKind]::ExpandString)
            $state.StartupCreated=$true
        } finally {if($key){$key.Dispose()}}
        & $go 'startup-items'; & $click
    };After={
        & $row $startupName 'Verified local executable'
    }})
    $steps.Add(@{Name='Review startup disablement without exposing its command';Before={& $click 'PreviewAction'};After={
        $state.StartupPlan=$viewResults.SelectedItem.Raw
        if ($state.StartupPlan.Target.PSObject.Properties['PrivateCommand'] -or
            $window.FindName('Evidence').Text -match '\-\-exit' -or -not $state.StartupPlan.PlanId -or
            (& $readStartup).Value -cne $startupCommand) { throw 'Startup review failed or exposed arguments.' }
    }})
    $steps.Add(@{Name='Disable exactly one startup registration after approval';Before={
        & $apply $state.StartupPlan.PlanId $state.StartupPlan.ApproveText
    };After={
        $state.StartupRecovery=$viewResults.SelectedItem.Raw.RecoveryId
        if ((& $readStartup) -or -not $state.StartupRecovery) { throw 'Startup disablement was not verified.' }
    }})
    $steps.Add(@{Name='Open the audited startup recovery';Before={& $go 'action-history'; & $click};After={
        & $selectHistory $state.StartupRecovery
    }})
    $steps.Add(@{Name='Refuse startup recovery over a replacement value';Status='Blocked';Before={
        $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($startupKey,$true)
        try { $key.SetValue($startupName,$startupCommand,[Microsoft.Win32.RegistryValueKind]::String) } finally { $key.Dispose() }
        & $click 'PreviewAction'
    };After={
        if ((& $readStartup).Kind -ne 'String') { throw 'The replacement startup registration was overwritten.' }
        $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($startupKey,$true)
        try { $key.DeleteValue($startupName) } finally { $key.Dispose() }
    }})
    $steps.Add(@{Name='Reopen the original protected startup recovery';Before={& $go 'action-history'; & $click};After={
        & $selectHistory $state.StartupRecovery
    }})
    $steps.Add(@{Name='Review startup restoration';Before={& $click 'PreviewAction'};After={
        $state.StartupRestore=$viewResults.SelectedItem.Raw
        if ($state.StartupRestore.ActionId -cne 'WinCare.Startup.Restore' -or (& $readStartup)) { throw 'Invalid restoration review.' }
    }})
    $steps.Add(@{Name='Restore the precise startup command and original value type';Before={
        & $apply $state.StartupRestore.PlanId $state.StartupRestore.ApproveText
    };After={
        $actual=& $readStartup
        if ($actual.Value -cne $startupCommand -or $actual.Kind -ne 'ExpandString') { throw 'The registry value or type did not match.' }
    }})
    $steps.Add(@{Name='Discover one trigger-free current-user scheduled task';Before={
        $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
        try {$principal=New-ScheduledTaskPrincipal -UserId $identity.Name -LogonType Interactive -RunLevel Limited} finally {$identity.Dispose()}
        $action=New-ScheduledTaskAction -Execute $processFixture -Argument '--exit'
        $null=Register-ScheduledTask -TaskPath '\' -TaskName $taskName -Action $action -Principal $principal -Description $fixtureId
        $state.TaskCreated=$true
        & $go 'scheduled-tasks'; & $click
    };After={& $row $taskName 'Ready'}})
    $steps.Add(@{Name='Review the exact scheduled task and proposed state';Before={& $click 'PreviewAction'};After={
        $state.TaskPlan=$viewResults.SelectedItem.Raw
        if ($state.TaskPlan.Target.Path -cne "\$taskName" -or -not $state.TaskPlan.Target.Enabled -or
            $state.TaskPlan.Target.ProposedEnabled) { throw 'The scheduled task review did not bind the proposed change.' }
    }})
    $steps.Add(@{Name='Disable the exact scheduled task';Before={
        & $apply $state.TaskPlan.PlanId $state.TaskPlan.ApproveText
    };After={
        if ((Get-ScheduledTask -TaskPath '\' -TaskName $taskName).Settings.Enabled) { throw 'The task was not disabled.' }
        $state.TaskRecovery=$viewResults.SelectedItem.Raw.RecoveryId
    }})
    $steps.Add(@{Name='Find the audited scheduled task recovery';Before={& $go 'action-history'; & $click};After={
        & $selectHistory $state.TaskRecovery
    }})
    $steps.Add(@{Name='Review restoration of the prior scheduled task state';Before={& $click 'PreviewAction'};After={
        $state.TaskRestore=$viewResults.SelectedItem.Raw
        if ($state.TaskRestore.ActionId -cne 'WinCare.Task.Restore' -or -not $state.TaskRestore.Target.ProposedEnabled) {throw 'Task recovery did not bind the original state.'}
    }})
    $steps.Add(@{Name='Re-enable the exact scheduled task through recovery';Before={
        & $apply $state.TaskRestore.PlanId $state.TaskRestore.ApproveText
    };After={
        if (-not (Get-ScheduledTask -TaskPath '\' -TaskName $taskName).Settings.Enabled) { throw 'The task was not restored.' }
    }})
    $steps.Add(@{Name='Reject a task wildcard before a review can mutate multiple tasks';Status='Blocked';Before={
        & $go 'action-preview'; $inputBox.Text='WinCare.Task.Toggle'; $otherBox.Text='\WinCare-*'; & $click
    };After={}})
    $steps.Add(@{Name='Find the exact test application in the shared inventory';Statuses=@('Completed','Partial');Before={
        $state.ForcedProcess=Start-Process -FilePath $processFixture -PassThru
        if (-not $state.ForcedProcess.WaitForInputIdle(8000)) { throw 'The task application did not start.' }
        & $go 'inventory'; $window.Tag.Options.Source.SelectedItem='Processes'; & $click
    };After={
        $viewResults.SelectedItem=$viewResults.Items | Where-Object {$_.Kind -eq 'Process' -and $_.Raw.ProcessId -eq $state.ForcedProcess.Id} | Select-Object -First 1
        if (-not $viewResults.SelectedItem) { throw 'The fixture process was missing from inventory.' }
    }})
    $steps.Add(@{Name='Review explicit termination of the exact disposable application';Before={& $click 'PreviewTerminate'};After={
        $state.Terminate=$viewResults.SelectedItem.Raw
        if ($state.Terminate.ActionId -cne 'WinCare.Process.Terminate' -or $state.Terminate.Target.ProcessId -ne $state.ForcedProcess.Id -or
            $state.Terminate.ConfirmWithButton -or $state.ForcedProcess.HasExited) { throw 'The termination review was unsafe.' }
        & $click 'PrepareApproval'
    }})
    $steps.Add(@{Name='Reject termination without exact authorization';Status='Blocked';Before={& $click};After={
        if ($state.ForcedProcess.HasExited) { throw 'The fixture exited without authorization.' }
    }})
    $steps.Add(@{Name='Terminate the approved test process and verify its exit';Before={
        & $apply $state.Terminate.PlanId $state.Terminate.ApproveText
    };After={
        if (-not $state.ForcedProcess.HasExited -or -not $viewResults.SelectedItem.Raw.Verified) { throw 'The test process exit was not verified.' }
    }})
}

if ($VerifyFileExtensions) {
    $extensionKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
    $steps.Add(@{Name='Confirm the explicitly approved original Explorer value';Before={& $go 'windows-settings'; & $click};After={
        & $row 'Show file extensions'
        if ($viewResults.SelectedItem.Raw.CurrentValue -ne 0) { throw 'The approved original value must be 0.' }
    }})
    $steps.Add(@{Name='Preview the approved change from HideFileExt 0 to 1';Before={& $click 'PreviewAction'};After={
        $plan=$viewResults.SelectedItem.Raw
        if ($plan.ActionId -cne 'WinCare.Settings.Extensions' -or $plan.Target.CurrentValue -ne 0 -or $plan.Target.ProposedValue -ne 1) {
            throw 'The proposed change was outside owner approval.'
        }
    }})
    $steps.Add(@{Name='Apply the approved setting once and verify it';Before={
        $state.ExtensionApplyStarted=$true
        & $click 'PrepareApproval'; & $click
    };After={
        if ((Get-ItemPropertyValue -LiteralPath $extensionKey -Name HideFileExt) -ne 1) { throw 'The exact setting did not change to 1.' }
    }})
    $steps.Add(@{Name='Review immediate restoration of HideFileExt to 0';Before={& $click 'PreviewAction'};After={
        $plan=$viewResults.SelectedItem.Raw
        if ($plan.ActionId -cne 'WinCare.Settings.RestoreExtensions' -or $plan.Target.CurrentValue -ne 1 -or $plan.Target.ProposedValue -ne 0) {
            throw 'The recovery review did not match the approved original setting.'
        }
    }})
    $steps.Add(@{Name='Restore and independently verify the original Explorer preference';Before={
        & $click 'PrepareApproval'; & $click
    };After={
        if ((Get-ItemPropertyValue -LiteralPath $extensionKey -Name HideFileExt) -ne 0) { throw 'The original setting was not restored.' }
        $state.ExtensionRestored=$true
    }})
}

if ($TempFixture) {
    $tempRoot=Resolve-WinCareLocalPath -Path (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Temp') -Directory
    $testId=[guid]::NewGuid().ToString('N')
    $expiredTemp=Join-Path $tempRoot "WinCare-Expired-$testId.tmp"
    $freshTemp=Join-Path $tempRoot "WinCare-Fresh-$testId.tmp"
    $steps.Add(@{Name='Open the temporary file view and select only the expired fixture';Statuses=@('Completed','Partial');Before={
        foreach($file in @($expiredTemp,$freshTemp)) {
            $stream=[IO.File]::Open($file,[IO.FileMode]::CreateNew)
            try {$stream.WriteByte(65);$stream.SetLength(32768)} finally {$stream.Dispose()}
        }
        [IO.File]::SetLastWriteTimeUtc($expiredTemp,[datetime]::UtcNow.AddDays(-3))
        & $go 'temporary-files'; & $click
    };After={& $row ([IO.Path]::GetFileName($expiredTemp)) 'Review'}})
    $steps.Add(@{Name='Preview exact temporary cleanup with an allocated byte count';Before={& $click 'PreviewAction'};After={
        $state.TempPlan=$viewResults.SelectedItem.Raw
        if ($state.TempPlan.Target.Path -cne $expiredTemp -or $state.TempPlan.Target.AllocatedBytes -le 0 -or
            -not (Test-Path -LiteralPath $expiredTemp)) { throw 'The cleanup preview did not preserve or bind the file.' }
    }})
    $steps.Add(@{Name='Reject temporary cleanup without its exact approval';Status='Blocked';Before={
        & $apply $state.TempPlan.PlanId 'APPROVE wrong'
    };After={if (-not (Test-Path -LiteralPath $expiredTemp)) { throw 'The unapproved file was removed.' }}})
    $steps.Add(@{Name='Execute the pinned LSDR temp cleanup on the exact approved fixture';Before={
        & $apply $state.TempPlan.PlanId $state.TempPlan.ApproveText
    };After={
        $outcome=$viewResults.SelectedItem.Raw
        if (-not $outcome.Verified -or $outcome.RemovedAllocationBytes -ne $state.TempPlan.Target.AllocatedBytes -or
            (Test-Path -LiteralPath $expiredTemp) -or ([IO.FileInfo]::new($freshTemp)).Length -ne 32768 -or
            $outcome.Detail -notlike 'LSDR removed*') { throw 'LSDR did not verify the exact isolated deletion.' }
        $state.TempAllocation=$outcome.RemovedAllocationBytes
    }})
    $steps.Add(@{Name='Reject cleanup of a recently generated temporary file';Status='Blocked';Before={
        & $go 'action-preview'; $inputBox.Text='WinCare.Temp.Clean'; $otherBox.Text=$freshTemp; & $click
    };After={if(-not (Test-Path -LiteralPath $freshTemp)){throw 'The fresh temporary file was lost.'}}})
    $steps.Add(@{Name='Verify the LSDR and shell audit outcomes in the unified history';Before={& $go 'action-history'; & $click};After={
        $related=@($viewResults.Items | Where-Object {$_.Raw.Reference -eq $state.TempPlan.PlanId})
        if (-not ($related | Where-Object {$_.Name -eq 'Remediation:LSDR.REM.ClearSafeTempFiles' -and $_.State -eq 'Completed'}) -or
            -not ($related | Where-Object {$_.Name -eq 'WinCare.Temp.Clean' -and $_.State -eq 'Verified'})) {
            throw 'The independent engine and shell audit entries were not found.'
        }
    }})
}

if ($MsiFixture) {
    $installer=Join-Path ([Environment]::SystemDirectory) 'msiexec.exe'
    $stageInstaller={
        param([object]$PackageFixture)
        $arguments='/i "{0}" ALLUSERS=2 MSIINSTALLPERUSER=1 /qn /norestart /l*v "{1}"' -f $PackageFixture.Path,(Join-Path $fixture 'msi-install.log')
        $process=Start-Process -FilePath $installer -ArgumentList $arguments -PassThru -WindowStyle Hidden
        try {
            if (-not $process.WaitForExit(30000) -or $process.ExitCode -ne 0 -or
                (Get-ItemPropertyValue -LiteralPath $PackageFixture.RegistryPath -Name Marker) -cne $PackageFixture.Marker) {
                throw 'The disposable current-user application was not installed.'
            }
        } finally { $process.Dispose() }
    }.GetNewClosure()
    $steps.Add(@{Name='Find the disposable current-user application in the unified GUI';Statuses=@('Completed','Partial');Before={
        $state.InstallerFixture=& (Join-Path $PSScriptRoot 'New-WinCareMsiFixture.ps1') -FixtureRoot $fixture
        & $stageInstaller $state.InstallerFixture
        & $go 'applications'; & $click
    };After={
        & $row $state.InstallerFixture.Name 'Current user'
        if ($viewResults.SelectedItem.Raw.ActionTarget -cne $state.InstallerFixture.ProductCode) { throw 'The wrong MSI product was selected.' }
    }})
    $steps.Add(@{Name='Review the exact local Windows Installer product';Before={& $click 'PreviewAction'};After={
        $state.MsiPlan=$viewResults.SelectedItem.Raw
        if ($state.MsiPlan.ActionId -cne 'WinCare.App.RemoveMsi' -or $state.MsiPlan.Target.ProductCode -cne $state.InstallerFixture.ProductCode -or
            -not (Test-Path -LiteralPath $state.InstallerFixture.RegistryPath)) { throw 'Uninstall preview was incomplete.' }
    }})
    $steps.Add(@{Name='Reject Windows Installer removal before exact approval';Status='Blocked';Before={
        & $apply $state.MsiPlan.PlanId 'APPROVE wrong'
    };After={if (-not (Test-Path -LiteralPath $state.InstallerFixture.RegistryPath)) { throw 'MSI was removed without approval.' }}})
    $steps.Add(@{Name='Uninstall the approved MSI and verify its absence';Before={
        & $apply $state.MsiPlan.PlanId $state.MsiPlan.ApproveText
    };After={
        if (-not $viewResults.SelectedItem.Raw.Verified -or (Test-Path -LiteralPath $state.InstallerFixture.RegistryPath)) {
            throw 'Exact MSI uninstall was not verified.'
        }
    }})
    $steps.Add(@{Name='Reject a stale reference to the removed MSI';Status='Blocked';Before={
        & $go 'action-preview'; $inputBox.Text='WinCare.App.RemoveMsi'; $otherBox.Text=$state.InstallerFixture.ProductCode; & $click
    };After={}})
    $steps.Add(@{Name='Verify the original MSI can reinstall the fixture';Statuses=@('Completed','Partial');Before={
        & $stageInstaller $state.InstallerFixture
        & $go 'applications'; & $click
    };After={& $row $state.InstallerFixture.Name 'Current user'}})
}

$timer=[Windows.Threading.DispatcherTimer]::new()
$timer.Interval=[timespan]::FromMilliseconds(100)
$window.Add_ContentRendered({ $timer.Start() }.GetNewClosure())
$timer.Add_Tick({
    try {
        if ($watch.Elapsed.TotalSeconds -gt $budgetSeconds) {throw 'Management desktop workflow exceeded its time budget.'}
        if ($state.Cursor -ge $steps.Count) {
            $state.Completed=$true;$timer.Stop();$window.Close();return
        }
        $step=$steps[$state.Cursor]
        if (-not $state.Waiting) {
            & $step.Before
            if (-not $window.Tag.Active) {throw "Request did not start: $($step.Name)."}
            $state.Waiting=$true
            return
        }
        if ($window.Tag.Active) {return}
        $expected=if($step.ContainsKey('Status')){$step.Status}elseif($step.ContainsKey('Statuses')){$step.Statuses}else{'Completed'}
        $observed=$window.Tag.Last
        if ($observed.status -notin $expected) {
            $detail=if ($viewResults.Items.Count) {$viewResults.Items[0].Detail} else {$observed.message}
            throw "$($step.Name) returned $($observed.status). $detail"
        }
        & $step.After
        $proof=[pscustomobject]@{Step=$step.Name;Status=$observed.status;ElapsedMs=$observed.elapsedMs}
        $checked.Add($proof)
        [IO.File]::AppendAllText($progress,($proof | ConvertTo-Json -Compress)+[Environment]::NewLine)
        $state.Cursor++
        $state.Waiting=$false
    } catch {
        $state.Error=$_.Exception.Message
        $timer.Stop()
        $window.Close()
    }
}.GetNewClosure())
try { $null=$window.ShowDialog() }
finally {
    if ($state.ExtensionApplyStarted -and -not $state.ExtensionRestored) {
        $actual=Get-ItemPropertyValue -LiteralPath $extensionKey -Name HideFileExt
        if ($actual -eq 1) {
            Set-ItemProperty -LiteralPath $extensionKey -Name HideFileExt -Value 0
            $state.FallbackRecovery=$true
        }
        if ((Get-ItemPropertyValue -LiteralPath $extensionKey -Name HideFileExt) -ne 0) {
            $state.Error='The approved original Explorer value could not be restored.'
            $state.Completed=$false
        }
    }
    foreach($process in @($state.Process,$state.ForcedProcess) | Where-Object {$_}) {
        if (-not $process.HasExited) { $null=$process.CloseMainWindow(); $null=$process.WaitForExit(1000) }
        $process.Dispose()
    }
    if ($state.TaskCreated) {
        $task=Get-ScheduledTask -TaskPath '\' -TaskName $taskName -ErrorAction SilentlyContinue
        if ($task -and $task.Description -ceq $fixtureId) { Unregister-ScheduledTask -InputObject $task -Confirm:$false }
        if (Get-ScheduledTask -TaskPath '\' -TaskName $taskName -ErrorAction SilentlyContinue) { throw 'The owned task fixture was not removed.' }
    }
    if ($state.StartupCreated -and (& $readStartup)) {
        if ((& $readStartup).Value -cne $startupCommand) { throw 'An unrecognized startup value occupied the fixture name.' }
        $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($startupKey,$true)
        try { $key.DeleteValue($startupName) } finally { $key.Dispose() }
        if (& $readStartup) { throw 'The owned startup fixture was not removed.' }
    }
    if ($TempFixture) {
        foreach($file in @($expiredTemp,$freshTemp)) {
            if (Test-Path -LiteralPath $file -PathType Leaf) { [IO.File]::Delete((Resolve-WinCareLocalPath -Path $file)) }
        }
    }
    if ($state.InstallerFixture -and (Test-Path -LiteralPath $state.InstallerFixture.RegistryPath)) {
        $arguments='/x {0} /qn /norestart /l*v "{1}"' -f $state.InstallerFixture.ProductCode,(Join-Path $fixture 'msi-cleanup.log')
        $process=Start-Process -FilePath $installer -ArgumentList $arguments -PassThru -WindowStyle Hidden
        try {
            if (-not $process.WaitForExit(30000) -or $process.ExitCode -ne 0 -or
                (Test-Path -LiteralPath $state.InstallerFixture.RegistryPath)) { throw 'The disposable MSI could not be removed after testing.' }
        } finally { $process.Dispose() }
    }
}
[pscustomobject]@{Passed=$state.Completed;Error=$state.Error;Steps=$checked.ToArray();Policy=(Get-ExecutionPolicy).ToString();
    RemovedAllocationBytes=$state.RemovedAllocation;ExtensionRestored=$state.ExtensionRestored;FallbackRecovery=$state.FallbackRecovery;
    TempRemovedAllocationBytes=$state['TempAllocation'];
    ElapsedMs=$watch.ElapsedMilliseconds} | ConvertTo-Json -Depth 5
if (-not $state.Completed) { exit 1 }
