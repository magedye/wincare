#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AppRoot,[Parameter(Mandatory)][string]$EngineRoot,[ValidateSet('Standard','Signed')][string]$Profile='Standard')
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$sandbox=Join-Path ([IO.Path]::GetTempPath()) ('wincare-desktop-'+[Guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path (Join-Path $sandbox 'LSDR/History'),(Join-Path $sandbox 'WinCare') -Force
$env:LOCALAPPDATA=$sandbox
if ($Profile -eq 'Signed' -and (Get-ExecutionPolicy) -ne 'AllSigned') { throw 'Effective AllSigned is required.' }
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') { throw 'STA is required.' }
$watch=[Diagnostics.Stopwatch]::StartNew()
Import-Module (Join-Path $AppRoot 'Integration/Desktop.psm1') -DisableNameChecking
$window=New-WinCareWindow -EngineRoot $EngineRoot
$state=@{OpenedMs=0; NavigationMs=0; ClickMs=0; ReadyMs=0; Stage='Opening'; Error=$null; Rows=0; Coverage=0; Status=$null; RunId=$null; Cancel=$null; Timeout=$null; Quality=$null}
$nav=$window.FindName('Navigation')
$collect=$window.FindName('Collect')
$cancel=$window.FindName('Cancel')
$coverageGrid=$window.FindName('Results')
$timer=[Windows.Threading.DispatcherTimer]::new()
$timer.Interval=[timespan]::FromMilliseconds(80)
$window.Add_ContentRendered({
    $state.OpenedMs=$watch.ElapsedMilliseconds
    $timer.Start()
}.GetNewClosure())
$timer.Add_Tick({
    try {
        if ($watch.Elapsed.TotalSeconds -gt 75) { throw ('WPF workflow timed out at ' + $state.Stage + '. ' + $window.FindName('Status').Text) }
        switch ($state.Stage) {
            'Opening' {
                if (-not $window.IsVisible -or $null -ne $window.Tag.Active -or $nav.Items.Count -lt 2) { throw 'Desktop did not open idle.' }
                $readiness=$nav.Items | Where-Object { $_.Id -eq 'readiness' } | Select-Object -First 1
                if (-not $readiness) { throw 'Readiness feature is missing from navigation.' }
                $start=$watch.ElapsedMilliseconds
                $nav.SelectedIndex=1
                $nav.SelectedIndex=0
                $nav.SelectedItem=$readiness
                $state.NavigationMs=$watch.ElapsedMilliseconds-$start
                if ($window.Tag.Active) { throw 'Navigation started work.' }
                $state.ClickMs=$watch.ElapsedMilliseconds
                $collect.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                if (-not $window.Tag.Active) { throw ('Readiness click did not start. ' + $window.FindName('Status').Text) }
                $state.Stage='Readiness'
            }
            'Readiness' {
                if ($window.Tag.Active) { return }
                $response=$window.Tag.Last
                if ($response.status -notin @('Completed','Partial')) { throw ('Readiness failed: ' + $response.status + ' ' + $response.message) }
                $expected=@($response.result.extensions.inspector.coverage)
                $actual=@($coverageGrid.Items | Where-Object Kind -eq 'Coverage')
                if ($expected.Count -eq 0 -or $expected.Count -ne $actual.Count) { throw 'Displayed coverage count disagrees with the contract.' }
                for ($i=0;$i -lt $expected.Count;$i++) {
                    if ($actual[$i].Name -cne $expected[$i].Source -or $actual[$i].State -cne $expected[$i].Status) { throw 'Displayed evidence disagrees with the contract.' }
                }
                $state.Status=$response.status
                $state.Quality=$response.result.dataQuality
                $state.RunId=$response.result.runId
                $state.Rows=$coverageGrid.Items.Count
                $state.Coverage=$actual.Count
                $state.ReadyMs=$watch.ElapsedMilliseconds-$state.ClickMs
                $collect.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                $cancel.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                $state.Stage='Cancel'
            }
            'Cancel' {
                if ($window.Tag.Active) { return }
                $state.Cancel=$window.Tag.Last.status
                if ($state.Cancel -ne 'Cancelled') { throw 'Cancellation was not displayed.' }
                $collect.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                $window.Tag.Active.Limit=0
                $state.Stage='Timeout'
            }
            'Timeout' {
                if ($window.Tag.Active) { return }
                $state.Timeout=$window.Tag.Last.status
                if ($state.Timeout -ne 'TimedOut') { throw 'Timeout was not displayed.' }
                $state.Stage='Completed'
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
$state | ConvertTo-Json -Depth 4
if ($state.Stage -ne 'Completed') { exit 1 }
