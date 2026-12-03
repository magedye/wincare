#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AppRoot,[Parameter(Mandatory)][string]$FixtureRoot,[string]$EngineRoot,
    [string]$ServiceName,[string]$DependentName,[switch]$Appx,[string]$TypeScriptCompiler,[switch]$Preferences,[switch]$Dns)

Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    throw 'Use Windows PowerShell 5.1 in STA.'
}
if (-not $EngineRoot) { $EngineRoot=Join-Path $AppRoot 'Engine/LSDR' }
Import-Module (Join-Path $AppRoot 'Integration/Engine.psm1') -DisableNameChecking
Import-Module (Join-Path $AppRoot 'Integration/Desktop.psm1') -DisableNameChecking
$fixture=Resolve-WinCareLocalPath -Path $FixtureRoot -Directory
$window=New-WinCareWindow -EngineRoot $EngineRoot
$view=@{}
foreach($name in @('Navigation','Results','Input','Other','Collect','PreviewAction','PrepareApproval','ServiceOperation','Evidence')) {
    $view[$name]=$window.FindName($name)
}
$state=@{Index=0;Waiting=$false;Error=$null;Passed=$false;RestoreSettings=@{};Records=[Collections.Generic.List[object]]::new()}
$state.AppxName=$null
$steps=[Collections.Generic.List[hashtable]]::new()
$watch=[Diagnostics.Stopwatch]::StartNew()
$log=Join-Path $fixture 'gui-progress.jsonl'
$go={
    param([string]$Id)
    $view.Navigation.SelectedItem=$view.Navigation.Items | Where-Object Id -ceq $Id | Select-Object -First 1
    if (-not $view.Navigation.SelectedItem -or $view.Navigation.SelectedItem.Id -cne $Id) { throw "Navigation failed: $Id" }
}.GetNewClosure()
$click={
    param([string]$Name='Collect')
    $button=$view[$Name]
    if (-not $button.IsEnabled -or $button.Visibility -ne 'Visible') {throw "Button unavailable: $Name"}
    $button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
}.GetNewClosure()
$select={
    param([string]$Name)
    $view.Results.SelectedItem=$view.Results.Items | Where-Object Name -ceq $Name | Select-Object -First 1
    if (-not $view.Results.SelectedItem) { throw "Missing row: $Name" }
}.GetNewClosure()
$directPreview={
    param([string]$Id,[string]$Target)
    & $go 'action-preview'
    $view.Input.Text=$Id
    $view.Other.Text=$Target
    & $click
}.GetNewClosure()
$apply={
    param([object]$Plan,[string]$Phrase=$Plan.ApproveText)
    & $go 'action-apply'
    $view.Input.Text=$Plan.PlanId
    $view.Other.Text=$Phrase
    & $click
}.GetNewClosure()
$approve={
    & $click 'PrepareApproval'
    & $click
}.GetNewClosure()
$add={
    param([string]$Name,[scriptblock]$Before,[scriptblock]$After={},[string[]]$Status=@('Completed'))
    $steps.Add(@{Name=$Name;Before=$Before;After=$After;Status=$Status})
}

if ($ServiceName) {
    if ($ServiceName -cnotmatch '^WinCare-Qualification-[a-f0-9]{32}$' -or $DependentName -cnotmatch '^WinCare-Dependent-[a-f0-9]{32}$') {
        throw 'Use the dedicated service qualification fixture.'
    }
    $getService={
        Get-CimInstance Win32_Service -Filter ("Name='"+$ServiceName+"'") -OperationTimeoutSec 4 -ErrorAction Stop
    }.GetNewClosure()
    & $add 'Reject a protected Windows service before approval' {
        & $directPreview 'WinCare.Service.Manage' 'Schedule|Stop'
    } {
        if ($view.Results.SelectedItem.Raw.Detail -notmatch 'protected|eligible') {throw 'The protected target rejection was unclear.'}
    } 'Blocked'
    & $add 'Reject the fixture while a dependent service exists' {
        & $directPreview 'WinCare.Service.Manage' "$ServiceName|Start"
    } {
        if ($view.Results.SelectedItem.Raw.Detail -notmatch 'dependency') {throw 'The dependency gate did not explain the rejection.'}
        $dependent=Get-CimInstance Win32_Service -Filter ("Name='"+$DependentName+"'") -OperationTimeoutSec 4 -ErrorAction Stop
        if (-not $dependent -or $dependent.State -ne 'Stopped' -or $dependent.PathName -notlike "*$DependentName") {throw 'The dependent fixture could not be identified.'}
        & (Join-Path ([Environment]::SystemDirectory) 'sc.exe') delete $DependentName | Out-Null
        if ($LASTEXITCODE) {throw 'The dependent fixture could not be removed.'}
    } 'Blocked'
    & $add 'Discover the exact eligible service through Windows services' {
        & $go 'windows-services'; & $click
    } {
        & $select $ServiceName
        if ($view.ServiceOperation.Visibility -ne 'Visible') {throw 'The service menu did not appear.'}
    }
    & $add 'Review a service start without changing its state' {
        $view.ServiceOperation.SelectedItem='Start'; & $click 'PreviewAction'
    } {
        $state.StartPlan=$view.Results.SelectedItem.Raw
        if (-not $state.StartPlan.PlanId -or $state.StartPlan.Target.Name -cne $ServiceName -or
            $state.StartPlan.Target.State -cne 'Stopped' -or $state.StartPlan.Target.ProposedState -cne 'Running') {throw 'Service start preview did not bind its target.'}
    }
    & $add 'Reject a service start without precise approval' {
        & $apply $state.StartPlan 'APPROVE invalid'
    } {if ((& $getService).State -ne 'Stopped') {throw 'The fixture started without approval.'}} 'Blocked'
    & $add 'Start and verify the approved service' { & $apply $state.StartPlan } {
        if ((& $getService).State -ne 'Running') {throw 'The service did not start.'}
    }
    & $add 'Review exact service restart' { & $directPreview 'WinCare.Service.Manage' "$ServiceName|Restart" } {
        $state.BeforeRestart=(& $getService).ProcessId
    }
    & $add 'Restart and verify the fixture process changed' { & $apply $view.Results.SelectedItem.Raw } {
        $after=& $getService
        if ($after.State -ne 'Running' -or $after.ProcessId -eq $state.BeforeRestart) {throw 'The original process did not restart.'}
    }
    & $add 'Review service stop' { & $directPreview 'WinCare.Service.Manage' "$ServiceName|Stop" }
    & $add 'Stop and verify the exact service' { & $apply $view.Results.SelectedItem.Raw } {
        if ((& $getService).State -ne 'Stopped') {throw 'The fixture did not stop.'}
    }
    foreach($mode in @('Disabled','Automatic','Manual')) {
        $op=$mode
        & $add "Review service startup mode $op" ({
            & $directPreview 'WinCare.Service.Manage' "$ServiceName|$op"
        }.GetNewClosure())
        & $add "Apply and verify service startup mode $op" { & $apply $view.Results.SelectedItem.Raw } ({
            $expected=if($op -eq 'Automatic'){'Auto'}else{$op}
            if ((& $getService).StartMode -cne $expected) {throw "Startup mode did not change to $expected."}
            $state.ModeRecovery=$view.Results.SelectedItem.Raw.RecoveryId
        }.GetNewClosure())
    }
    & $add 'Find the audited service recovery record' { & $go 'action-history'; & $click } {
        $view.Results.SelectedItem=$view.Results.Items | Where-Object {$_.Raw.Reference -eq $state.ModeRecovery -and $_.State -eq 'Verified'} | Select-Object -First 1
        if (-not $view.Results.SelectedItem -or $view.Results.SelectedItem.Raw.ActionId -ne 'WinCare.Service.Restore') {throw 'Service recovery was absent from action history.'}
    }
    & $add 'Review previous startup mode restoration' { & $click 'PreviewAction' }
    & $add 'Restore and verify the previous startup mode' { & $apply $view.Results.SelectedItem.Raw } {
        $actual=& $getService
        if ($actual.StartMode -ne 'Auto' -or $actual.State -ne 'Stopped') {throw 'The service recovery did not restore its old state.'}
    }
}

if ($Appx) {
    $manifest=Join-Path $fixture 'AppxManifest.xml'
    $packageName='WinCare.Qualification.'+[guid]::NewGuid().ToString('N').Substring(0,24)
    $application=Join-Path $fixture 'WinCarePackageFixture.exe'
    $currentPackage={
        Get-AppxPackage -Name $packageName -ErrorAction Stop | Where-Object Name -ceq $packageName | Select-Object -First 1
    }.GetNewClosure()
    & $add 'Register and discover the unique task-owned AppX package' {
        if (& $currentPackage) {throw 'The fixture identity is already registered.'}
        Add-Type -Language CSharp -OutputType WindowsApplication -OutputAssembly $application -TypeDefinition 'public static class WinCarePackageFixture { public static void Main() {} }'
        Add-Type -AssemblyName System.Drawing
        foreach($asset in @(@('Store.png',50),@('Small.png',44),@('Square.png',150))) {
            $bitmap=[Drawing.Bitmap]::new($asset[1],$asset[1])
            try { $bitmap.Save((Join-Path $fixture $asset[0]),[Drawing.Imaging.ImageFormat]::Png) } finally {$bitmap.Dispose()}
        }
        $xml=@"
<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
         xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10"
         xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities"
         IgnorableNamespaces="uap rescap">
  <Identity Name="$packageName" Publisher="CN=WinCare Qualification" Version="1.0.0.0" ProcessorArchitecture="x64"/>
  <Properties><DisplayName>WinCare disposable AppX fixture</DisplayName><PublisherDisplayName>WinCare Qualification</PublisherDisplayName><Logo>Store.png</Logo></Properties>
  <Resources><Resource Language="en-us"/></Resources>
  <Dependencies><TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.19041.0" MaxVersionTested="10.0.26100.0"/></Dependencies>
  <Applications>
    <Application Id="Fixture" Executable="WinCarePackageFixture.exe" EntryPoint="Windows.FullTrustApplication">
      <uap:VisualElements DisplayName="WinCare disposable AppX fixture" Description="WinCare disposable AppX fixture"
        Square150x150Logo="Square.png" Square44x44Logo="Small.png" BackgroundColor="transparent"/>
    </Application>
  </Applications>
  <Capabilities><rescap:Capability Name="runFullTrust"/></Capabilities>
</Package>
"@
        [IO.File]::WriteAllText($manifest,$xml,[Text.UTF8Encoding]::new($false))
        $state.AppxName=$packageName
        Add-AppxPackage -Register $manifest -ErrorAction Stop
        $registered=& $currentPackage
        if (-not $registered -or -not $registered.IsDevelopmentMode) {throw 'The exact loose AppX fixture was not registered.'}
        $state.AppxFull=$registered.PackageFullName
        & $go 'applications'; & $click
    } {
        & $select $packageName
        if ($view.Results.SelectedItem.Raw.ActionTarget -cne "AppX|$($state.AppxFull)") {throw 'The application inventory did not bind the fixture identity.'}
    } @('Completed','Partial')
    & $add 'Review the exact current-user AppX identity' {& $click 'PreviewAction'} {
        $state.AppxPlan=$view.Results.SelectedItem.Raw
        if ($state.AppxPlan.Target.FullName -cne $state.AppxFull -or -not $state.AppxPlan.PlanId) {throw 'The AppX review did not bind the fixture.'}
    }
    & $add 'Reject AppX removal without exact approval' {& $apply $state.AppxPlan 'APPROVE invalid'} {
        if (-not (& $currentPackage)) {throw 'The AppX fixture was removed without approval.'}
    } 'Blocked'
    & $add 'Remove the approved AppX package and verify its registration is absent' {& $apply $state.AppxPlan} {
        if ((& $currentPackage) -or -not (Test-Path -LiteralPath $manifest)) {throw 'The AppX registration or original fixture files were not preserved as expected.'}
    }
    & $add 'Reject a stale AppX registration' {& $directPreview 'WinCare.App.RemoveAppx' "AppX|$($state.AppxFull)"} {} 'Blocked'
    & $add 'Reject an installed Windows package before AppX removal' {
        $protected=Get-AppxPackage -PackageTypeFilter Main | Where-Object {$_.Name -like 'Microsoft.*' -and $_.PackageFullName -match '^[A-Za-z0-9_.-]+$'} | Select-Object -First 1
        if (-not $protected) {throw 'A protected Windows package was not found for the read-only refusal check.'}
        & $directPreview 'WinCare.App.RemoveAppx' "AppX|$($protected.PackageFullName)"
    } {} 'Blocked'
    & $add 'Re-register the original fixture and rediscover it in WinCare' {
        Add-AppxPackage -Register $manifest -ErrorAction Stop
        & $go 'applications'; & $click
    } {
        & $select $packageName
        if ((& $currentPackage).PackageFullName -cne $state.AppxFull) {throw 'The original AppX identity did not return.'}
    } @('Completed','Partial')
}

if ($TypeScriptCompiler) {
    $compiler=Resolve-WinCareLocalPath -Path $TypeScriptCompiler
    $node=(Get-Command node.exe -CommandType Application -ErrorAction Stop).Source
    $project=Join-Path $fixture 'typescript'
    $source=Join-Path $project 'main.ts'
    $config=Join-Path $project 'tsconfig.json'
    $cache=Join-Path $project 'tsconfig.tsbuildinfo'
    $compile={
        $process=Start-Process -FilePath $node -ArgumentList ('"{0}" -p "{1}"' -f $compiler,$config) -PassThru -WindowStyle Hidden
        try {
            if (-not $process.WaitForExit(25000)) {$process.Kill();throw 'TypeScript compilation timed out.'}
            if ($process.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $cache)) {throw 'The real TypeScript compiler did not emit the cache.'}
        } finally {$process.Dispose()}
    }.GetNewClosure()
    & $add 'Compile a disposable TypeScript project and discover its genuine cache' {
        $null=New-Item -ItemType Directory -Path $project
        [IO.File]::WriteAllText($source,'export const message: string = "qualification";')
        [IO.File]::WriteAllText($config,'{"compilerOptions":{"incremental":true,"noEmit":true,"types":[]},"files":["main.ts"]}')
        & $compile
        $state.SourceHash=(Get-FileHash -LiteralPath $source).Hash
        $state.ConfigHash=(Get-FileHash -LiteralPath $config).Hash
        $state.CacheHash=(Get-FileHash -LiteralPath $cache).Hash
        & $go 'cleanup-review';$view.Input.Text=$project;& $click
    } {& $select 'tsconfig.tsbuildinfo'}
    & $add 'Review exact TypeScript cache quarantine' {& $click 'PreviewAction'} {
        if ($view.Results.SelectedItem.Raw.Target.Hash -cne $state.CacheHash) {throw 'The compiler cache fingerprint did not match.'}
    }
    & $add 'Quarantine the cache and verify zero bytes reclaimed' {& $approve} {
        $outcome=$view.Results.SelectedItem.Raw
        if ($outcome.ReclaimedBytes -ne 0 -or (Test-Path -LiteralPath $cache)) {throw 'The cache quarantine was not verified.'}
        $state.Custody=Join-Path $project ".wincare-$($outcome.RecoveryId).cache"
        if ((Get-FileHash -LiteralPath $state.Custody).Hash -cne $state.CacheHash) {throw 'The original cache bytes were not retained.'}
    }
    & $add 'Review exact TypeScript cache restoration' {& $click 'PreviewAction'}
    & $add 'Restore the original cache bytes through WinCare' {& $approve} {
        if ((Get-FileHash -LiteralPath $cache).Hash -cne $state.CacheHash -or (Test-Path -LiteralPath $state.Custody)) {throw 'Cache recovery did not restore the exact original file.'}
    }
    & $add 'Review the cache again before testing compiler regeneration' {& $directPreview 'WinCare.Cache.Quarantine' $cache}
    & $add 'Quarantine the same compiler artifact for removal review' {& $approve} {
        $outcome=$view.Results.SelectedItem.Raw
        $state.Custody=Join-Path $project ".wincare-$($outcome.RecoveryId).cache"
        $state.CacheRecovery=$outcome.RecoveryId
    }
    & $add 'Review permanent removal of the retained compiler cache' {& $directPreview 'WinCare.Cache.Purge' $state.CacheRecovery} {
        $state.Purge=$view.Results.SelectedItem.Raw
    }
    & $add 'Remove the approved compiler cache and verify regenerated output' {& $apply $state.Purge} {
        if (Test-Path -LiteralPath $state.Custody) {throw 'The approved retained cache remains.'}
        $state.TsRemoved=$view.Results.SelectedItem.Raw.RemovedAllocationBytes
        & $compile
        if ((Get-FileHash -LiteralPath $source).Hash -cne $state.SourceHash -or (Get-FileHash -LiteralPath $config).Hash -cne $state.ConfigHash) {
            throw 'The compiler source or configuration changed during cache maintenance.'
        }
        $state.TsRegenerated=$true
    }
}

if ($Preferences) {
    $preferenceKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
    foreach($item in @(
        @{Name='Show hidden files';Key='Hidden';Before=1;After=2}
        @{Name='Align taskbar left';Key='TaskbarAl';Before=0;After=1}
    )) {
        $setting=$item
        & $add "Check the approved original $($setting.Key) value" {& $go 'windows-settings'; & $click} ({
            & $select $setting.Name
            if ($view.Results.SelectedItem.Raw.CurrentValue -ne $setting.Before -or
                (Get-ItemPropertyValue -LiteralPath $preferenceKey -Name $setting.Key) -ne $setting.Before) {
                throw 'The current preference does not match owner approval.'
            }
        }.GetNewClosure())
        & $add "Review the approved $($setting.Key) change" {& $click 'PreviewAction'} ({
            $target=$view.Results.SelectedItem.Raw.Target
            if ($target.RegistryValue -cne $setting.Key -or $target.CurrentValue -ne $setting.Before -or
                $target.ProposedValue -ne $setting.After) {throw 'The preference review exceeds owner approval.'}
        }.GetNewClosure())
        & $add "Apply and read back the approved $($setting.Key) value" ({
            $state.RestoreSettings[$setting.Key]=$setting
            & $approve
        }.GetNewClosure()) ({
            if ((Get-ItemPropertyValue -LiteralPath $preferenceKey -Name $setting.Key) -ne $setting.After) {
                throw 'The approved value did not persist.'
            }
        }.GetNewClosure())
        & $add "Review the original $($setting.Key) value for immediate recovery" {& $click 'PreviewAction'} ({
            $target=$view.Results.SelectedItem.Raw.Target
            if ($target.RegistryValue -cne $setting.Key -or $target.ProposedValue -ne $setting.Before) {throw 'Wrong preference recovery target.'}
        }.GetNewClosure())
        & $add "Restore and read back the original $($setting.Key) value" {& $approve} ({
            if ((Get-ItemPropertyValue -LiteralPath $preferenceKey -Name $setting.Key) -ne $setting.Before) {throw 'Original value was not restored.'}
            $state.RestoreSettings.Remove($setting.Key)
        }.GetNewClosure())
    }
}

if ($Dns) {
    & $add 'Find the pinned DNS remediation in Maintenance' {& $go 'maintenance'; & $click} {
        & $select 'Clear DNS Client Cache'
        if ($view.Results.SelectedItem.Raw.ActionId -cne 'WinCare.Lsdr.ClearDns') {throw 'The scoped host DNS action is unavailable.'}
    }
    & $add 'Review the host-wide DNS cache scope' {& $click 'PreviewAction'} {
        $state.DnsPlan=$view.Results.SelectedItem.Raw
        if ($state.DnsPlan.Target.Scope -cne 'Entire local workstation' -or
            $state.DnsPlan.Target.EnginePreview.executionStatus -cne 'Previewed') {throw 'The pinned DNS preview did not bind the approved scope.'}
    }
    & $add 'Reject a DNS flush before exact approval' {& $apply $state.DnsPlan 'APPROVE invalid'} {} 'Blocked'
    & $add 'Execute the one approved DNS flush and verify the DNS Client remains running' {& $apply $state.DnsPlan} {
        if (-not $view.Results.SelectedItem.Raw.Verified -or (Get-Service -Name Dnscache).Status -ne 'Running') {
            throw 'LSDR did not verify the approved DNS flush.'
        }
    }
    & $add 'Link the shell action to the verified DNS engine entry' {& $go 'action-history'; & $click} {
        $related=@($view.Results.Items | Where-Object {$_.Raw.Reference -eq $state.DnsPlan.PlanId})
        if (-not ($related | Where-Object {$_.Name -ceq 'Remediation:LSDR.REM.ClearDnsCache' -and $_.State -ceq 'Completed'}) -or
            -not ($related | Where-Object {$_.Name -ceq 'WinCare.Lsdr.ClearDns' -and $_.State -ceq 'Verified'})) {
            throw 'The two correlated DNS audit entries were not displayed.'
        }
    }
}

$timer=[Windows.Threading.DispatcherTimer]::new()
$timer.Interval=[timespan]::FromMilliseconds(120)
$window.Add_ContentRendered({$timer.Start()}.GetNewClosure())
$timer.Add_Tick({
    try {
        if ($watch.Elapsed.TotalSeconds -gt 540) {throw 'The desktop qualification exceeded its time budget.'}
        if ($state.Index -ge $steps.Count) {$state.Passed=$true;$timer.Stop();$window.Close();return}
        $step=$steps[$state.Index]
        if (-not $state.Waiting) {
            & $step.Before
            if (-not $window.Tag.Active) {throw "Request did not start: $($step.Name)"}
            $state.Waiting=$true
            return
        }
        if ($window.Tag.Active) {return}
        $observed=$window.Tag.Last
        if ($observed.status -notin $step.Status) {
            $detail=if($view.Results.Items.Count){$view.Results.Items[0].Detail}else{$observed.message}
            throw "$($step.Name) returned $($observed.status). $detail"
        }
        & $step.After
        $row=[pscustomobject]@{Step=$step.Name;Status=$observed.status;ElapsedMs=$observed.elapsedMs}
        $state.Records.Add($row)
        [IO.File]::AppendAllText($log,($row | ConvertTo-Json -Compress)+[Environment]::NewLine)
        $state.Index++
        $state.Waiting=$false
    } catch { $state.Error=$_.Exception.Message;$timer.Stop();$window.Close() }
}.GetNewClosure())
if ($steps.Count -eq 0) {throw 'Select a targeted qualification workflow.'}
try { $null=$window.ShowDialog() }
finally {
    foreach($setting in @($state.RestoreSettings.Values)) {
        $actual=Get-ItemPropertyValue -LiteralPath $preferenceKey -Name $setting.Key
        if ($actual -eq $setting.After) {
            Set-ItemProperty -LiteralPath $preferenceKey -Name $setting.Key -Value $setting.Before
            $state['FallbackPreferenceRecovery']=$true
        }
        if ((Get-ItemPropertyValue -LiteralPath $preferenceKey -Name $setting.Key) -ne $setting.Before) {
            $state.Passed=$false
            $state.Error="The approved original $($setting.Key) value could not be restored."
        }
    }
    if ($state.AppxName) {
        $package=& $currentPackage
        if ($package) {
            Remove-AppxPackage -Package $package.PackageFullName -ErrorAction Stop
            if (& $currentPackage) {throw 'The task-owned AppX registration remains after cleanup.'}
        }
    }
}
[pscustomobject]@{Passed=$state.Passed;Error=$state.Error;Steps=$state.Records.ToArray();Policy=(Get-ExecutionPolicy).ToString();
    TsRemovedAllocation=$state['TsRemoved'];TsRegenerated=$state['TsRegenerated'];
    FallbackPreferenceRecovery=[bool]$state['FallbackPreferenceRecovery'];ElapsedMs=$watch.ElapsedMilliseconds} | ConvertTo-Json -Depth 6
if (-not $state.Passed) {exit 1}
