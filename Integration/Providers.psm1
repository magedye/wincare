#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking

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
    $folders.Enqueue(@{Path=$rootPath; Depth=0; Group=$null})
    $rows=[Collections.Generic.List[object]]::new()
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $visited=0; $skipped=0; $failures=0; $boundary=0; $bytes=0L
    while ($folders.Count -and $visited -lt 20000 -and $watch.Elapsed.TotalSeconds -lt 8) {
        $folder=$folders.Dequeue()
        try {
            $safe=Resolve-WinCareLocalPath -Path $folder.Path -Directory
            $files=([IO.DirectoryInfo]::new($safe)).EnumerateFileSystemInfos().GetEnumerator()
            try {
                while ($visited -lt 20000 -and $watch.Elapsed.TotalSeconds -lt 8 -and $files.MoveNext()) {
                    $item=$files.Current
                    $visited++
                    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Name -in $excluded) { $skipped++; continue }
                    $isFolder=$item -is [IO.DirectoryInfo]
                    $group=$folder.Group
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
                            $folders.Enqueue(@{Path=$item.FullName; Depth=$folder.Depth+1; Group=$group})
                        } else {
                            $boundary++
                            if ($group) {$group.Partial=$true}
                        }
                    } else {
                        $bytes+=$item.Length
                        if ($group) { $group.ObservedBytes+=$item.Length; $group.Files++ }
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
    [pscustomobject]@{records=$rows.ToArray();coverage=@([pscustomobject]@{Source='Workspace inventory';Status=$state;Count=$visited;Message='Maximum depth 4, 20,000 entries, 8 seconds of enumeration. Paths are relative to the selected root. Cleanup candidates require review.'})}
}

function Get-WinCareApplications {
    [CmdletBinding()]
    param()
    $rows=[Collections.Generic.List[object]]::new()
    $coverage=[Collections.Generic.List[object]]::new()
    $locations=@('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall')
    foreach ($location in $locations) {
        $start=$rows.Count; $failed=$false
        try {
            if (Test-Path -LiteralPath $location -ErrorAction Stop) {
                foreach ($app in @(Get-ItemProperty -Path (Join-Path $location '*') -ErrorAction Stop | Select-Object -First 750)) {
                    $name=$app.PSObject.Properties['DisplayName']
                    if (-not $name -or -not $name.Value) { continue }
                    $version=$app.PSObject.Properties['DisplayVersion']
                    $rows.Add([pscustomobject]@{
                        Kind='Installed program';Name=[string]$name.Value;Source='Uninstall registry';State='Observed';Detail=if ($version) {[string]$version.Value} else {$null}
                    })
                }
            }
        } catch { $failed=$true }
        $count=$rows.Count-$start
        $coverage.Add([pscustomobject]@{Source=$location;Status=if ($failed) {'Unavailable'} elseif ($count -ge 750) {'Partial'} else {'Complete'};Count=$count;Message='Accessible registered programs only.'})
    }
    $start=$rows.Count; $failed=$false
    try {
        foreach($app in @(Get-AppxPackage -ErrorAction Stop | Select-Object -First 750)){
            $rows.Add([pscustomobject]@{Kind='AppX';Name=$app.Name;Source='Get-AppxPackage';State='Current user';Detail=[string]$app.Version})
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
                    $rows.Add([pscustomobject]@{
                        Kind='System';Name=$item.Caption;Source=$provider;State='Observed';Detail=('Build ' + $item.BuildNumber)
                        BootUtc=([datetime]$item.LastBootUpTime).ToUniversalTime().ToString('o');TotalMemoryKiB=$item.TotalVisibleMemorySize;FreeMemoryKiB=$item.FreePhysicalMemory
                    })
                } else {
                    $rows.Add([pscustomobject]@{Kind='Volume';Name=$item.DeviceID;Source=$provider;State='Observed';Detail="$($item.FreeSpace) bytes free of $($item.Size)";Bytes=$item.Size;FreeBytes=$item.FreeSpace})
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
    $features=Get-Content -LiteralPath (Join-Path $base 'Config/Features.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $apps=Get-Content -LiteralPath (Join-Path $base 'Config/Apps.json') -Raw -Encoding UTF8 | ConvertFrom-Json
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

Export-ModuleMember -Function Get-WinCareWorkspace,Get-WinCareApplications,Get-WinCareSystem,Get-WinCareManagementCatalog,Get-WinCareProjectPackages
