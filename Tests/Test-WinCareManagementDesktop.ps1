#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AppRoot,[Parameter(Mandatory)][string]$FixtureRoot,[string]$EngineRoot,
    [string]$BytecodeFixture,[switch]$IncludeProcessFixture,[switch]$Focused)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    throw 'Use Windows PowerShell 5.1 in STA.'
}
if (-not $EngineRoot) { $EngineRoot=Join-Path $AppRoot 'Engine/LSDR' }
Import-Module (Join-Path $AppRoot 'Integration/Engine.psm1') -DisableNameChecking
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

Import-Module (Join-Path $AppRoot 'Integration/Desktop.psm1') -DisableNameChecking
$window=New-WinCareWindow -EngineRoot $EngineRoot
$nav=$window.FindName('Navigation')
$viewResults=$window.FindName('Results')
$inputBox=$window.FindName('Input')
$otherBox=$window.FindName('Other')
$state=@{Cursor=0;Waiting=$false;Completed=$false;Error=$null;Plan=$null;Recovery=$null;Process=$null}
$watch=[Diagnostics.Stopwatch]::StartNew()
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
        & $go 'action-history'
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
    $steps.Add(@{Name='Read current Explorer preferences';Before={& $go 'windows-settings'; & $click};After={& $row 'Show file extensions'}})
    $steps.Add(@{Name='Preview a Windows preference with no execution path';Before={& $click 'PreviewAction'};After={
        if ($viewResults.SelectedItem.State -ne 'Preview only' -or $viewResults.SelectedItem.Raw.PlanId) {throw 'Unqualified preference can be applied.'}
    }})
    $steps.Add(@{Name='Read protected and eligible maintenance definitions';Before={& $go maintenance; & $click};After={
        $restricted=@($viewResults.Items | Where-Object {$_.Id -eq 'LSDR.REM.ClearWindowsUpdateDownloadCache'})
        if ($restricted.Count -eq 1 -and $restricted[0].State -ne 'Restricted') {throw 'Windows Update cache was offered for execution.'}
        $selected=$viewResults.Items | Where-Object {$_.Id -eq 'LSDR.REM.ClearDnsCache'} | Select-Object -First 1
        if (-not $selected) {throw 'Missing DNS remediation definition.'}
        $viewResults.SelectedItem=$selected
    }})
    $steps.Add(@{Name='Preview through the LSDR remediation engine';Before={& $click 'PreviewAction'};After={
        if ($viewResults.SelectedItem.State -ne 'Preview only' -or $viewResults.SelectedItem.Raw.EnginePreview.executionStatus -ne 'Previewed') {
            throw 'The LSDR preview did not return the shared contract.'
        }
    }})
}

if ($IncludeProcessFixture) {
    $processFixture=Join-Path $fixture 'WinCareProcessFixture.exe'
    Add-Type -Language CSharp -OutputType WindowsApplication -OutputAssembly $processFixture -ReferencedAssemblies 'System.Windows.Forms' -TypeDefinition @'
using System;
using System.Windows.Forms;
public static class WinCareProcessFixture {
    [STAThread]
    public static void Main() {
        Application.Run(new Form { Text = "WinCare disposable process fixture", Width = 380, Height = 150 });
    }
}
'@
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

$timer=[Windows.Threading.DispatcherTimer]::new()
$timer.Interval=[timespan]::FromMilliseconds(100)
$window.Add_ContentRendered({ $timer.Start() }.GetNewClosure())
$timer.Add_Tick({
    try {
        if ($watch.Elapsed.TotalSeconds -gt 420) {throw 'Management desktop workflow exceeded its time budget.'}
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
    if ($state.Process) {
        if (-not $state.Process.HasExited) { $null=$state.Process.CloseMainWindow(); $null=$state.Process.WaitForExit(1000) }
        $state.Process.Dispose()
    }
}
[pscustomobject]@{Passed=$state.Completed;Error=$state.Error;Steps=$checked.ToArray();Policy=(Get-ExecutionPolicy).ToString();
    RemovedAllocationBytes=$state.RemovedAllocation;ElapsedMs=$watch.ElapsedMilliseconds} | ConvertTo-Json -Depth 5
if (-not $state.Completed) { exit 1 }
