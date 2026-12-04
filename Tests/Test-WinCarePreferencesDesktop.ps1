#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AppRoot,[Parameter(Mandatory)][string]$EngineRoot)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    throw 'Use Windows PowerShell 5.1 in STA.'
}
$sandbox=Join-Path ([IO.Path]::GetTempPath()) ('wincare-preferences-'+[Guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path (Join-Path $sandbox 'LSDR/History'),(Join-Path $sandbox 'WinCare') -Force
$env:LOCALAPPDATA=$sandbox
$prefsPath=Join-Path $sandbox 'WinCare/preferences.json'

Import-Module (Join-Path $AppRoot 'Integration/DesktopLogic.psm1') -DisableNameChecking
Import-Module (Join-Path $AppRoot 'Integration/Desktop.psm1') -DisableNameChecking
$state=@{Stage='Opening';Error=$null;Saved=$null;Reloaded=$null;Rows=0;Grouped=$false;UnGrouped=$false;OpenedMs=0}

$window=New-WinCareWindow -EngineRoot $EngineRoot
$nav=$window.FindName('Navigation')
$settingsPanel=$window.FindName('SettingsPanel')
$status=$window.FindName('Status')
$grid=$window.FindName('Results')
$group=$window.FindName('GroupRows')
$viewMode=$window.FindName('ViewMode')
$collect=$window.FindName('Collect')
$watch=[Diagnostics.Stopwatch]::StartNew()
$timer=[Windows.Threading.DispatcherTimer]::new()
$timer.Interval=[timespan]::FromMilliseconds(80)
$window.Add_ContentRendered({
    $state.OpenedMs=$watch.ElapsedMilliseconds
    $timer.Start()
}.GetNewClosure())
$timer.Add_Tick({
    try {
        if ($watch.Elapsed.TotalSeconds -gt 75) { throw ('Preferences workflow timed out at '+$state.Stage+'. '+$window.FindName('Status').Text) }
        switch ($state.Stage) {
            'Opening' {
                if (-not $window.IsVisible -or $null -ne $window.Tag.Active) { throw 'Desktop did not open idle.' }
                $target=$nav.Items | Where-Object { $_.Id -eq 'settings' } | Select-Object -First 1
                if (-not $target) { throw 'Settings feature is missing from navigation.' }
                $nav.SelectedItem=$target
                if ($settingsPanel.Visibility -ne 'Visible') { throw 'Settings panel is not visible.' }
                foreach ($name in @('SetTheme','SetFontSize','SetDensity','SetTimeFormat','SetViewMode','SetMaxRows','SaveSettingsBtn')) {
                    if ($null -eq $window.FindName($name)) { throw "Settings control $name is missing." }
                }
                $window.FindName('SetTheme').SelectedItem='Dark'
                $window.FindName('SetFontSize').SelectedItem='Large'
                $window.FindName('SetDensity').SelectedItem='Spacious'
                $window.FindName('SetTimeFormat').SelectedItem='UTC'
                $window.FindName('SetViewMode').SelectedItem='Detailed'
                $window.FindName('SetMaxRows').Text='120'
                $window.FindName('SaveSettingsBtn').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                if ($status.Text -notmatch 'saved and applied') { throw ('Settings save did not report success: '+$status.Text) }
                if (-not (Test-Path -LiteralPath $prefsPath -PathType Leaf)) { throw 'Preferences file was not written.' }
                $saved=Get-Content -LiteralPath $prefsPath -Raw | ConvertFrom-Json
                if ($saved.appearance.theme -ne 'Dark' -or $saved.appearance.fontSize -ne 'Large' -or $saved.appearance.density -ne 'Spacious') { throw 'Appearance preferences were not persisted.' }
                if ($saved.general.timeFormat -ne 'UTC') { throw 'Time format preference was not persisted.' }
                if ($saved.output.defaultViewMode -ne 'Detailed' -or [int]$saved.output.maxDisplayRows -ne 120) { throw 'Output preferences were not persisted.' }
                if ([double]$window.FontSize -ne 15) { throw 'Font size preference did not apply live.' }
                if ($window.Background.Color.ToString() -ne '#FF0F172A') { throw ('Dark theme did not apply live: '+$window.Background.Color.ToString()) }
                if ([double]$window.Resources['Grid.RowHeight'] -ne 34) { throw 'Density row height did not apply live.' }
                if ([string]$viewMode.SelectedItem -ne 'Detailed') { throw 'View mode did not apply live.' }
                $expected=@(Get-WinCareColumnProfile -FeatureId 'readiness' -ViewMode 'Detailed')
                if ($grid.Columns.Count -ne $expected.Count) { throw 'Detailed column profile was not applied.' }
                for ($i=0;$i -lt $expected.Count;$i++) { if ([string]$grid.Columns[$i].Header -cne [string]$expected[$i].Header) { throw 'Displayed column header disagrees with the Detailed profile.' } }
                $state.Saved=$saved
                $readiness=$nav.Items | Where-Object { $_.Id -eq 'readiness' } | Select-Object -First 1
                if (-not $readiness) { throw 'Readiness feature is missing from navigation.' }
                $nav.SelectedItem=$readiness
                $collect.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                if (-not $window.Tag.Active) { throw ('Readiness click did not start. '+$status.Text) }
                $state.Stage='Readiness'
            }
            'Readiness' {
                if ($window.Tag.Active) { return }
                $response=$window.Tag.Last
                if ($response.status -notin @('Completed','Partial')) { throw ('Readiness failed: '+$response.status+' '+$response.message) }
                $state.Rows=@($grid.Items).Count
                if ($state.Rows -lt 1) { throw 'Readiness displayed no rows.' }
                $group.IsChecked=$true
                if ($grid.ItemsSource -isnot [Windows.Data.ListCollectionView]) { throw 'Group toggle did not switch to a grouped view.' }
                if ($grid.ItemsSource.GroupDescriptions.Count -ne 1) { throw 'Grouped view has no group description.' }
                $state.Grouped=$true
                $group.IsChecked=$false
                if ($grid.ItemsSource -is [Windows.Data.ListCollectionView]) { throw 'Group toggle did not return to an ungrouped view.' }
                $state.UnGrouped=$true
                $state.Stage='Reopen'
                $timer.Stop()
                $window.Close()
            }
        }
    } catch {
        $state.Error=$_.Exception.Message
        $timer.Stop()
        $window.Close()
    }
}.GetNewClosure())
$null=$window.ShowDialog()

if ($state.Stage -eq 'Reopen') {
    $second=New-WinCareWindow -EngineRoot $EngineRoot
    $secondTimer=[Windows.Threading.DispatcherTimer]::new()
    $secondTimer.Interval=[timespan]::FromMilliseconds(80)
    $secondWatch=[Diagnostics.Stopwatch]::StartNew()
    $secondTimer.Add_Tick({
        try {
            if ($secondWatch.Elapsed.TotalSeconds -gt 45) { throw 'Reopened preference verification timed out.' }
            if (-not $second.IsVisible) { return }
            $nav2=$second.FindName('Navigation')
            $set2=$nav2.Items | Where-Object { $_.Id -eq 'settings' } | Select-Object -First 1
            if (-not $set2) { throw 'Settings feature is missing after reopening.' }
            $nav2.SelectedItem=$set2
            if ([string]$second.FindName('ViewMode').SelectedItem -ne 'Detailed') { throw 'Saved view mode was not restored after reopening.' }
            if ([string]$second.FindName('SetMaxRows').Text -ne '120') { throw 'Saved maximum display rows were not restored after reopening.' }
            if ([string]$second.FindName('SetTheme').SelectedItem -ne 'Dark' -or [string]$second.FindName('SetFontSize').SelectedItem -ne 'Large' -or [string]$second.FindName('SetDensity').SelectedItem -ne 'Spacious') { throw 'Saved appearance preferences were not restored after reopening.' }
            if ([string]$second.FindName('SetTimeFormat').SelectedItem -ne 'UTC') { throw 'Saved time format was not restored after reopening.' }
            if ([double]$second.FontSize -ne 15) { throw 'Restored font size was not applied.' }
            if ($second.Background.Color.ToString() -ne '#FF0F172A') { throw 'Restored dark theme was not applied.' }
            $state.Reloaded='Restored'
            $state.Stage='Completed'
            $secondTimer.Stop()
            $second.Close()
        } catch {
            $state.Error=$_.Exception.Message
            $state.Stage='Failed'
            $secondTimer.Stop()
            $second.Close()
        }
    }.GetNewClosure())
    $second.Add_ContentRendered({ $secondTimer.Start() }.GetNewClosure())
    $null=$second.ShowDialog()
}
if ($state.Stage -ne 'Completed' -and -not $state.Error) { $state.Error='Second window did not complete the reopened preference checks.' }
$state | ConvertTo-Json -Depth 5
if ($state.Stage -ne 'Completed') { exit 1 }
