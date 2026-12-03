#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking

$script:StartupKey='Software\Microsoft\Windows\CurrentVersion\Run'
$script:ExplorerKey='Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$script:Settings=@(
    @{Id='extensions';Name='Show file extensions';Value='HideFileExt';Desired=0;MinimumBuild=19045}
    @{Id='hidden-files';Name='Show hidden files';Value='Hidden';Desired=1;MinimumBuild=19045}
    @{Id='taskbar-left';Name='Align taskbar left';Value='TaskbarAl';Desired=0;MinimumBuild=22000}
)
$script:ProtectedServices=@('RpcSs','DcomLaunch','RpcEptMapper','EventLog','PlugPlay','Power','SamSs','LSM','ProfSvc','gpsvc','Winmgmt',
    'Schedule','WinDefend','WdNisSvc','Sense','MpsSvc','BFE','Dhcp','Dnscache','NlaSvc','nsi','Netlogon','LanmanWorkstation','CryptSvc','wuauserv','BITS','TrustedInstaller')

function Get-WinCareSettingRecord {
    param([hashtable]$Setting)
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:ExplorerKey,$false)
    try {
        $value=$null
        $supported=[Environment]::OSVersion.Version.Build -ge $Setting.MinimumBuild
        $state=if ($supported) {'Observed'} else {'Unsupported on this build'}
        if ($key -and $Setting.Value -in $key.GetValueNames()) {
            $kind=$key.GetValueKind($Setting.Value)
            if ($kind -eq [Microsoft.Win32.RegistryValueKind]::DWord) { $value=$key.GetValue($Setting.Value) }
            else { $state='Unexpected registry value type';$supported=$false }
        }
        $detail=if ($null -eq $value) {'Not set or unavailable'} else {"Current value: $value"}
        [pscustomobject]@{Kind='Explorer setting';Name=$Setting.Name;State=$state;Detail=$detail;Scope='Current user'
            RegistryValue=$Setting.Value;CurrentValue=$value;ProposedValue=$Setting.Desired;MinimumBuild=$Setting.MinimumBuild
            ActionId=if($supported){'WinCare.Settings.Preview'};ActionTarget=$Setting.Id}
    } finally { if ($key) { $key.Dispose() } }
}

function Get-WinCareStartupRecord {
    param([object]$Key,[string]$Name)
    $kind=$Key.GetValueKind($Name)
    $command=$Key.GetValue($Name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $executable=$null
    $targetState='Unresolved'
    if ($command -is [string] -and $command -match '^\s*(?:"(?<exe>[^"]+\.exe)"|(?<exe>[^\s"]+\.exe))(?:\s|$)') {
        $expanded=[Environment]::ExpandEnvironmentVariables($Matches.exe)
        try { $executable=[IO.Path]::GetFileName($expanded) } catch { $executable=$null }
        if ($expanded -match '^[A-Za-z]:[\\/]' -and $expanded.Substring(2) -notmatch '[:?*]') {
            try { $null=Resolve-WinCareLocalPath -Path $expanded; $targetState='Verified local executable' }
            catch { $targetState='Missing or inaccessible local executable' }
        }
    }
    [pscustomobject]@{Kind='Startup entry';Name=$Name;Source='Current-user Run registry';State=$targetState;Detail=$executable
        RegistryKind=[string]$kind;EnabledState='Entry present; Windows enablement not inferred';Arguments='Omitted'
        ActionId=if($kind -in @('String','ExpandString') -and $Name -match '^[^|\\/\x00-\x1F]{1,180}$'){'WinCare.Startup.Remove'};ActionTarget=$Name}
}

function Get-WinCareServiceRecord {
    param([object]$Service)
    $protected=$Service.Name -in $script:ProtectedServices -or $Service.ServiceType -match 'Driver' -or
        $Service.PathName -match '(?i)\\Windows\\(?:System32|SysWOW64)\\'
    $exe=$null
    if ($Service.PathName -match '^\s*(?:"(?<exe>[^"]+\.exe)"|(?<exe>[^\s"]+\.exe))(?:\s|$)') {
        try { $exe=[IO.Path]::GetFileName($Matches.exe) } catch { $exe=$null }
    }
    [pscustomobject]@{Kind='Windows service';Name=$Service.Name;State=$Service.State;Detail=$Service.DisplayName
        StartupMode=$Service.StartMode;Executable=$exe;ProcessId=$Service.ProcessId;Protected=$protected
        ActionId=if(-not $protected -and $Service.Name -match '^[\w.-]{1,128}$'){'WinCare.Service.Restart'};ActionTarget=$Service.Name}
}

function Get-WinCareTaskRecord {
    param([object]$Task)
    $protected=$Task.TaskPath.StartsWith('\Microsoft\',[StringComparison]::OrdinalIgnoreCase) -or
        $Task.Principal.UserId -match '(?i)^(SYSTEM|LOCAL SERVICE|NETWORK SERVICE|S-1-5-(18|19|20))$' -or
        $Task.Principal.RunLevel -eq 'Highest' -or [bool]$Task.Principal.GroupId
    $enabled=[bool]$Task.Settings.Enabled
    $triggers=@(foreach ($trigger in $Task.Triggers) {
        if ($trigger -isnot [Microsoft.Management.Infrastructure.CimInstance]) {continue}
        $start=$trigger.CimInstanceProperties['StartBoundary']
        [pscustomobject]@{Type=$trigger.CimClass.CimClassName;StartBoundary=if($start){$start.Value}}
    })
    $actions=@(foreach ($action in $Task.Actions) {
        if ($action -isnot [Microsoft.Management.Infrastructure.CimInstance]) {continue}
        $executable=$action.CimInstanceProperties['Execute']
        $name=$null
        if ($executable -and $executable.Value) {
            try {$name=[IO.Path]::GetFileName([string]$executable.Value)}catch{$name=$null}
        }
        [pscustomobject]@{Type=$action.CimClass.CimClassName;Executable=$name}
    })
    [pscustomobject]@{Kind='Scheduled task';Name=$Task.TaskName;State=[string]$Task.State;Detail=$Task.TaskPath
        Enabled=$enabled;PrincipalType=[string]$Task.Principal.LogonType;RunLevel=[string]$Task.Principal.RunLevel
        Triggers=$triggers;Actions=$actions
        Protected=$protected;ActionId=if(-not $protected -and ($Task.TaskPath+$Task.TaskName) -match '^[^*?\[\]|\x00-\x1F]{1,220}$'){'WinCare.Task.Toggle'};
        ActionTarget=$Task.TaskPath+$Task.TaskName}
}

function Get-WinCareManagementInventory {
    param([ValidateSet('Startup','Tasks','Services','Settings')][string]$Scope)
    $maximum=500
    $records=@(switch ($Scope) {
        'Settings' { foreach($setting in $script:Settings){Get-WinCareSettingRecord -Setting $setting} }
        'Startup' {
            $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:StartupKey,$false)
            if($key) {
                try { foreach ($name in @($key.GetValueNames() | Select-Object -First $maximum)) {if($name){Get-WinCareStartupRecord -Key $key -Name $name}} }
                finally { $key.Dispose() }
            }
        }
        'Tasks' { foreach ($task in @(Get-ScheduledTask -ErrorAction Stop | Select-Object -First $maximum)){Get-WinCareTaskRecord $task} }
        'Services' { foreach ($service in @(Get-CimInstance Win32_Service -OperationTimeoutSec 8 -ErrorAction Stop | Select-Object -First $maximum)){Get-WinCareServiceRecord $service} }
    })
    $detail=switch($Scope) {
        'Startup' {'Current-user Run entries. Startup folders and machine-wide entries remain available in Inspector evidence.'}
        'Settings' {'Fixed Explorer and Windows 11 taskbar preferences for the current user.'}
        default {'Local Windows provider. At most 500 records are returned.'}
    }
    $status=if($records.Count -ge $maximum){'Partial'}else{'Complete'}
    [pscustomobject]@{records=$records;coverage=@([pscustomobject]@{Source=$Scope;Status=$status;Count=$records.Count;Message=$detail})}
}

function Get-WinCareProcessReview {
    param([string]$Target)
    if ($Target -notmatch '^(?<number>[1-9][0-9]{0,9})\|(?<time>[0-9T:.Z+-]{16,35})$') { throw 'Select a current process with a creation timestamp.' }
    $number=0
    $creation=[datetimeoffset]::MinValue
    if (-not [int]::TryParse($Matches.number,[ref]$number) -or
        -not [datetimeoffset]::TryParse($Matches.time,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal,[ref]$creation) -or
        $number -in @(4,$PID)) { throw 'Select an eligible current process.' }
    $process=Get-CimInstance Win32_Process -Filter "ProcessId=$number" -OperationTimeoutSec 4 -ErrorAction Stop
    if (-not $process -or -not $process.CreationDate -or
        ([datetime]$process.CreationDate).ToUniversalTime().Ticks -ne $creation.UtcDateTime.Ticks) {
        throw 'The process observation is stale or its identity cannot be confirmed.'
    }
    $owner=Invoke-CimMethod -InputObject $process -MethodName GetOwnerSid -OperationTimeoutSec 4 -ErrorAction Stop
    $sameUser=$owner.ReturnValue -eq 0 -and $owner.Sid -eq [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $path=$null
    if ($process.ExecutablePath) {
        try { $path=Resolve-WinCareLocalPath -Path $process.ExecutablePath } catch { $path=$null }
    }
    $current=[Diagnostics.Process]::GetCurrentProcess()
    try { $session=$current.SessionId } finally { $current.Dispose() }
    if (-not $sameUser -or -not $path -or $process.SessionId -eq 0 -or $process.SessionId -ne $session -or
        $path.StartsWith($env:WINDIR.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase) -or
        $process.Name -match '^(powershell|pwsh|cmd|csrss|services|lsass|winlogon|wininit|smss|explorer|msmpeng|mssense)\.exe$') {
        throw 'The process is protected or its current-user ownership is unverified.'
    }
    $signatureStatus='Unavailable'
    try { $signatureStatus=[string](Get-AuthenticodeSignature -LiteralPath $path -ErrorAction Stop).Status }
    catch { $signatureStatus='Unavailable' }
    $hasWindow=$false
    try {
        $live=Get-Process -Id $number -ErrorAction Stop
        try { $hasWindow=$live.MainWindowHandle -ne [IntPtr]::Zero }
        finally { $live.Dispose() }
    } catch { $hasWindow=$false }
    [pscustomobject]@{Name=$process.Name;ProcessId=$number;CreationUtc=$creation.UtcDateTime.ToString('o');
        ParentProcessId=$process.ParentProcessId;WorkingSetBytes=$process.WorkingSetSize;Executable=$path
        Authenticode=$signatureStatus;GracefulWindowAvailable=$hasWindow;CurrentUser=$true;Protected=$false}
}

function Close-WinCareApplication {
    param([object]$Snapshot)
    $fresh=Get-WinCareProcessReview -Target "$($Snapshot.ProcessId)|$($Snapshot.CreationUtc)"
    if ($fresh.Executable -ine $Snapshot.Executable -or -not $fresh.GracefulWindowAvailable) {
        throw 'The process observation is stale or the application no longer has a main window.'
    }
    $process=Get-Process -Id $fresh.ProcessId -ErrorAction Stop
    $current=[Diagnostics.Process]::GetCurrentProcess()
    try {
        # Open and hold the process handle while checking identity and waiting for this exact instance.
        $null=$process.Handle
        $observed=[datetimeoffset]::Parse($fresh.CreationUtc).UtcDateTime
        $actual=$process.StartTime.ToUniversalTime()
        if ([Math]::Abs($actual.Ticks-$observed.Ticks) -gt 9 -or $process.SessionId -ne $current.SessionId -or
            $process.MainModule.FileName -ine $fresh.Executable -or $process.HasExited) {
            throw 'The process observation is stale or the application is outside the current interactive session.'
        }
        $sent=$process.CloseMainWindow()
        $closed=$sent -and $process.WaitForExit(6000)
        $message=if ($closed) {'The application received a close request and the exact process exited.'}
            elseif($sent){'The application did not exit within six seconds. Check for a prompt in the application.'}
            else{'The application did not accept the close request.'}
        return [pscustomobject]@{Verified=$closed;Detail=$message;CloseRequested=$sent;Bytes=$null;ReclaimedBytes=$null;RecoveryId=$null}
    } finally {
        $process.Dispose()
        $current.Dispose()
    }
}

function Get-WinCareWindowsActionReview {
    param([string]$Id,[string]$Target)
    switch ($Id) {
        'WinCare.Process.Close' {
            $review=Get-WinCareProcessReview -Target $Target
            if (-not $review.GracefulWindowAvailable) { throw 'Select an eligible application that has a main window.' }
            return $review
        }
        'WinCare.Process.Terminate' { return (Get-WinCareProcessReview -Target $Target) }
        'WinCare.Startup.Remove' {
            if ($Target -notmatch '^[^|\\/\x00-\x1F]{1,180}$') { throw 'Select an exact current-user startup entry.' }
            $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:StartupKey,$false)
            try {
                if (-not $key -or $Target -cnotin $key.GetValueNames()) { throw 'The startup entry is no longer present.' }
                $record=Get-WinCareStartupRecord -Name $Target -Key $key
                if (-not $record.ActionId) { throw 'The startup value type is unsupported.' }
                return $record
            } finally { if($key){$key.Dispose()} }
        }
        'WinCare.Settings.Preview' {
            $setting=$script:Settings | Where-Object {$_.Id -ceq $Target} | Select-Object -First 1
            if (-not $setting) { throw 'Select a supported Windows setting.' }
            $record=Get-WinCareSettingRecord -Setting $setting
            if (-not $record.ActionId) { throw 'The setting is unavailable on this build or has an unexpected value type.' }
            return $record
        }
        'WinCare.Service.Restart' {
            if ($Target -notmatch '^[\w.-]{1,128}$') { throw 'Select an exact service name.' }
            $service=Get-CimInstance Win32_Service -Filter ("Name='"+$Target+"'") -OperationTimeoutSec 4 -ErrorAction Stop
            if (-not $service) { throw 'The service is no longer available.' }
            $record=Get-WinCareServiceRecord $service
            if ($record.Protected) { throw 'A protected Windows service cannot be selected for change.' }
            $controller=Get-Service -Name $Target -ErrorAction Stop
            $record | Add-Member -NotePropertyName DependentServices -NotePropertyValue @($controller.DependentServices | ForEach-Object {$_.Name})
            $record | Add-Member -NotePropertyName RequiredServices -NotePropertyValue @($controller.ServicesDependedOn | ForEach-Object {$_.Name})
            return $record
        }
        'WinCare.Task.Toggle' {
            if ($Target -notmatch '^\\[^*?\[\]|\x00-\x1F]{1,219}$') { throw 'Select an exact scheduled task path and name.' }
            $offset=$Target.LastIndexOf('\')
            $path=$Target.Substring(0,$offset+1)
            $name=$Target.Substring($offset+1)
            $task=Get-ScheduledTask -TaskPath $path -TaskName $name -ErrorAction Stop | Where-Object {$_.TaskName -ceq $name -and $_.TaskPath -ceq $path}
            if (@($task).Count -ne 1 -or -not $task) { throw 'The task is no longer available.' }
            $record=Get-WinCareTaskRecord $task
            if ($record.Protected) { throw 'A protected Windows task cannot be selected for change.' }
            try {
                $info=Get-ScheduledTaskInfo -InputObject $task -ErrorAction Stop
                $record | Add-Member -NotePropertyName LastResult -NotePropertyValue $info.LastTaskResult
            } catch { $record | Add-Member -NotePropertyName LastResult -NotePropertyValue 'Unavailable' }
            return $record
        }
    }
    throw 'Select a registered Windows action.'
}

Export-ModuleMember -Function Get-WinCareManagementInventory,Get-WinCareWindowsActionReview,Close-WinCareApplication
