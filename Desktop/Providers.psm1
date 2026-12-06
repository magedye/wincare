#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'InstallerApps.psm1') -DisableNameChecking

function Get-WinCareWorkspace {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root)
    $rootPath=Resolve-WinCareLocalPath -Path $Root -Directory
    if ($rootPath -eq [IO.Path]::GetPathRoot($rootPath)) { throw 'Select a workspace folder rather than a drive root.' }
    $rootPath=$rootPath.TrimEnd('\','/')
    $artifacts='coverage','.coverage','.pytest_cache','htmlcov','.nyc_output'
    $caches='node_modules','.venv','.cache','.pnpm-store','npm-cache','pip-cache','uv-cache','__pycache__'
    $excluded='credentials','secrets','.git','.ssh','.aws','.azure','.kube','.gnupg','.docker','.codex','CredentialManager'
    $dirNames=$rootPath.Split('\')
    foreach ($entry in $dirNames) {
        if ($entry -in $excluded) { throw 'Credential and private data folders cannot be inspected.' }
    }

    $folders=[Collections.Generic.Queue[object]]::new()
    $folders.Enqueue(@{Path=$rootPath; Depth=0; Group=$null; TopDirectory=$null})
    $rows=[Collections.Generic.List[object]]::new()
    $topDirectories=[Collections.Generic.List[object]]::new()
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $visited=0; $skipped=0; $failures=0; $boundary=0; $bytes=0L
    while ($folders.Count -and $visited -lt 20000 -and $watch.Elapsed.TotalSeconds -lt 8) {
        $folder=$folders.Dequeue()
        try {
            $dirInfo=[IO.DirectoryInfo]::new($folder.Path)
            if (($dirInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { $skipped++; continue }
            $files=$dirInfo.EnumerateFileSystemInfos().GetEnumerator()
            try {
                while ($visited -lt 20000 -and $watch.Elapsed.TotalSeconds -lt 8 -and $files.MoveNext()) {
                    $item=$files.Current
                    $visited++
                    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Name -in $excluded) { $skipped++; continue }
                    $isFolder=$item -is [IO.DirectoryInfo]
                    $group=$folder.Group
                    $topDirectory=$folder.TopDirectory
                    if ($isFolder -and $folder.Depth -eq 0) {
                        $topDirectory=[pscustomobject]@{Kind='Workspace directory';Name=$item.Name;Source='Workspace inventory';State='Measured'
                            ObservedBytes=0L;Files=0}
                        $topDirectories.Add($topDirectory)
                    }
                    if ($null -eq $group -and ($item.Name -in $artifacts -or ($isFolder -and $item.Name -in $caches))) {
                        $group=[pscustomobject]@{
                            Kind=if ($item.Name -in $artifacts) {'Test artifact'} else {'Developer cache'}
                            Name=$item.Name; Source='Workspace inventory'; State='Candidate'; Detail=$item.FullName.Substring($rootPath.Length+1)
                            ObservedBytes=0L; Files=0; Partial=$false
                        }
                        $rows.Add($group)
                    }
                    if ($isFolder) {
                        if ($folder.Depth -lt 3 -and $folders.Count -lt 1000) {
                            $folders.Enqueue(@{Path=$item.FullName; Depth=$folder.Depth+1; Group=$group; TopDirectory=$topDirectory})
                        } else {
                            $boundary++
                            if ($group) {$group.Partial=$true}
                        }
                    } else {
                        $bytes+=$item.Length
                        if ($group) { $group.ObservedBytes+=$item.Length; $group.Files++ }
                        if ($topDirectory) { $topDirectory.ObservedBytes+=$item.Length; $topDirectory.Files++ }
                    }
                }
            } finally { $files.Dispose() }
        } catch {
            $failures++
            if ($folder.Group) {$folder.Group.Partial=$true}
        }
    }
    $bound=($visited -ge 20000 -or $watch.Elapsed.TotalSeconds -ge 8 -or $folders.Count -gt 0)
    if ($bound) { foreach ($row in $rows) { $row.Partial=$true } }
    $state=if ($failures -or $bound -or $boundary -or $skipped) {'Partial'} else {'Complete'}
    $rows.Insert(0,[pscustomobject]@{
        Kind='Storage';Name='Selected workspace';Source='Workspace inventory';State=$state;Detail="$visited entries observed; $bytes bytes measured."
        ObservedBytes=$bytes;AccessFailures=$failures;Excluded=$skipped;DepthOrQueueBound=$boundary;LimitReached=$bound
    })
    foreach ($directory in @($topDirectories | Sort-Object ObservedBytes -Descending | Select-Object -First 25)) {
        $directory.State=$state
        $directory | Add-Member -NotePropertyName Detail -NotePropertyValue "$($directory.ObservedBytes) bytes observed in $($directory.Files) files."
        $rows.Add($directory)
    }
    [pscustomobject]@{records=$rows.ToArray();coverage=@([pscustomobject]@{Source='Workspace inventory';Status=$state;Count=$visited;Message='Maximum depth 4, 20,000 entries, 8 seconds of enumeration. Paths are relative to the selected root. Cleanup candidates require review.'})}
}

$script:AppRegistryRoots=@('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall')

function Test-WinCareProtectedAppx {
    param([object]$Package)
    return ($Package.IsFramework -or $Package.IsResourcePackage -or $Package.IsBundle -or $Package.NonRemovable -or
        $Package.IsPartiallyStaged -or $Package.Status -ne 'Ok' -or $Package.SignatureKind -eq 'System' -or
        $Package.Name -match '^(Microsoft\.|Windows\.)' -or $Package.Publisher -match '^CN=Microsoft(?: Corporation)?(?:,|$)')
}

function Get-WinCareAppxTarget {
    param([string]$Target)
    if ($Target -cnotmatch '^AppX\|(?<full>[A-Za-z0-9_.-]{3,220})$') { throw 'Select an exact current-user AppX package.' }
    $name=$Matches.full
    $main=@(Get-AppxPackage -PackageTypeFilter Main -ErrorAction Stop | Where-Object PackageFullName -ceq $name)
    if ($main.Count -ne 1) { throw 'The current-user AppX package is no longer eligible.' }
    $package=$main[0]
    if (Test-WinCareProtectedAppx $package) { throw 'The application is protected or is an essential package.' }
    $all=@(Get-AppxPackage -PackageTypeFilter Main,Framework,Resource,Bundle,Optional -ErrorAction Stop)
    foreach($item in $all) {
        if ($item.PackageFullName -ceq $name) { continue }
        if (($item.IsBundle -and $item.PackageFamilyName -ceq $package.PackageFamilyName) -or
            @($item.Dependencies | Where-Object PackageFamilyName -ceq $package.PackageFamilyName).Count) {
            throw 'A protected dependency boundary prevents removing this AppX package.'
        }
    }
    return [pscustomobject]@{Name=$package.Name;FullName=$package.PackageFullName;Family=$package.PackageFamilyName;
        Publisher=$package.Publisher;Version=[string]$package.Version;DevelopmentMode=[bool]$package.IsDevelopmentMode;
        InstallLocation=[string]$package.InstallLocation;Scope='Current user';Target=$Target}
}

function Remove-WinCareAppxApplication {
    param([object]$Snapshot)
    $fresh=Get-WinCareAppxTarget -Target $Snapshot.Target
    if ($fresh.Publisher -cne $Snapshot.Publisher -or $fresh.DevelopmentMode -ne $Snapshot.DevelopmentMode -or
        $fresh.InstallLocation -cne $Snapshot.InstallLocation) { throw 'The preview is stale. The AppX registration changed.' }
    if ($fresh.DevelopmentMode) {
        Remove-AppxPackage -Package $fresh.FullName -PreserveApplicationData -ErrorAction Stop
    } else {
        Remove-AppxPackage -Package $fresh.FullName -ErrorAction Stop
    }
    $remaining=@(Get-AppxPackage -PackageTypeFilter Main -ErrorAction Stop | Where-Object PackageFullName -ceq $fresh.FullName)
    $verified=$remaining.Count -eq 0
    $detail=if($verified){'The exact current-user AppX registration is absent. Use its original trusted source to reinstall.'}
        else{'The target registration is still visible. Refresh the application inventory.'}
    return [pscustomobject]@{Verified=$verified;Detail=$detail}
}

function ConvertTo-WinCareApplicationRecord {
    param([object]$App,[int]$RegistryRoot=-1)
    if ($RegistryRoot -lt 0) {
        $protected=Test-WinCareProtectedAppx $App
        return [pscustomobject]@{Kind='AppX';Name=$App.Name;Source='Get-AppxPackage';State='Current user';Detail=[string]$App.Version
            Publisher=[string]$App.PublisherId;InstallLocation=[bool]$App.InstallLocation;Protected=$protected
            ActionId=if(-not $protected){'WinCare.App.RemoveAppx'};ActionTarget="AppX|$($App.PackageFullName)"}
    }
    $name=$App.PSObject.Properties['DisplayName']
    if (-not $name -or -not $name.Value) { return }
    $version=$App.PSObject.Properties['DisplayVersion']
    $publisher=$App.PSObject.Properties['Publisher']
    $location=$App.PSObject.Properties['InstallLocation']
    $uninstall=$App.PSObject.Properties['UninstallString']
    $component=$App.PSObject.Properties['SystemComponent']
    $protected=($component -and $component.Value -eq 1) -or [string]$name.Value -match '(?i)driver|security update|microsoft defender|runtime|redistributable'
    $candidate=-not $protected -and $uninstall -and $uninstall.Value -and $App.PSChildName -match '^[^\\/:|*?\[\]\x00-\x1F]{1,180}$'
    [pscustomobject]@{Kind='Installed program';Name=[string]$name.Value;Source='Uninstall registry';State='Observed'
        Detail=if($version){[string]$version.Value};Publisher=if($publisher){[string]$publisher.Value};
        InstallLocation=($location -and [bool]$location.Value);UninstallRegistration=($uninstall -and [bool]$uninstall.Value);Protected=$protected;
        ActionId=if($candidate){'WinCare.App.Remove'};ActionTarget="Win32|$RegistryRoot|$($App.PSChildName)"}
}

function Get-WinCareApplicationReview {
    param([string]$Target)
    if ($Target -match '^Win32\|(?<root>[0-2])\|(?<leaf>[^\\/:|*?\[\]\x00-\x1F]{1,180})$') {
        $index=[int]$Matches.root
        $app=Get-ItemProperty -LiteralPath (Join-Path $script:AppRegistryRoots[$index] $Matches.leaf) -ErrorAction Stop
        $record=ConvertTo-WinCareApplicationRecord -App $app -RegistryRoot $index
        $type=if($index -eq 2){'Current-user Win32 registration'}else{'Machine Win32 registration'}
        $path=$app.PSObject.Properties['InstallLocation']
        $installLocation=if($path -and [string]$path.Value -match '^[A-Za-z]:[\\/]'){[string]$path.Value}
    } elseif ($Target -match '^AppX\|(?<full>[A-Za-z0-9_.-]{3,220})$') {
        $fullName=$Matches.full
        $app=Get-AppxPackage -ErrorAction Stop | Where-Object PackageFullName -CEQ $fullName | Select-Object -First 1
        if (-not $app) { throw 'The current-user AppX package is no longer available.' }
        $record=ConvertTo-WinCareApplicationRecord -App $app
        $type='Current-user AppX package'
        $installLocation=[string]$app.InstallLocation
    } else { throw 'Select an exact installed application record.' }
    if (-not $record -or -not $record.ActionId -or $record.Protected) { throw 'The application is protected or its uninstall registration is unavailable.' }
    $record | Add-Member -NotePropertyName Scope -NotePropertyValue $type
    $record | Add-Member -NotePropertyName LocalInstallLocation -NotePropertyValue $installLocation
    return $record
}

function Get-WinCareApplications {
    [CmdletBinding()]
    param()
    $rows=[Collections.Generic.List[object]]::new()
    $coverage=[Collections.Generic.List[object]]::new()
    $msiCodes=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    try {
        $msi=@(Get-WinCareMsiApplications)
        foreach($row in $msi) { $rows.Add($row);$null=$msiCodes.Add($row.ProductCode) }
        $coverage.Add([pscustomobject]@{Source='Windows Installer current user';Status=if($msi.Count -ge 500){'Partial'}else{'Complete'};
            Count=$msi.Count;Message='Unmanaged products registered to the current user.'})
    } catch {
        $coverage.Add([pscustomobject]@{Source='Windows Installer current user';Status='Unavailable';Count=0;Message='Current-user Installer registrations could not be read.'})
    }
    for ($index=0;$index -lt $script:AppRegistryRoots.Count;$index++) {
        $location=$script:AppRegistryRoots[$index]
        $start=$rows.Count; $failed=$false
        try {
            if (Test-Path -LiteralPath $location -ErrorAction Stop) {
                foreach ($app in @(Get-ItemProperty -Path (Join-Path $location '*') -ErrorAction Stop | Select-Object -First 750)) {
                    if ($index -eq 2 -and $msiCodes.Contains($app.PSChildName)) { continue }
                    $record=ConvertTo-WinCareApplicationRecord -App $app -RegistryRoot $index
                    if($record){$rows.Add($record)}
                }
            }
        } catch { $failed=$true }
        $count=$rows.Count-$start
        $coverage.Add([pscustomobject]@{Source=$location;Status=if ($failed) {'Unavailable'} elseif ($count -ge 750) {'Partial'} else {'Complete'};Count=$count;Message='Accessible registered programs only.'})
    }
    $start=$rows.Count; $failed=$false
    try {
        foreach($app in @(Get-AppxPackage -ErrorAction Stop | Select-Object -First 750)){
            $rows.Add((ConvertTo-WinCareApplicationRecord -App $app))
        }
    } catch { $failed=$true }
    $count=$rows.Count-$start
    $coverage.Add([pscustomobject]@{Source='AppX current user';Status=if ($failed) {'Unavailable'} elseif ($count -eq 750) {'Partial'} else {'Complete'};Count=$count;Message='Current user packages only. All-users and package-source lookups are excluded.'})
    [pscustomobject]@{records=$rows.ToArray();coverage=$coverage.ToArray()}
}

function Get-WinCareSystem {
    [CmdletBinding()]
    param()
    $rows=[Collections.Generic.List[object]]::new()
    $coverage=[Collections.Generic.List[object]]::new()
    foreach ($provider in @('Win32_OperatingSystem','Win32_LogicalDisk')) {
        $before=$rows.Count; $failed=$false
        try {
            $arguments=@{ClassName=$provider;OperationTimeoutSec=4;ErrorAction='Stop'}
            if ($provider -eq 'Win32_LogicalDisk') {$arguments.Filter='DriveType=3'}
            foreach ($item in Get-CimInstance @arguments) {
                if ($provider -eq 'Win32_OperatingSystem') {
                    $memNote = if ($null -ne $item.TotalVisibleMemorySize -and [double]$item.TotalVisibleMemorySize -gt 0 -and $null -ne $item.FreePhysicalMemory) {
                        $totalGib = [math]::Round(([double]$item.TotalVisibleMemorySize / 1048576.0), 1)
                        $freeGib = [math]::Round(([double]$item.FreePhysicalMemory / 1048576.0), 1)
                        $usedPct = [math]::Round((([double]$item.TotalVisibleMemorySize - [double]$item.FreePhysicalMemory) / [double]$item.TotalVisibleMemorySize) * 100.0, 1)
                        " | RAM: $freeGib GiB free of $totalGib GiB ($usedPct% used)"
                    } else { '' }
                    $rows.Add([pscustomobject]@{
                        Kind='System';Name=$item.Caption;Source=$provider;State='Observed';Detail=('Build ' + $item.BuildNumber + $memNote)
                        BootUtc=([datetime]$item.LastBootUpTime).ToUniversalTime().ToString('o');TotalMemoryKiB=$item.TotalVisibleMemorySize;FreeMemoryKiB=$item.FreePhysicalMemory
                    })
                } else {
                    $volDetail = if ($null -ne $item.Size -and [double]$item.Size -gt 0 -and $null -ne $item.FreeSpace) {
                        $freeG = [math]::Round(([double]$item.FreeSpace / 1GB), 1)
                        $totG = [math]::Round(([double]$item.Size / 1GB), 1)
                        $usedP = [math]::Round((([double]$item.Size - [double]$item.FreeSpace) / [double]$item.Size) * 100.0, 1)
                        "$freeG GiB free of $totG GiB ($usedP% used)"
                    } else { 'Capacity unavailable' }
                    $rows.Add([pscustomobject]@{Kind='Volume';Name=$item.DeviceID;Source=$provider;State='Observed';Detail=$volDetail;Bytes=$item.Size;FreeBytes=$item.FreeSpace})
                }
            }
        } catch { $failed=$true }
        $count=$rows.Count-$before
        $coverage.Add([pscustomobject]@{Source=$provider;Status=if ($failed -or -not $count) {'Unavailable'} else {'Complete'};Count=$count;Message='Configured Windows information and mounted local disk capacity.'})
    }
    $path='HKLM:\SYSTEM\CurrentControlSet\Control\Power'
    try {
        $power=Get-ItemProperty -LiteralPath $path -Name HibernateEnabled -ErrorAction Stop
        $rows.Add([pscustomobject]@{
            Kind='Power';Name='Hibernation setting';Source='Windows power registry';State=if ($power.HibernateEnabled -eq 1) {'Enabled'} else {'Disabled'}
            Detail='Configured setting. Actual sleep-state availability depends on the device and policy.'
        })
        $coverage.Add([pscustomobject]@{Source='Hibernation setting';Status='Complete';Count=1;Message='Read-only configuration observation.'})
    } catch {
        $coverage.Add([pscustomobject]@{Source='Hibernation setting';Status='Unavailable';Count=0;Message='Windows did not provide the configured setting.'})
    }
    [pscustomobject]@{records=$rows.ToArray();coverage=$coverage.ToArray()}
}

function Get-WinCareProjectPackages {
    param([string]$Root)
    $rows=[Collections.Generic.List[object]]::new()
    $coverage=[Collections.Generic.List[object]]::new()
    foreach ($name in @('package.json','requirements.txt')) {
        $file=Join-Path $Root $name
        $before=$rows.Count
        $status='Complete'
        $message='Supported declarations only. Package managers and dependency resolution are outside this view.'
        try {
            if (-not (Test-Path -LiteralPath $file)) {
                $status='Unavailable'; $message='The selected project has no manifest of this type.'
            } else {
                $safe=Resolve-WinCareLocalPath -Path $file
                if ((Get-Item -LiteralPath $safe).Length -gt 1MB) { throw 'Manifest exceeds 1 MiB.' }
                if ($name -eq 'package.json') {
                    $document=Get-Content -LiteralPath $safe -Raw -Encoding UTF8 | ConvertFrom-Json
                    foreach ($group in @('dependencies','devDependencies','peerDependencies','optionalDependencies')) {
                        $field=$document.PSObject.Properties[$group]
                        if (-not $field -or $field.Value -isnot [pscustomobject]) { continue }
                        foreach ($item in $field.Value.PSObject.Properties | Select-Object -First 250) {
                            if ($item.Name -notmatch '^(?:@[a-z0-9._-]+/)?[a-z0-9._-]{1,214}$') { continue }
                            $version=if ($item.Value -is [string] -and $item.Value -match '^[0-9v*~^><=|. -]{1,80}$') {$item.Value} else {'Non-version reference'}
                            $rows.Add([pscustomobject]@{Kind='Node dependency';Name=$item.Name;Source=$name;State=$group;Detail=$version})
                        }
                        if (@($field.Value.PSObject.Properties).Count -gt 250) { $status='Partial'; $message='Limited to 250 entries per dependency group.' }
                    }
                } else {
                    $length=0
                    foreach ($line in Get-Content -LiteralPath $safe -Encoding UTF8 -TotalCount 1001) {
                        $length++
                        if ($length -gt 1000) { $status='Partial'; $message='Limited to the first 1,000 lines.'; break }
                        if ($line -match '^\s*(?<package>[A-Za-z0-9][A-Za-z0-9._-]{0,199})(?:\[[\w.,-]+\])?\s*(?<pin>(?:[~=!<>]+[0-9A-Za-z.*+!-]+)?)(?:\s*(?:[#;]|$))') {
                            $rows.Add([pscustomobject]@{Kind='Python requirement';Name=$Matches.package;Source=$name;State='Declared';Detail=$Matches.pin})
                        } elseif ($line -notmatch '^\s*(#|$)') {
                            $status='Partial'
                            $message='Some entries require package-manager interpretation and were omitted.'
                        }
                    }
                }
            }
        } catch {
            $status='Unavailable'; $message='Manifest could not be read within the local path, format and size limits.'
        }
        $coverage.Add([pscustomobject]@{Source=$name;Status=$status;Count=($rows.Count-$before);Message=$message})
    }
    [pscustomobject]@{records=$rows.ToArray();coverage=$coverage.ToArray()}
}

function Get-WinCareManagementCatalog {
    [CmdletBinding()]
    param()
    $base=Split-Path $PSScriptRoot -Parent
    $features=Get-Content -LiteralPath (Join-Path $base 'Configuration/Features.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $apps=Get-Content -LiteralPath (Join-Path $base 'Configuration/Apps.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $rows=@(
        [pscustomobject]@{Kind='LSDR repair';Name='Governed remediation';Source='LSDR';State='Information only';Detail='Live remediation requires separate operational qualification.'}
        [pscustomobject]@{Kind='LSDR repair';Name='Windows Update download cache and rollback';Source='LSDR';State='Restricted';Detail='Disabled pending isolated qualification.'}
        [pscustomobject]@{Kind='WinCare';Name='Cleanup, deletion, hibernation changes and credential vault';Source='Existing source';State='Information only';Detail='Management actions require separate operational qualification.'}
        foreach ($group in $features.UiGroups) {
            [pscustomobject]@{Kind='Customization';Name=[string]$group.Label;Source='WinCare catalog';State='Catalog only';Detail=[string]$group.ToolTip}
        }
        foreach ($item in $features.Features) {
            [pscustomobject]@{Kind='Customization';Name=[string]$item.Label;Source='WinCare catalog';State='Catalog only';Detail=[string]$item.FeatureId}
        }
        foreach ($app in $apps.Apps) {
            [pscustomobject]@{Kind='Application management';Name=[string]$app.FriendlyName;Source='WinCare catalog';State='Catalog only';Detail=[string]$app.Description}
        }
    )
    [pscustomobject]@{records=$rows;coverage=@([pscustomobject]@{Source='WinCare catalog';Status='Complete';Count=$rows.Count;Message='Feature and application definitions. System actions require separate qualification.'})}
}

Export-ModuleMember -Function Get-WinCareWorkspace,Get-WinCareApplications,Get-WinCareSystem,Get-WinCareManagementCatalog,
    Get-WinCareProjectPackages,Get-WinCareApplicationReview,Get-WinCareAppxTarget,Remove-WinCareAppxApplication
