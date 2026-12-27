#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$AppRoot,
    [Parameter(Mandatory)][string]$FixtureRoot,
    [string]$EngineRoot,
    [switch]$Focused
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$sandbox=Join-Path ([IO.Path]::GetTempPath()) ('wincare-unified-'+[Guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path (Join-Path $sandbox 'LSDR/History'),(Join-Path $sandbox 'WinCare') -Force
$env:LOCALAPPDATA=$sandbox
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') { throw 'Use Windows PowerShell 5.1 in STA.' }
if (-not $EngineRoot) {
    Import-Module (Join-Path $AppRoot 'Desktop/Engine.psm1') -DisableNameChecking
    $EngineRoot=Get-WinCareDefaultEngineRoot
}
$fixture=(Resolve-Path -LiteralPath $FixtureRoot).ProviderPath
$project=Join-Path $fixture 'sample-project'
$exports=Join-Path $fixture 'exports'
$csv=Join-Path $fixture 'srum.csv'
$script=Join-Path $fixture 'never-run.ps1'
$sentinel=Join-Path $fixture 'executed.txt'
$null=New-Item -ItemType Directory -Path $project,$exports,(Join-Path $project '.pytest_cache')
[IO.File]::WriteAllText((Join-Path $project 'package.json'),'{"dependencies":{"sample-dep":"1.2.3"}}')
[IO.File]::WriteAllText((Join-Path $project 'requirements.txt'),"sample-python==1.2.3`r`npackage @ https://example.invalid/secret-fixture")
[IO.File]::WriteAllBytes((Join-Path $project '.pytest_cache/fixture'),[byte[]](1,2,3))
@('Timestamp,App,BytesSent,BytesReceived','2026-01-01T01:00:00Z,UnifiedUiFixture,123,456') | Set-Content -LiteralPath $csv -Encoding UTF8
[IO.File]::WriteAllText($script,"Set-Content -LiteralPath '$sentinel' -Value ran")

Import-Module (Join-Path $AppRoot 'Desktop/Desktop.psm1') -DisableNameChecking
$window=New-WinCareWindow -EngineRoot $EngineRoot
$nav=$window.FindName('Navigation')
$inputBox=$window.FindName('Input')
$other=$window.FindName('Other')
$grid=$window.FindName('Results')
$status=$window.FindName('Status')
$evidence=$window.FindName('Evidence')
$filter=$window.FindName('Filter')
$kinds=$window.FindName('Kinds')
$receipt=[Collections.Generic.List[object]]::new()
$state=@{Next=0;Pending=$false;Error=$null;Finished=$false;Sample=$null;Run1=$null;Run2=$null;Baseline=$null;Record=$null}
$watch=[Diagnostics.Stopwatch]::StartNew()
$progress=Join-Path $fixture 'gui-progress.jsonl'
$click={
    param([string]$Name='Collect')
    $control=$window.FindName($Name)
    if (-not $control.IsEnabled -or $control.Visibility -ne 'Visible') { throw "$Name is unavailable." }
    $control.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
}.GetNewClosure()
$go={
    param([string]$Page)
    $nav.SelectedItem=$nav.Items | Where-Object Id -CEQ $Page | Select-Object -First 1
    if ($nav.SelectedItem.Id -cne $Page) { throw "Cannot navigate to $Page." }
}.GetNewClosure()
$select={
    param([string]$Kind,[string]$Id)
    $row=$grid.Items | Where-Object {$_.Kind -eq $Kind -and (-not $Id -or $_.Id -ceq $Id)} | Select-Object -First 1
    if (-not $row) { throw "No selectable $Kind result for $Id." }
    $grid.SelectedItem=$row
}.GetNewClosure()
$steps=[Collections.Generic.List[object]]::new()
$steps.Add(@{Name='Readiness';Before={& $go readiness; & $click};After={
    if (@($grid.Items | Where-Object Kind -eq 'Coverage').Count -eq 0) { throw 'Missing coverage rows.' }
}})
$steps.Add(@{Name='SRUM import and filters';Before={& $go srum; $inputBox.Text=$csv; $window.Tag.Options.SrumTimeBasis.SelectedItem='UTC'; & $click};After={
    if ($window.Tag.Last.result.extensions.inspector.data.srum.sentBytes -ne '123') { throw 'SRUM totals disagree.' }
    $kinds.SelectedItem='SRUM totals'
    $filter.Text='123'
    if ($grid.Items.Count -ne 1) { throw 'Combined kind and text filtering failed.' }
    & $select 'SRUM totals'
    if ($evidence.Text -notmatch 'receivedBytes.+456') { throw 'Selected SRUM evidence disagrees.' }
    $state.Sample=$window.Tag.Last.result
}})
$steps.Add(@{Name='Export displayed Inspector evidence';Before={
    $window.FindName('ReportPanel').IsExpanded=$true
    $window.FindName('ExportFolder').Text=$exports
    & $click Export
};After={
    $report=$window.Tag.ExportResult.result
    foreach ($file in @($report.Json,$report.Csv,$report.Html)) {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw 'Expected report asset is missing.' }
    }
    $saved=Get-Content -LiteralPath $report.Json -Raw | ConvertFrom-Json
    if ($saved.runId -cne $state.Sample.runId -or $saved.extensions.inspector.data.srum.receivedBytes -ne '456') { throw 'Export recollected or changed the displayed evidence.' }
    $state.Report=$report.Json
};Export=$true})
$steps.Add(@{Name='Open saved report';Before={& $go 'open-snapshot'; $inputBox.Text=$state.Report; & $click};After={
    if ($window.Tag.Last.result.runId -cne $state.Sample.runId -or $window.Tag.Last.result.extensions.inspector.view -ne 'Srum') { throw 'Saved report provenance differs.' }
}})
$steps.Add(@{Name='Compare Inspector snapshots';Before={& $go compare; $inputBox.Text=$state.Report; $other.Text=$state.Report; & $click};After={
    if (@($grid.Items | Where-Object Kind -eq 'Comparison').Count -ne 1) { throw 'Missing Inspector comparison in the grid.' }
}})
$steps.Add(@{Name='Diagnostic catalog';Before={& $go 'diagnostic-catalog'; & $click};After={
    if (@($grid.Items | Where-Object Kind -eq 'Diagnostic').Count -ne 12 -or @($grid.Items | Where-Object Kind -eq 'Scenario').Count -ne 10) { throw 'Diagnostic catalog is incomplete.' }
    if (@($grid.Items | Where-Object Kind -eq 'Remediation' | Where-Object State -ne 'Information only').Count) { throw 'Remediation is incorrectly actionable.' }
    & $select Diagnostic 'LSDR.DIAG.Snapshot'
    & $click UseSelection
    if ($window.Tag.Options.Profile.SelectedItem -ne 'Custom' -or $inputBox.Text -cne 'LSDR.DIAG.Snapshot') { throw 'Catalog selection did not configure a Custom scan.' }
}})
$steps.Add(@{Name='Custom diagnostic';Before={& $click};After={
    $scan=$window.Tag.Last.result.scan
    $state.Run1=$scan.RunManifest.runId
    if ($scan.RunManifest.mode -ne 'ReadOnly' -or $null -eq ($grid.Items | Where-Object Kind -eq 'Module result' | Select-Object -First 1)) { throw 'Custom diagnostic did not display trusted module evidence.' }
}})
$steps.Add(@{Name='Refresh diagnostic';Before={& $click};After={
    $state.Run2=$window.Tag.Last.result.scan.RunManifest.runId
    if ($state.Run2 -eq $state.Run1) { throw 'Refresh reused the old diagnostic.' }
}})
$steps.Add(@{Name='History and open exact run';Before={& $go runs; & $click};After={
    & $select 'Saved run' $state.Run1
    if ($evidence.Text -notmatch [regex]::Escape($state.Run1)) { throw 'Run history lost run identity.' }
}})
$steps.Add(@{Name='Open exact diagnostic run';Before={& $click OpenRun};After={
    if ($window.Tag.Last.result.scan.RunManifest.runId -ne $state.Run1) { throw 'The selected diagnostic was not opened.' }
}})
$steps.Add(@{Name='Export diagnostic report';Before={& $click Export};After={
    $files=$window.Tag.ExportResult.result
    foreach ($file in @($files.Json,$files.Html,$files.Text)) {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw 'Missing diagnostic report.' }
    }
};Export=$true})
$steps.Add(@{Name='Save diagnostic baseline';Before={
    & $go runs; & $select 'Saved run' $state.Run1; & $click SaveBaseline
    $other.Text='GuiFixture'; & $click
};After={
    & $select Baseline
    $state.Baseline=$grid.SelectedItem.Id
}})
$steps.Add(@{Name='Reload saved baseline and runs';Before={& $go runs; & $click};After={
    & $select Baseline $state.Baseline; & $click UseBefore
    & $go runs; & $select 'Saved run' $state.Run2; & $click UseAfter
    if ($inputBox.Text -ne $state.Baseline -or $other.Text -ne $state.Run2) { throw 'Comparison selections were not retained.' }
}})
$steps.Add(@{Name='Compare diagnostic baseline';Before={& $click};After={
    & $select Comparison
    if ($evidence.Text -notmatch 'metricsCompared') { throw 'Missing comparison details.' }
}})

if (-not $Focused) {
    $steps.Add(@{Name='Custom diagnostic rejects remediation';Before={
        & $go diagnostics; $window.Tag.Options.Profile.SelectedItem='Custom'; $inputBox.Text='LSDR.REM.ClearDnsCache'; & $click
    };After={
        if ($window.Tag.Last.message -notmatch 'trusted diagnostic module') { throw 'The refusal did not enforce the diagnostic registry.' }
    };Expected=@('Unavailable')})
    $steps.Add(@{Name='Symptom-based diagnostic';Before={& $go 'diagnostic-catalog'; & $click};After={
        & $select Scenario 'HighCpu'; & $click UseSelection
        if ($inputBox.Text -ne 'HighCpu') { throw 'Symptom scope was lost.' }
    }})
    $steps.Add(@{Name='Run selected symptom';Before={& $click};After={
        if ($window.Tag.Last.result.scan.RunManifest.scenario -ne 'HighCpu') { throw 'Incorrect diagnostic scenario.' }
    }})
    $steps.Add(@{Name='Scoped inventory and record drill-down';Before={
        & $go inventory; $window.Tag.Options.Source.SelectedItem='Processes'; & $click
    };After={
        & $select Process
        if (-not $grid.SelectedItem.Id) { throw 'Process record identity is missing.' }
        $state.Record=[string]$grid.SelectedItem.Id
    }})
    $steps.Add(@{Name='Inspect exact current record';Before={& $click InspectCurrent};After={
        if ($inputBox.Text -ne $state.Record) { throw 'Current record identity was lost.' }
        if (-not @($grid.Items | Where-Object Kind -eq 'Inspection details').Count) { throw 'Missing record inspection evidence.' }
    }})
    $steps.Add(@{Name='Export scoped snapshot';Before={& $go inventory; & $click Export};After={
        $state.ScopedSnapshot=$window.Tag.ExportResult.result.Json
    };Export=$true})
    $steps.Add(@{Name='Compare matching Inspector scopes';Before={
        & $go compare; $inputBox.Text=$state.ScopedSnapshot; $other.Text=$state.ScopedSnapshot; & $click
    };After={
        if (-not $window.Tag.Last.result.extensions.inspector.data.comparison.Comparable) { throw 'Matching scopes did not compare.' }
    }})
    $steps.Add(@{Name='Bounded search';Before={& $go search; $inputBox.Text='explorer'; & $click};After={}})
    $steps.Add(@{Name='Configured history';Before={
        & $go history; $window.Tag.Options.Window.SelectedItem='Last5Minutes'; $window.Tag.Options.MaxEvents.Text='100'; & $click
    };After={if ($window.Tag.Last.result.extensions.inspector.query.window -ne 'Last5Minutes') { throw 'Selected history scope was not applied.' }}})
    $steps.Add(@{Name='On-demand watch';Before={& $go watch; $window.Tag.Options.Seconds.Text='1'; & $click};After={}})
    $steps.Add(@{Name='Resource sample';Before={& $go resources; $window.Tag.Options.Seconds.Text='1'; & $click};After={
        if (-not @($grid.Items | Where-Object Kind -eq 'Sample summary').Count) { throw 'Missing resource summary.' }
    }})
    $steps.Add(@{Name='Native applications';Before={& $go applications; & $click};After={}})
    $steps.Add(@{Name='Native system overview';Before={& $go system; & $click};After={}})
    $steps.Add(@{Name='Native workspace inventory';Before={& $go workspace; $inputBox.Text=$project; & $click};After={
        if (-not @($grid.Items | Where-Object Kind -eq 'Test artifact').Count) { throw 'Missing test artifact inventory.' }
    }})
    $steps.Add(@{Name='Declared project packages';Before={& $go 'project-packages'; $inputBox.Text=$project; & $click};After={
        & $select 'Node dependency'
        if ($evidence.Text -notmatch 'sample-dep' -or ($window.Tag.Last.result | ConvertTo-Json -Depth 8) -match 'secret-fixture') { throw 'Package data was missing or unfiltered.' }
    }})
    $steps.Add(@{Name='Passive network view';Before={& $go network; & $click};After={}})
    $steps.Add(@{Name='Exact local port lookup';Before={& $go port; $inputBox.Text='135'; & $click};After={}})
    $steps.Add(@{Name='Connection range';Before={
        & $go connections; $window.Tag.Options.rangeStart.Text='51000'; $window.Tag.Options.rangeEnd.Text='51003'; & $click
    };After={
        if (-not @($grid.Items | Where-Object Name -match 'First Unused Local Port').Count) { throw 'Missing range observation.' }
    }})
    $steps.Add(@{Name='Project attribution';Before={& $go projects; $inputBox.Text=$project; & $click};After={}})
    $steps.Add(@{Name='Local script inspection';Before={& $go 'script-inspection'; $inputBox.Text=$script; & $click};After={
        & $select 'Inspection details'
        if ($evidence.Text -notmatch '(?im)^\s*Executed:\s+False\s*$' -or (Test-Path -LiteralPath $sentinel)) { throw 'Script inspection boundary failed.' }
    }})
    $steps.Add(@{Name='Engine verification';Before={& $go package; & $click};After={
        if (-not @($grid.Items | Where-Object Name -eq 'HashStatus' | Where-Object State -eq 'Passed').Count) { throw 'Package proof is missing.' }
    }})
    $steps.Add(@{Name='Informational management catalog';Before={& $go management; & $click};After={
        if (-not @($grid.Items | Where-Object State -eq 'Catalog only').Count -or $window.FindName('UseSelection').Visibility -eq 'Visible') { throw 'Management entry is actionable or missing.' }
    }})
}

$timer=[Windows.Threading.DispatcherTimer]::new()
$timer.Interval=[timespan]::FromMilliseconds(100)
$window.Add_ContentRendered({$timer.Start()}.GetNewClosure())
$timer.Add_Tick({
    try {
        if ($watch.Elapsed.TotalSeconds -gt 620) { throw "WPF workflow timed out at $($state.Next). $($status.Text)" }
        if ($state.Next -ge $steps.Count) {
            $state.Finished=$true; $timer.Stop(); $window.Close(); return
        }
        $step=$steps[$state.Next]
        if (-not $state.Pending) {
            & $step.Before
            if (-not $window.Tag.Active) { throw "Action did not start for $($step.Name). $($status.Text)" }
            $state.Pending=$true
            return
        }
        if ($window.Tag.Active) { return }
        $result=if ($step.ContainsKey('Export')) {$window.Tag.ExportResult} else {$window.Tag.Last}
        $allowed=if ($step.ContainsKey('Expected')) {$step.Expected} else {@('Completed','Partial')}
        if ($result.status -notin $allowed) { throw "$($step.Name): $($result.status) $($result.message) | $($status.Text)" }
        $response=[pscustomobject]@{Step=$step.Name;Status=$result.status;Rows=$grid.Items.Count;ElapsedMs=$result.elapsedMs}
        & $step.After
        $receipt.Add($response)
        [IO.File]::AppendAllText($progress,($response | ConvertTo-Json -Compress)+[Environment]::NewLine)
        $state.Pending=$false
        $state.Next++
    } catch {
        $state.Error=$_.Exception.Message
        $timer.Stop()
        $window.Close()
    }
}.GetNewClosure())
$null=$window.ShowDialog()
[pscustomobject]@{Passed=$state.Finished;Error=$state.Error;Steps=$receipt.ToArray();Policy=(Get-ExecutionPolicy).ToString();ElapsedMs=$watch.ElapsedMilliseconds} | ConvertTo-Json -Depth 5
if (-not $state.Finished) { exit 1 }
