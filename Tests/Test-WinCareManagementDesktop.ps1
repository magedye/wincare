#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AppRoot,[Parameter(Mandatory)][string]$FixtureRoot,[string]$EngineRoot,[switch]$Focused)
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

Import-Module (Join-Path $AppRoot 'Integration/Desktop.psm1') -DisableNameChecking
$window=New-WinCareWindow -EngineRoot $EngineRoot
$nav=$window.FindName('Navigation')
$viewResults=$window.FindName('Results')
$inputBox=$window.FindName('Input')
$otherBox=$window.FindName('Other')
$state=@{Cursor=0;Waiting=$false;Completed=$false;Error=$null;Plan=$null;Recovery=$null}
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
$steps.Add(@{Name='Discover two eligible cache files';Before={
    & $go 'cleanup-review'; $inputBox.Text=$project; & $click
};After={
    if (@($viewResults.Items | Where-Object Kind -eq 'Cache artifact').Count -ne 2) { throw 'Expected two exact cache candidates.' }
    & $row 'nodeids' 'Review'
}})
$steps.Add(@{Name='Preview without modification';Before={& $click 'PreviewAction'};After={
    $state.Plan=$viewResults.SelectedItem.Raw
    if (-not $state.Plan.PlanId -or (Get-FileHash -LiteralPath $candidate).Hash -ne $candidateHash -or
        $window.FindName('ReportPanel').IsEnabled) { throw 'The preview or confidentiality boundary failed.' }
    & $click 'PrepareApproval'
    if ($otherBox.Text -or $inputBox.Text -ne $state.Plan.PlanId) { throw 'Approval was filled without the operator.' }
}})
$steps.Add(@{Name='Reject incorrect approval';Status='Blocked';Before={$otherBox.Text='APPROVE wrong'; & $click};After={
    if (-not (Test-Path -LiteralPath $candidate)) { throw 'Approval refusal changed the fixture.' }
}})
$steps.Add(@{Name='Quarantine and verify exact bytes';Before={ & $apply $state.Plan.PlanId $state.Plan.ApproveText };After={
    $outcome=$viewResults.SelectedItem.Raw
    $state.Recovery=$outcome.RecoveryId
    $held=Join-Path $cache ".wincare-$($state.Recovery).cache"
    if (-not $outcome.Verified -or $outcome.ReclaimedBytes -ne 0 -or (Test-Path -LiteralPath $candidate) -or
        (Get-FileHash -LiteralPath $held).Hash -ne $candidateHash) {throw 'Quarantine verification failed.'}
}})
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

$timer=[Windows.Threading.DispatcherTimer]::new()
$timer.Interval=[timespan]::FromMilliseconds(100)
$window.Add_ContentRendered({ $timer.Start() }.GetNewClosure())
$timer.Add_Tick({
    try {
        if ($watch.Elapsed.TotalSeconds -gt 400) {throw 'Management desktop workflow exceeded its time budget.'}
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
        $expected=if($step.ContainsKey('Status')){$step.Status}else{'Completed'}
        $observed=$window.Tag.Last
        if ($observed.status -ne $expected) {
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
$null=$window.ShowDialog()
[pscustomobject]@{Passed=$state.Completed;Error=$state.Error;Steps=$checked.ToArray();Policy=(Get-ExecutionPolicy).ToString();ElapsedMs=$watch.ElapsedMilliseconds} | ConvertTo-Json -Depth 5
if (-not $state.Completed) { exit 1 }
