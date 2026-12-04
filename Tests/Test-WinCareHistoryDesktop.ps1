#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AppRoot,[Parameter(Mandatory)][string]$EngineRoot)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    throw 'Use Windows PowerShell 5.1 in STA.'
}
$sandbox=Join-Path ([IO.Path]::GetTempPath()) ('wincare-history-'+[Guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path (Join-Path $sandbox 'LSDR/History'),(Join-Path $sandbox 'WinCare/Backups'),(Join-Path $sandbox 'LSDR/Audit'),(Join-Path $sandbox 'WinCare/Actions-v1') -Force
$env:LOCALAPPDATA=$sandbox
$auditSentinel=Join-Path $sandbox 'LSDR/Audit/custody-sentinel.txt'
$actionSentinel=Join-Path $sandbox 'WinCare/Actions-v1/custody-sentinel.txt'
[IO.File]::WriteAllText($auditSentinel,'audit custody must remain untouched by history restore')
[IO.File]::WriteAllText($actionSentinel,'action recovery custody must remain untouched by history restore')
$auditHash=(Get-FileHash -LiteralPath $auditSentinel -Algorithm SHA256).Hash
$actionHash=(Get-FileHash -LiteralPath $actionSentinel -Algorithm SHA256).Hash
$backupPath=Join-Path $sandbox 'WinCare/Backups/gui-history-backup.db'

Import-Module (Join-Path $AppRoot 'Integration/Desktop.psm1') -DisableNameChecking
$window=New-WinCareWindow -EngineRoot $EngineRoot
$nav=$window.FindName('Navigation')
$grid=$window.FindName('Results')
$status=$window.FindName('Status')
$filter=$window.FindName('Filter')
$inputBox=$window.FindName('Input')
$other=$window.FindName('Other')
$watch=[Diagnostics.Stopwatch]::StartNew()
$receipt=[Collections.Generic.List[object]]::new()
$state=@{Next=0;Pending=$false;Error=$null;Finished=$false;RunA=$null;RunB=$null;RunC=$null;Baseline=$null;Backup=$null;PreRestore=$null}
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
$setOp={
    param([string]$Operation)
    if (-not $window.Tag.Options.ContainsKey('Operation')) { throw 'History operation selector is missing.' }
    $window.Tag.Options.Operation.SelectedItem=$Operation
    if ([string]$window.Tag.Options.Operation.SelectedItem -cne $Operation) { throw "Cannot select history operation $Operation." }
}.GetNewClosure()
$select={
    param([string]$Kind,[string]$Id)
    $row=$grid.Items | Where-Object { $_.Kind -eq $Kind -and (-not $Id -or $_.Id -ceq $Id) } | Select-Object -First 1
    if (-not $row) { throw "No selectable $Kind result for $Id." }
    $grid.SelectedItem=$row
}.GetNewClosure()
$runRows={ @($grid.Items | Where-Object Kind -eq 'Historical run') }.GetNewClosure()

$steps=[Collections.Generic.List[object]]::new()
$steps.Add(@{Name='Seed native system run 1';Before={ & $go system; & $click };After={}})
$steps.Add(@{Name='Seed native system run 2';Before={ & $click };After={}})
$steps.Add(@{Name='List shared history';Before={ & $go 'history-data'; & $setOp 'List'; & $click };After={
    $runs=@(& $runRows)
    if ($runs.Count -lt 2) { throw 'Shared history did not contain the seeded observations.' }
    if (-not @($grid.Items | Where-Object Kind -eq 'Database summary').Count) { throw 'Database summary row is missing.' }
    $state.RunA=[string]$runs[0].Id
    $state.RunB=[string]$runs[1].Id
    $filter.Text='Database summary'
    if (@($grid.Items).Count -ne 1) { throw 'Grid text filtering did not narrow the historical view.' }
    $filter.Text=''
    & $select 'Historical run' $state.RunA
}})
$steps.Add(@{Name='Search history';Before={ & $setOp 'List'; $window.Tag.Options.Query.Text='WinCare.system'; & $click };After={
    $runs=@(& $runRows)
    if ($runs.Count -lt 2) { throw 'History query did not return the seeded record kind.' }
    if (@($runs | Where-Object { $_.Raw.record_kind -cne 'WinCare.system' }).Count) { throw 'History query returned an unrelated record kind.' }
    & $select 'Historical run' $state.RunA
}})
$steps.Add(@{Name='Pin protected record';Before={ & $click HistPinBtn };After={
    if ([string]$window.Tag.Last.result.records[0].State -cne 'Pinned') { throw 'Pin did not complete.' }
}})
$steps.Add(@{Name='List pinned record';Before={ & $setOp 'List'; $window.Tag.Options.Query.Text=''; & $click };After={
    $row=$grid.Items | Where-Object { $_.Kind -eq 'Historical run' -and $_.Id -ceq $state.RunA } | Select-Object -First 1
    if (-not $row -or -not $row.Raw.IsPinned) { throw 'Pinned state was not persisted in shared history.' }
    & $select 'Historical run' $state.RunA
}})
$steps.Add(@{Name='Annotate record';Before={
    & $click HistAnnotateBtn
    if ($status.Text -notmatch 'annotate') { throw 'Annotate did not prompt for metadata.' }
    $window.Tag.Options.DisplayName.Text='GUI Annotated Record'
    $window.Tag.Options.Notes.Text='Annotation written by the desktop history workflow test.'
    $window.Tag.Options.Tags.Text='gui, annotation'
    & $click
};After={
    if ([string]$window.Tag.Last.result.records[0].State -cne 'Updated') { throw 'Annotation did not complete.' }
}})
$steps.Add(@{Name='Verify annotation';Before={ & $setOp 'List'; $window.Tag.Options.Query.Text='GUI Annotated'; & $click };After={
    $row=$grid.Items | Where-Object { $_.Kind -eq 'Historical run' -and $_.Id -ceq $state.RunA } | Select-Object -First 1
    if (-not $row) { throw 'Annotated record was not found by its display name.' }
    if ($row.Name -notmatch 'GUI Annotated Record') { throw 'Display name was not applied to the historical record.' }
    $window.Tag.Options.Query.Text=''
    & $select 'Historical run' $state.RunA
}})
$steps.Add(@{Name='Save named baseline';Before={ $other.Text='GUIBaseline'; & $click HistBaselineBtn };After={
    if ([string]$window.Tag.Last.result.records[0].State -cne 'Saved') { throw 'Baseline was not saved.' }
}})
$steps.Add(@{Name='List named baseline';Before={ & $setOp 'List'; & $click };After={
    $bm=$grid.Items | Where-Object { $_.Kind -eq 'Named baseline' -and $_.Name -ceq 'GUIBaseline' } | Select-Object -First 1
    if (-not $bm) { throw 'Named baseline is missing from shared history.' }
    $state.Baseline=[string]$bm.Id
    & $select 'Historical run' $state.RunA
}})
$steps.Add(@{Name='Compare historical runs';Before={ $inputBox.Text=$state.RunA; $other.Text=$state.RunB; & $click HistCompareBtn };After={
    $cmp=$grid.Items | Where-Object Kind -eq 'Historical comparison' | Select-Object -First 1
    if (-not $cmp -or [string]$cmp.State -cne 'Compatible') { throw 'Compatible historical comparison was not displayed.' }
}})
$steps.Add(@{Name='List before archive';Before={ & $setOp 'List'; $inputBox.Text=''; $other.Text=''; & $click };After={ & $select 'Historical run' $state.RunB }})
$steps.Add(@{Name='Archive record';Before={ & $click HistArchiveBtn };After={
    if ([string]$window.Tag.Last.result.records[0].State -cne 'Archived') { throw 'Archive did not complete.' }
}})
$steps.Add(@{Name='Active list excludes archive';Before={ & $setOp 'List'; & $click };After={
    if ($grid.Items | Where-Object { $_.Kind -eq 'Historical run' -and $_.Id -ceq $state.RunB }) { throw 'Archived record remained in the active list.' }
}})
$steps.Add(@{Name='List including archive';Before={ & $setOp 'List'; $window.Tag.Options.IncludeArchived.SelectedItem='Yes'; & $click };After={
    $row=$grid.Items | Where-Object { $_.Kind -eq 'Historical run' -and $_.Id -ceq $state.RunB } | Select-Object -First 1
    if (-not $row -or -not $row.Raw.IsArchived) { throw 'Archived record was not visible when requested.' }
    & $select 'Historical run' $state.RunB
}})
$steps.Add(@{Name='Unarchive record';Before={ & $click HistUnarchiveBtn };After={
    if ([string]$window.Tag.Last.result.records[0].State -cne 'Active') { throw 'Unarchive did not complete.' }
}})
$steps.Add(@{Name='List after unarchive';Before={ & $setOp 'List'; $window.Tag.Options.IncludeArchived.SelectedItem='No'; & $click };After={
    $row=$grid.Items | Where-Object { $_.Kind -eq 'Historical run' -and $_.Id -ceq $state.RunB } | Select-Object -First 1
    if (-not $row) { throw 'Unarchived record did not return to the active list.' }
    & $select 'Historical run' $state.RunB
}})
$steps.Add(@{Name='Delete eligible record';Before={
    & $click HistDeleteBtn
    if ($status.Text -notmatch 'again to confirm') { throw 'First delete click did not request confirmation.' }
    & $click HistDeleteBtn
};After={
    if ([string]$window.Tag.Last.result.records[0].State -cne 'Deleted') { throw 'Eligible record was not deleted.' }
}})
$steps.Add(@{Name='Verify deletion and select protected record';Before={ & $setOp 'List'; & $click };After={
    if ($grid.Items | Where-Object { $_.Kind -eq 'Historical run' -and $_.Id -ceq $state.RunB }) { throw 'Deleted record remained in shared history.' }
    $row=$grid.Items | Where-Object { $_.Kind -eq 'Historical run' -and $_.Id -ceq $state.RunA } | Select-Object -First 1
    if (-not $row) { throw 'Protected record was lost during deletion.' }
    & $select 'Historical run' $state.RunA
}})
$steps.Add(@{Name='Reject protected delete';Before={ & $click HistDeleteBtn; & $click HistDeleteBtn };After={
    if ([string]$window.Tag.Last.status -cne 'Blocked') { throw 'Protected record deletion was not blocked.' }
    if ([string]$window.Tag.Last.result.records[0].State -notin @('ProtectedPinnedRecord','ReferencedByBaseline')) { throw 'Protected deletion returned an unexpected reason.' }
};Expected=@('Blocked')})
$steps.Add(@{Name='Database integrity';Before={ & $click HistIntegrityBtn };After={
    if ([string]$window.Tag.Last.result.records[0].State -cne 'ok') { throw 'SQLite integrity check did not pass.' }
}})
$steps.Add(@{Name='Backup database';Before={ $inputBox.Text=$backupPath; & $click HistBackupBtn };After={
    if (-not (Test-Path -LiteralPath $backupPath -PathType Leaf)) { throw 'History backup file is missing.' }
    $hash=(Get-FileHash -LiteralPath $backupPath -Algorithm SHA256).Hash
    if ($window.Tag.Last.result.records[0].Detail -notmatch [regex]::Escape($hash)) { throw 'Backup SHA-256 does not match the created file.' }
    $state.Backup=$backupPath
}})
$steps.Add(@{Name='Seed post-backup run';Before={ $inputBox.Text=''; & $go system; & $click };After={}})
$steps.Add(@{Name='List post-backup run';Before={ & $go 'history-data'; & $setOp 'List'; & $click };After={
    $known=@($state.RunA,$state.RunB,$state.Baseline)
    $row=@(& $runRows | Where-Object { $_.Id -notin $known }) | Select-Object -First 1
    if (-not $row) { throw 'Post-backup observation was not saved.' }
    $state.RunC=[string]$row.Id
}})
$steps.Add(@{Name='Restore verified backup';Before={
    $inputBox.Text=$state.Backup
    & $click HistRestoreBtn
    if ($status.Text -notmatch 'again to confirm') { throw 'First restore click did not request confirmation.' }
    & $click HistRestoreBtn
};After={
    if ([string]$window.Tag.Last.result.records[0].State -cne 'Restored') { throw 'Restore did not complete.' }
    $state.PreRestore=[string]$window.Tag.Last.result.records[0].Evidence.PreRestoreBackup
    if (-not $state.PreRestore -or -not (Test-Path -LiteralPath $state.PreRestore -PathType Leaf)) { throw 'Pre-restore safety backup is missing.' }
}})
$steps.Add(@{Name='Verify restored history and custody';Before={ $inputBox.Text=''; & $go 'history-data'; & $setOp 'List'; & $click };After={
    if ($grid.Items | Where-Object { $_.Kind -eq 'Historical run' -and $_.Id -ceq $state.RunC }) { throw 'Post-backup record survived the restore.' }
    $row=$grid.Items | Where-Object { $_.Kind -eq 'Historical run' -and $_.Id -ceq $state.RunA } | Select-Object -First 1
    if (-not $row) { throw 'Backed-up record is missing after restore.' }
    if ((Get-FileHash -LiteralPath $auditSentinel -Algorithm SHA256).Hash -ne $auditHash) { throw 'History restore modified audit custody.' }
    if ((Get-FileHash -LiteralPath $actionSentinel -Algorithm SHA256).Hash -ne $actionHash) { throw 'History restore modified action recovery custody.' }
}})

$timer=[Windows.Threading.DispatcherTimer]::new()
$timer.Interval=[timespan]::FromMilliseconds(100)
$window.Add_ContentRendered({$timer.Start()}.GetNewClosure())
$timer.Add_Tick({
    try {
        if ($watch.Elapsed.TotalSeconds -gt 300) { throw "History workflow timed out at step $($state.Next). $($status.Text)" }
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
        $result=$window.Tag.Last
        $allowed=if ($step.ContainsKey('Expected')) {$step.Expected} else {@('Completed','Partial')}
        if ($result.status -notin $allowed) { throw "$($step.Name): $($result.status) $($result.message) | $($status.Text)" }
        $response=[pscustomobject]@{Step=$step.Name;Status=$result.status;Rows=$grid.Items.Count;ElapsedMs=$result.elapsedMs}
        & $step.After
        $receipt.Add($response)
        $state.Pending=$false
        $state.Next++
    } catch {
        $state.Error=$_.Exception.Message
        $timer.Stop()
        $window.Close()
    }
}.GetNewClosure())
$null=$window.ShowDialog()
[pscustomobject]@{Passed=$state.Finished;Error=$state.Error;Steps=$receipt.ToArray();ElapsedMs=$watch.ElapsedMilliseconds;RunA=$state.RunA;RunB=$state.RunB;RunC=$state.RunC;PreRestore=$state.PreRestore} | ConvertTo-Json -Depth 5
if (-not $state.Finished) { exit 1 }
