#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking

$script:StartupKey='Software\Microsoft\Windows\CurrentVersion\Run'
$script:ExplorerKey='Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$script:Settings=@(
    @{Id='extensions';Name='Show file extensions';Value='HideFileExt';Choices=@(0,1);MinimumBuild=19045}
    @{Id='hidden-files';Name='Show hidden files';Value='Hidden';Choices=@(1,2);MinimumBuild=19045}
    @{Id='taskbar-left';Name='Align taskbar left';Value='TaskbarAl';Choices=@(0,1);MinimumBuild=22000}
)
$script:ProtectedServices=@('RpcSs','DcomLaunch','RpcEptMapper','EventLog','PlugPlay','Power','SamSs','LSM','ProfSvc','gpsvc','Winmgmt',
    'Schedule','WinDefend','WdNisSvc','Sense','MpsSvc','BFE','Dhcp','Dnscache','NlaSvc','nsi','Netlogon','LanmanWorkstation','CryptSvc','wuauserv','BITS','TrustedInstaller')

function Get-WinCareSettingRecord {
    param([hashtable]$Setting)
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:ExplorerKey,$false)
    try {
        $value=$null
        $wasAbsent=$true
        $supported=[Environment]::OSVersion.Version.Build -ge $Setting.MinimumBuild
        $state=if ($supported) {'Observed'} else {'Unsupported on this build'}
        if ($key -and $Setting.Value -in $key.GetValueNames()) {
            $wasAbsent=$false
            $kind=$key.GetValueKind($Setting.Value)
            if ($kind -eq [Microsoft.Win32.RegistryValueKind]::DWord) { $value=$key.GetValue($Setting.Value) }
            else { $state='Unexpected registry value type';$supported=$false }
        }
        $detail=if ($wasAbsent) {'Default (value absent)'} else {"Current value: $value"}
        $eligible=$supported -and ($wasAbsent -or $value -in $Setting.Choices)
        $proposed=if ($wasAbsent) { $Setting.Choices[0] } elseif ($eligible) { ($Setting.Choices | Where-Object {$_ -ne $value} | Select-Object -First 1) } else { $null }
        $action=if($eligible){if($Setting.Id -eq 'extensions'){'WinCare.Settings.Extensions'}else{'WinCare.Settings.Preference'}}
            elseif($supported){'WinCare.Settings.Preview'}
        [pscustomobject]@{Kind='Explorer setting';Name=$Setting.Name;State=$state;Detail=$detail;Scope='Current user'
            RegistryValue=$Setting.Value;CurrentValue=$value;WasAbsent=$wasAbsent;ProposedValue=$proposed;MinimumBuild=$Setting.MinimumBuild;
            ActionId=$action;ActionTarget=$Setting.Id}
    } finally { if ($key) { $key.Dispose() } }
}

function Set-WinCareExplorerPreference {
    param([object]$Snapshot)
    $setting=$script:Settings | Where-Object {$_.Id -ceq $Snapshot.ActionTarget -and $_.Value -ceq $Snapshot.RegistryValue} | Select-Object -First 1
    if (-not $setting -or [Environment]::OSVersion.Version.Build -lt $setting.MinimumBuild) {throw 'Select an available fixed Explorer preference.'}
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:ExplorerKey,$true)
    if (-not $key) { throw 'The setting is unavailable for the current user.' }
    try {
        $wasAbsent = $Snapshot.PSObject.Properties['WasAbsent'] -and [bool]$Snapshot.WasAbsent
        $restoreAbsent = $Snapshot.PSObject.Properties['RestoreToAbsent'] -and [bool]$Snapshot.RestoreToAbsent
        $names = $key.GetValueNames()
        if ($restoreAbsent) {
            if ($setting.Value -notin $names -or $key.GetValueKind($setting.Value) -ne [Microsoft.Win32.RegistryValueKind]::DWord -or
                $key.GetValue($setting.Value) -ne $Snapshot.CurrentValue) {
                throw 'The preview is stale. The Explorer preference changed.'
            }
            $key.DeleteValue($setting.Value, $false)
            $verified = $setting.Value -notin $key.GetValueNames()
            $detail = if($verified){'The current-user Explorer preference was restored to its original absent state.'}else{'The Explorer preference could not be removed.'}
            return [pscustomobject]@{Verified=$verified;Detail=$detail}
        }
        if ($wasAbsent) {
            if ($setting.Value -in $names) { throw 'The preview is stale. The Explorer preference changed.' }
        }
        else {
            if ($setting.Value -notin $names -or $key.GetValueKind($setting.Value) -ne [Microsoft.Win32.RegistryValueKind]::DWord -or
                $key.GetValue($setting.Value) -ne $Snapshot.CurrentValue -or $Snapshot.CurrentValue -notin $setting.Choices) {
                throw 'The preview is stale. The Explorer preference changed.'
            }
        }
        if ($Snapshot.ProposedValue -notin $setting.Choices -or (-not $wasAbsent -and $Snapshot.CurrentValue -eq $Snapshot.ProposedValue)) {
            throw 'The preview is stale. The Explorer preference changed.'
        }
        $key.SetValue($setting.Value,[int]$Snapshot.ProposedValue,[Microsoft.Win32.RegistryValueKind]::DWord)
        $verified=$key.GetValue($setting.Value) -eq $Snapshot.ProposedValue -and
            $key.GetValueKind($setting.Value) -eq [Microsoft.Win32.RegistryValueKind]::DWord
        $detail=if($verified){'The current-user Explorer preference was saved and verified. Refresh Explorer if needed.'}
            else{'The stored Explorer preference could not be verified.'}
        return [pscustomobject]@{Verified=$verified;Detail=$detail}
    } finally { $key.Dispose() }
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
        ActionId=if($targetState -eq 'Verified local executable' -and $kind -in @('String','ExpandString') -and
            $command.Length -le 260 -and $command -notmatch '[\x00-\x1F]' -and $Name -match '^[^|\\/\x00-\x1F]{1,180}$'){'WinCare.Startup.Remove'};
        ActionTarget=$Name}
}

function Read-WinCareStartupTarget {
    param([Microsoft.Win32.RegistryKey]$Key,[string]$Name)
    if ($Name -notmatch '^[^|\\/\x00-\x1F]{1,180}$') { throw 'Select an exact current-user startup entry.' }
    if (-not $Key -or $Name -cnotin $Key.GetValueNames()) { throw 'The startup entry is no longer present.' }
    $row=Get-WinCareStartupRecord -Name $Name -Key $Key
    $value=$Key.GetValue($Name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    if (-not $row.ActionId -or $value -isnot [string] -or $value.Length -gt 260 -or $value -match '[\x00-\x1F]') {
        throw 'Select a current-user startup entry with a verified local executable and supported value type.'
    }
    return [pscustomobject]@{Name=$row.Name;Executable=$row.Detail;RegistryKind=$row.RegistryKind;PrivateCommand=$value}
}

function Set-WinCareStartupRegistration {
    param([object]$Snapshot,[switch]$Restore)
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:StartupKey,$true)
    if (-not $key) { throw 'The startup entry is no longer accessible.' }
    try {
        if ($Restore) {
            if ($Snapshot.Name -in $key.GetValueNames()) { throw 'Restore blocked because the startup name is already occupied.' }
            $key.SetValue($Snapshot.Name,$Snapshot.PrivateCommand,[Microsoft.Win32.RegistryValueKind]$Snapshot.RegistryKind)
            $actual=$key.GetValue($Snapshot.Name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            $verified=$actual -ceq $Snapshot.PrivateCommand -and $key.GetValueKind($Snapshot.Name).ToString() -ceq $Snapshot.RegistryKind
            $detail=if($verified){'The original startup registration and registry value type were restored.'}
                else{'The restored startup registration could not be verified.'}
        } else {
            $current=Read-WinCareStartupTarget -Key $key -Name $Snapshot.Name
            if ($current.PrivateCommand -cne $Snapshot.PrivateCommand -or $current.RegistryKind -cne $Snapshot.RegistryKind) {
                throw 'The preview is stale. The startup registration changed.'
            }
            $key.DeleteValue($Snapshot.Name,$true)
            $verified=$Snapshot.Name -notin $key.GetValueNames()
            $detail=if($verified){'The current-user Run registration is absent. Its original value is retained for recovery.'}
                else{'The startup registration is still present. Review its current state before continuing.'}
        }
        return [pscustomobject]@{Verified=$verified;Detail=$detail}
    } finally { $key.Dispose() }
}

function Test-WinCareStartupRecovery {
    param([object]$Snapshot)
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:StartupKey,$false)
    if (-not $key) { throw 'The startup entry is no longer accessible.' }
    try {
        if ($Snapshot.Name -in $key.GetValueNames()) { throw 'Restore blocked because the startup name is already occupied.' }
        if ($Snapshot.PrivateCommand -notmatch '^\s*(?:"(?<exe>[^"]+\.exe)"|(?<exe>[^\s"]+\.exe))(?:\s|$)') {
            throw 'Select a startup recovery record with a verified local executable.'
        }
        $null=Resolve-WinCareLocalPath -Path ([Environment]::ExpandEnvironmentVariables($Matches.exe))
    } finally { $key.Dispose() }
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
        ActionId=if(-not $protected -and $Service.StartName -match '^(?:NT AUTHORITY\\)?Local ?Service$' -and
            $Service.ServiceType -eq 'Own Process' -and $Service.Name -match '^[\w.-]{1,128}$'){'WinCare.Service.Manage'};
        ActionTarget=$Service.Name}
}

function Get-WinCareServiceTarget {
    param([string]$Name)
    if ($Name -notmatch '^[\w.-]{1,128}$') { throw 'Select an exact local service name.' }
    $service=Get-CimInstance Win32_Service -Filter ("Name='"+$Name+"'") -OperationTimeoutSec 4 -ErrorAction Stop
    if (-not $service) { throw 'The service is no longer available.' }
    $record=Get-WinCareServiceRecord $service
    if (-not $record.ActionId -or $service.State -notin @('Running','Stopped') -or $service.StartMode -notin @('Auto','Manual','Disabled') -or
        $service.PathName -notmatch '^\s*(?:"(?<exe>[^"]+\.exe)"|(?<exe>[^\s"]+\.exe))(?:\s|$)') {
        throw 'Select an eligible standalone Local Service registration in a stable state.'
    }
    $path=Resolve-WinCareLocalPath -Path ([Environment]::ExpandEnvironmentVariables($Matches.exe))
    if ($path.StartsWith($env:WINDIR.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) {
        throw 'A protected Windows service cannot be selected for change.'
    }
    $registry=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Services\$Name",$false)
    if (-not $registry) { throw 'The service is no longer accessible.' }
    try {
        if ($registry.GetValue('LaunchProtected',0) -ne 0 -or $registry.GetValue('DelayedAutoStart',0) -ne 0 -or
            $registry.GetSubKeyNames() -contains 'TriggerInfo') {
            throw 'A protected, triggered, or delayed-start service cannot be selected for change.'
        }
    } finally {$registry.Dispose()}
    $controller=Get-Service -Name $Name -ErrorAction Stop
    try {
        if ($controller.DependentServices.Count -ne 0 -or $controller.ServicesDependedOn.Count -ne 0) {
            throw 'A protected dependency boundary prevents changing this service.'
        }
        if ($service.State -eq 'Running' -and -not $controller.CanStop) { throw 'Select a service that accepts stop requests.' }
    } finally {$controller.Dispose()}
    $file=Get-Item -LiteralPath $path -Force -ErrorAction Stop
    if ($file.Length -gt 128MB) { throw 'Select a supported service executable up to 128 MiB.' }
    $sha=[Security.Cryptography.SHA256]::Create()
    try {
        $identity=($service.Name,$service.PathName,$service.StartName,$path,(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash) -join [char]0
        $hash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($identity))).Replace('-','')
    } finally {$sha.Dispose()}
    $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    return [pscustomobject]@{Name=$service.Name;DisplayName=$service.DisplayName;Executable=$path;RegistrationHash=$hash;
        State=[string]$service.State;StartupMode=[string]$service.StartMode;DependentServices=@();RequiredServices=@();
        Elevated=$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)}
}

function Get-WinCareServiceReview {
    param([string]$Target)
    if ($Target -notmatch '^(?<name>[\w.-]{1,128})\|(?<operation>Start|Stop|Restart|Automatic|Manual|Disabled)$') {
        throw 'Select one service and a supported service operation.'
    }
    $operation=$Matches.operation
    $snapshot=Get-WinCareServiceTarget -Name $Matches.name
    $state=$snapshot.State
    $mode=$snapshot.StartupMode
    switch ($operation) {
        'Start' { if ($state -ne 'Stopped' -or $mode -eq 'Disabled') {throw 'Select a stopped, enabled service.'}; $state='Running' }
        'Stop' { if ($state -ne 'Running') {throw 'Select a running service.'}; $state='Stopped' }
        'Restart' { if ($state -ne 'Running' -or $mode -eq 'Disabled') {throw 'Select a running, enabled service.'} }
        'Automatic' { $mode='Auto' }
        'Manual' { $mode='Manual' }
        'Disabled' { if ($state -ne 'Stopped') {throw 'Stop the service before disabling its startup.'}; $mode='Disabled' }
    }
    if ($operation -ne 'Restart' -and $state -eq $snapshot.State -and $mode -eq $snapshot.StartupMode) {
        throw 'The service is already in the requested state.'
    }
    $snapshot | Add-Member -NotePropertyMembers @{Operation=$operation;ProposedState=$state;ProposedMode=$mode}
    return $snapshot
}

function Set-WinCareServiceState {
    param([object]$Snapshot)
    $fresh=Get-WinCareServiceTarget -Name $Snapshot.Name
    if (-not $fresh.Elevated) { throw 'Select an elevated WinCare session for this exact service action.' }
    if ($fresh.RegistrationHash -cne $Snapshot.RegistrationHash -or $fresh.State -cne $Snapshot.State -or
        $fresh.StartupMode -cne $Snapshot.StartupMode) { throw 'The preview is stale. The service registration or state changed.' }
    $controller=Get-Service -Name $fresh.Name -ErrorAction Stop
    $detail='The service operation could not be verified. Inspect the current service state before retrying.'
    try {
        if ($fresh.State -eq 'Running' -and ($Snapshot.ProposedState -eq 'Stopped' -or $Snapshot.Operation -eq 'Restart')) {
            Stop-Service -InputObject $controller -ErrorAction Stop
            $controller.WaitForStatus([ServiceProcess.ServiceControllerStatus]::Stopped,[timespan]::FromSeconds(10))
        }
        if ($fresh.StartupMode -ne $Snapshot.ProposedMode) {
            $type=if($Snapshot.ProposedMode -eq 'Auto'){'Automatic'}else{$Snapshot.ProposedMode}
            Set-Service -Name $fresh.Name -StartupType $type -ErrorAction Stop
        }
        if ($Snapshot.ProposedState -eq 'Running' -and ($fresh.State -eq 'Stopped' -or $Snapshot.Operation -eq 'Restart')) {
            Start-Service -InputObject $controller -ErrorAction Stop
            $controller.WaitForStatus([ServiceProcess.ServiceControllerStatus]::Running,[timespan]::FromSeconds(10))
        }
    } catch {
        return [pscustomobject]@{Verified=$false;Detail=$detail}
    } finally {$controller.Dispose()}
    try {
        $actual=Get-WinCareServiceTarget -Name $fresh.Name
        $verified=$actual.RegistrationHash -ceq $fresh.RegistrationHash -and $actual.State -ceq $Snapshot.ProposedState -and
            $actual.StartupMode -ceq $Snapshot.ProposedMode
        if ($verified) { $detail='The exact service running state and startup mode were verified.' }
        return [pscustomobject]@{Verified=$verified;Detail=$detail}
    } catch { return [pscustomobject]@{Verified=$false;Detail=$detail} }
}

function Test-WinCareTaskOwner {
    param([string]$Account)
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        if ($Account -in @($identity.Name,$identity.User.Value)) { return $true }
        return $identity.Name -eq "$env:COMPUTERNAME\$env:USERNAME" -and $Account -in @($env:USERNAME,".\$env:USERNAME")
    } finally { $identity.Dispose() }
}

function Get-WinCareTaskRecord {
    param([object]$Task)
    $protected=$Task.TaskPath.StartsWith('\Microsoft\',[StringComparison]::OrdinalIgnoreCase) -or
        $Task.Principal.UserId -match '(?i)^(SYSTEM|LOCAL SERVICE|NETWORK SERVICE|S-1-5-(18|19|20))$' -or
        $Task.Principal.RunLevel -ne 'Limited' -or [bool]$Task.Principal.GroupId -or $Task.Principal.LogonType -ne 'Interactive' -or
        -not (Test-WinCareTaskOwner -Account $Task.Principal.UserId)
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
        Protected=$protected;ActionId=if(-not $protected -and $Task.State -in @('Ready','Disabled') -and ($Task.TaskPath+$Task.TaskName) -match '^[^*?\[\]|\x00-\x1F]{1,220}$'){'WinCare.Task.Toggle'};
        ActionTarget=$Task.TaskPath+$Task.TaskName}
}

function Get-WinCareTaskTarget {
    param([string]$Target,[switch]$Verify)
    if ($Target -notmatch '^\\[^*?\[\]|\x00-\x1F]{1,219}$') { throw 'Select an exact scheduled task path and name.' }
    $offset=$Target.LastIndexOf('\')
    $path=$Target.Substring(0,$offset+1)
    $name=$Target.Substring($offset+1)
    if (-not $name) { throw 'Select an exact scheduled task path and name.' }
    $tasks=@(Get-ScheduledTask -TaskPath $path -TaskName $name -ErrorAction Stop | Where-Object {$_.TaskName -ceq $name -and $_.TaskPath -ceq $path})
    if ($tasks.Count -ne 1) { throw 'The task is no longer available.' }
    $task=$tasks[0]
    $record=Get-WinCareTaskRecord $task
    if ($record.Protected -or (-not $Verify -and -not $record.ActionId)) {
        throw 'Select a disabled or ready interactive task owned by the current user. Protected tasks are excluded.'
    }
    [xml]$xml=Export-ScheduledTask -InputObject $task -ErrorAction Stop
    $ns=[Xml.XmlNamespaceManager]::new($xml.NameTable)
    $ns.AddNamespace('task',$xml.DocumentElement.NamespaceURI)
    $enabled=$xml.SelectSingleNode('/task:Task/task:Settings/task:Enabled',$ns)
    if ($enabled) { $null=$enabled.ParentNode.RemoveChild($enabled) }
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $hash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($xml.OuterXml))).Replace('-','') }
    finally { $sha.Dispose() }
    return [pscustomobject]@{Task=$task;Review=[pscustomobject]@{Name=$name;Path=$Target;Enabled=$record.Enabled;
        ProposedEnabled=(-not $record.Enabled);DefinitionHash=$hash;Triggers=$record.Triggers;Actions=$record.Actions}}
}

function Set-WinCareTaskEnabled {
    param([object]$Snapshot)
    $target=Get-WinCareTaskTarget -Target $Snapshot.Path
    if ($target.Review.Enabled -ne $Snapshot.Enabled -or $target.Review.DefinitionHash -cne $Snapshot.DefinitionHash) {
        throw 'The preview is stale. The scheduled task changed.'
    }
    if ($Snapshot.ProposedEnabled) { $target.Task | Enable-ScheduledTask -ErrorAction Stop | Out-Null }
    else { $target.Task | Disable-ScheduledTask -ErrorAction Stop | Out-Null }
    $after=(Get-WinCareTaskTarget -Target $Snapshot.Path -Verify).Review
    $verified=$after.Enabled -eq $Snapshot.ProposedEnabled -and $after.DefinitionHash -ceq $Snapshot.DefinitionHash
    $detail=if($verified){'The exact scheduled task enabled state was verified.'}else{'The scheduled task final state could not be verified.'}
    return [pscustomobject]@{Verified=$verified;Detail=$detail}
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
    param([object]$Snapshot,[switch]$Terminate)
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
            $process.MainModule.FileName -ine $fresh.Executable -or $process.HasExited -or $process.MainWindowHandle -eq [IntPtr]::Zero) {
            throw 'The process observation is stale or the application is outside the current interactive session.'
        }
        if ($Terminate) {
            $process.Kill()
            $exited=$process.WaitForExit(6000)
            $detail=if($exited){'The exact process was terminated and its exit verified.'}
                else{'The process exit could not be confirmed within six seconds.'}
            return [pscustomobject]@{Verified=$exited;Detail=$detail;CloseRequested=$false}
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
        {$_ -in @('WinCare.Process.Close','WinCare.Process.Terminate')} {
            $review=Get-WinCareProcessReview -Target $Target
            if (-not $review.GracefulWindowAvailable) { throw 'Select an eligible application that has a main window.' }
            return $review
        }
        'WinCare.Startup.Remove' {
            $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:StartupKey,$false)
            try {
                return (Read-WinCareStartupTarget -Name $Target -Key $key)
            } finally { if($key){$key.Dispose()} }
        }
        {$_ -in @('WinCare.Settings.Preview','WinCare.Settings.Extensions','WinCare.Settings.Preference')} {
            $setting=$script:Settings | Where-Object {$_.Id -ceq $Target} | Select-Object -First 1
            if (-not $setting) { throw 'Select a supported Windows setting.' }
            $record=Get-WinCareSettingRecord -Setting $setting
            if (-not $record.ActionId) { throw 'The setting is unavailable on this build or has an unexpected value type.' }
            if ($Id -cne 'WinCare.Settings.Preview' -and $record.ActionId -cne $Id) { throw 'Select a supported Explorer preference and its current setting.' }
            return $record
        }
        'WinCare.Service.Restart' {
            if ($Target -notmatch '^[\w.-]{1,128}$') { throw 'Select an exact service name.' }
            $service=Get-CimInstance Win32_Service -Filter ("Name='"+$Target+"'") -OperationTimeoutSec 4 -ErrorAction Stop
            if (-not $service) { throw 'The service is no longer available.' }
            $record=Get-WinCareServiceRecord $service
            if ($record.Protected) { throw 'A protected Windows service cannot be selected for change.' }
            $controller=Get-Service -Name $Target -ErrorAction Stop
            try {
                $record | Add-Member -NotePropertyName DependentServices -NotePropertyValue @($controller.DependentServices | ForEach-Object {$_.Name})
                $record | Add-Member -NotePropertyName RequiredServices -NotePropertyValue @($controller.ServicesDependedOn | ForEach-Object {$_.Name})
            } finally { $controller.Dispose() }
            return $record
        }
        'WinCare.Service.Manage' { return (Get-WinCareServiceReview -Target $Target) }
        'WinCare.Task.Toggle' {
            return (Get-WinCareTaskTarget -Target $Target).Review
        }
    }
    throw 'Select a registered Windows action.'
}

Export-ModuleMember -Function Get-WinCareManagementInventory,Get-WinCareWindowsActionReview,Close-WinCareApplication,
    Set-WinCareStartupRegistration,Test-WinCareStartupRecovery,Set-WinCareTaskEnabled,Set-WinCareExplorerPreference,
    Get-WinCareServiceTarget,Set-WinCareServiceState
