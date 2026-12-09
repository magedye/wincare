#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AppRoot,[Parameter(Mandatory)][string]$EngineRoot,[ValidateSet('Standard','Signed')][string]$Profile='Standard',[string]$ScreenshotDirectory='')
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$sandbox=Join-Path ([IO.Path]::GetTempPath()) ('wincare-desktop-'+[Guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path (Join-Path $sandbox 'LSDR/History'),(Join-Path $sandbox 'WinCare') -Force
$env:LOCALAPPDATA=$sandbox
if ($Profile -eq 'Signed' -and (Get-ExecutionPolicy) -ne 'AllSigned') { throw 'Effective AllSigned is required.' }
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') { throw 'STA is required.' }
$watch=[Diagnostics.Stopwatch]::StartNew()
Import-Module (Join-Path $AppRoot 'Desktop/Desktop.psm1') -DisableNameChecking
$window=New-WinCareWindow -EngineRoot $EngineRoot
$state=@{OpenedMs=0; NavigationMs=0; ClickMs=0; ReadyMs=0; Stage='Opening'; Error=$null; Rows=0; Coverage=0; Status=$null; RunId=$null; Cancel=$null; Timeout=$null; Quality=$null}
if ($ScreenshotDirectory) {
    $null = [IO.Directory]::CreateDirectory($ScreenshotDirectory)
}
function Save-WinCareWindowScreenshot {
    param([Windows.Window]$Window,[string]$Path)
    $dpi=[Windows.Media.VisualTreeHelper]::GetDpi($Window)
    $bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new(
        [int][Math]::Ceiling($Window.ActualWidth*$dpi.DpiScaleX),
        [int][Math]::Ceiling($Window.ActualHeight*$dpi.DpiScaleY),
        96*$dpi.DpiScaleX,96*$dpi.DpiScaleY,[Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($Window)
    $encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream=[IO.File]::Create($Path)
    try { $encoder.Save($stream) } finally { $stream.Dispose() }
}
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
                $handle=[Windows.Interop.WindowInteropHelper]::new($window).Handle
                $screen=[Windows.Forms.Screen]::FromHandle($handle)
                $dpi=[Windows.Media.VisualTreeHelper]::GetDpi($window)
                $workWidth=$screen.WorkingArea.Width/$dpi.DpiScaleX
                $workHeight=$screen.WorkingArea.Height/$dpi.DpiScaleY
                if ($window.ActualWidth -gt $workWidth -or $window.ActualHeight -gt $workHeight) { throw 'Desktop window exceeds the monitor work area.' }
                if ($ScreenshotDirectory) { Save-WinCareWindowScreenshot -Window $window -Path (Join-Path $ScreenshotDirectory 'desktop-default.png') }
                $state.ResizeWidth=[Math]::Max($window.MinWidth,$window.Width*0.82)
                $state.ResizeHeight=[Math]::Max($window.MinHeight,$window.Height*0.82)
                $window.Width=$state.ResizeWidth
                $window.Height=$state.ResizeHeight
                $state.Stage='Resize'
            }
            'Resize' {
                if ([Math]::Abs($window.ActualWidth-$state.ResizeWidth) -gt 2 -or [Math]::Abs($window.ActualHeight-$state.ResizeHeight) -gt 2) { throw "Desktop resize mismatch: actual $($window.ActualWidth)x$($window.ActualHeight), requested $($state.ResizeWidth)`x$($state.ResizeHeight)." }
                $window.WindowState=[Windows.WindowState]::Maximized
                $state.Stage='Maximized'
            }
            'Maximized' {
                if ($window.WindowState -ne [Windows.WindowState]::Maximized) { throw 'Desktop did not maximize.' }
                $window.WindowState=[Windows.WindowState]::Normal
                $state.Stage='Restored'
            }
            'Restored' {
                if ($window.WindowState -ne [Windows.WindowState]::Normal -or [Math]::Abs($window.ActualWidth-$state.ResizeWidth) -gt 2 -or [Math]::Abs($window.ActualHeight-$state.ResizeHeight) -gt 2) { throw 'Desktop did not restore its resized bounds.' }
                if ($ScreenshotDirectory) {
                    Save-WinCareWindowScreenshot -Window $window -Path (Join-Path $ScreenshotDirectory 'desktop-home.png')
                }
                $settings=$nav.Items | Where-Object { $_.Id -eq 'settings' } | Select-Object -First 1
                if (-not $settings) { throw 'Settings feature is missing from navigation.' }
                $nav.SelectedItem=$settings
                $state.Stage='Settings'
            }
            'Settings' {
                if ($window.FindName('SettingsPanel').Visibility -ne 'Visible') { throw 'Settings panel is not visible.' }
                if ($ScreenshotDirectory) {
                    Save-WinCareWindowScreenshot -Window $window -Path (Join-Path $ScreenshotDirectory 'desktop-settings.png')
                }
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
