#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'CustodyFile.psm1') -DisableNameChecking -ErrorAction Stop

function Get-WinCareCleanupRoot {
    param([Parameter(Mandatory)][string]$Root)
    $path=(Resolve-WinCareLocalPath -Path $Root -Directory).TrimEnd('\')
    $segments=$path.Split([char[]]@('\','/'))
    if ($path -eq [IO.Path]::GetPathRoot($path) -or @($segments | Where-Object {
            $_ -in @('Windows','Program Files','Program Files (x86)','ProgramData','.git','.ssh','.aws','.azure','.kube','.gnupg','.codex','credentials','secrets')
        }).Count) { throw 'Select a supported project folder outside protected locations.' }
    return $path
}

function Get-WinCarePytestScope {
    param([string]$Root)
    $path=Get-WinCareCleanupRoot -Root $Root
    $markerFound=$false
    foreach ($definition in @(@('pytest.ini','^\s*\[pytest\]\s*$'),@('pyproject.toml','^\s*\[tool\.pytest\.(?:ini_options|pytest)\]\s*$'),
            @('setup.cfg','^\s*\[tool:pytest\]\s*$'),@('tox.ini','^\s*\[pytest\]\s*$'))) {
        $marker=Join-Path $path $definition[0]
        if (-not (Test-Path -LiteralPath $marker -PathType Leaf)) { continue }
        $marker=Resolve-WinCareLocalPath -Path $marker
        if ((Get-Item -LiteralPath $marker -Force).Length -le 256KB -and
            (Select-String -LiteralPath $marker -Pattern $definition[1] -Quiet)) { $markerFound=$true; break }
    }
    if (-not $markerFound) { throw 'Select a project with explicit pytest configuration.' }
    $tag=Resolve-WinCareLocalPath -Path (Join-Path $path '.pytest_cache/CACHEDIR.TAG')
    if ((Get-Item -LiteralPath $tag -Force).Length -gt 4KB -or
        (Get-Content -LiteralPath $tag -TotalCount 1) -cne 'Signature: 8a477f597d28d172789f06886806bc55') {
        throw 'Select a cache with a recognized pytest directory tag.'
    }
    return (Resolve-WinCareLocalPath -Path (Join-Path $path '.pytest_cache/v/cache') -Directory)
}

function Open-WinCareCacheFile {
    param([string]$Path,[ValidateSet('lastfailed','nodeids','bytecode','typescript')][string]$Kind)
    $safe=Resolve-WinCareLocalPath -Path $Path
    $item=Get-Item -LiteralPath $safe -Force
    $unsafe=[IO.FileAttributes]::System -bor [IO.FileAttributes]::Offline -bor [IO.FileAttributes]::Encrypted -bor [IO.FileAttributes]::ReadOnly
    if ($item.Length -gt 1MB -or ($item.Attributes -band $unsafe)) { throw 'Select a normal cache file no larger than 1 MiB.' }
    # While verifying and moving, the source may be read or renamed but not written.
    $stream=[IO.File]::Open($safe,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::Read -bor [IO.FileShare]::Delete))
    try {
        if ($stream.Length -gt 1MB) { throw 'Select a bounded cache file.' }
        if ($Kind -eq 'bytecode') {
            $reader=[IO.BinaryReader]::new($stream,[Text.Encoding]::UTF8,$true)
            try { $header=$reader.ReadBytes(17) } finally { $reader.Dispose() }
            $valid=$header.Length -eq 17 -and $header[2] -eq 13 -and $header[3] -eq 10 -and
                [BitConverter]::ToUInt32($header,4) -in @(0,1,3) -and ($header[16] -band 127) -eq 99
        } else {
            $reader=[IO.StreamReader]::new($stream,[Text.Encoding]::UTF8,$true,1024,$true)
            try { $text=$reader.ReadToEnd() } finally { $reader.Dispose() }
            $parse=ConvertFrom-Json -InputObject ('{"data":'+$text+'}') -ErrorAction Stop
            $values=$parse.data
            $valid=switch ($Kind) {
                'nodeids' { $values -is [array] -and @($values | Where-Object {$_ -isnot [string]}).Count -eq 0 }
                'lastfailed' { $values -is [pscustomobject] -and @($values.PSObject.Properties | Where-Object {$_.Value -isnot [bool]}).Count -eq 0 }
                'typescript' {
                    $version=$values.PSObject.Properties['version']
                    $names=$values.PSObject.Properties['fileNames']
                    $info=$values.PSObject.Properties['fileInfos']
                    $version -and $version.Value -match '^\d+\.\d+\.\d+(?:[-.\w]+)?$' -and
                        $names -and $names.Value -is [array] -and $names.Value.Count -gt 0 -and
                        $info -and $info.Value -is [array] -and $info.Value.Count -eq $names.Value.Count -and
                        @($names.Value | Where-Object {$_ -isnot [string]}).Count -eq 0
                }
            }
        }
        if (-not $valid) { throw 'The file does not have the expected generated cache format.' }
        $stream.Position=0
        $sha=[Security.Cryptography.SHA256]::Create()
        try { $hash=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') } finally { $sha.Dispose() }
        return [pscustomobject]@{Stream=$stream;Path=$safe;Length=$stream.Length;Hash=$hash;LastWriteUtc=$item.LastWriteTimeUtc.ToString('o')}
    } catch {
        $stream.Dispose()
        throw
    }
}

function Get-WinCareCleanupCandidates {
    param([Parameter(Mandatory)][string]$Root)
    try { $path=Get-WinCareCleanupRoot -Root $Root }
    catch {
        return [pscustomobject]@{Kind='Cleanup scope';Name='Workspace';State='Unavailable';Detail='Choose an accessible local folder outside protected locations and reparse points.'}
    }
    $paths=[Collections.Generic.List[string]]::new()
    $typescript=Join-Path $path 'tsconfig.tsbuildinfo'
    if (Test-Path -LiteralPath $typescript -PathType Leaf) { $paths.Add($typescript) }
    $testCache=Join-Path $path '.pytest_cache'
    if (Test-Path -LiteralPath $testCache) {
        foreach($name in @('nodeids','lastfailed')) {
            $artifact=Join-Path $testCache "v/cache/$name"
            if (Test-Path -LiteralPath $artifact -PathType Leaf) { $paths.Add($artifact) }
        }
    }
    $byteCache=Join-Path $path '__pycache__'
    if (Test-Path -LiteralPath $byteCache) {
        try {
            $byteCache=Resolve-WinCareLocalPath -Path $byteCache -Directory
            $files=@(Get-ChildItem -LiteralPath $byteCache -Filter '*.pyc' -File -Force -ErrorAction Stop | Select-Object -First 51)
            foreach ($file in @($files | Select-Object -First 50)) { $paths.Add($file.FullName) }
            if ($files.Count -gt 50) {
                [pscustomobject]@{Kind='Cleanup scope';Name='Python bytecode';State='Excluded';Detail='Only the first 50 bytecode files were reviewed.'}
            }
        } catch {
            [pscustomobject]@{Kind='Cleanup scope';Name='Python bytecode';State='Excluded';Detail='The bytecode directory is inaccessible or unsafe.'}
        }
    }
    foreach($artifact in $paths) {
        $name=[IO.Path]::GetFileName($artifact)
        try {
            $file=Get-WinCareCacheTarget -Path $artifact
            [pscustomobject]@{Kind='Cache artifact';Name=$name;State='Review';Detail=("$($file.Length) bytes measured. Quarantine retains the bytes.")
                Bytes=$file.Length;Path=$file.Path;LastWriteUtc=$file.LastWriteUtc;ActionId='WinCare.Cache.Quarantine';ActionTarget=$file.Path}
        } catch {
            [pscustomobject]@{Kind='Excluded artifact';Name=$name;State='Excluded';Detail='The object is inaccessible, unsafe, locked, or has unexpected contents.'}
        }
    }
    if ($paths.Count -eq 0) {
        [pscustomobject]@{Kind='Cleanup scope';Name='Workspace';State='Observed';Detail='No supported pytest cache, Python bytecode or TypeScript build information files were found in this folder.'}
    }
}

function Get-WinCareCacheTarget {
    param([string]$Path,[string]$RecoveryId,[switch]$InspectCustody)
    if ($Path -match '^(?<project>[A-Z]:\\.+)\\\.pytest_cache\\v\\cache\\(?<name>nodeids|lastfailed)$') {
        $kind=$Matches.name.ToLowerInvariant()
        $cache=Get-WinCarePytestScope -Root $Matches.project
        $original=Join-Path $cache $kind
    } elseif ($Path -match '^(?<project>[A-Z]:\\.+)\\__pycache__\\(?<name>(?<stem>[\w.-]+)\.cpython-3\d{1,2}(?:\.opt-[12])?\.pyc)$') {
        $name=$Matches.name
        $stem=$Matches.stem
        $project=Get-WinCareCleanupRoot -Root $Matches.project
        $null=Resolve-WinCareLocalPath -Path (Join-Path $project ($stem+'.py'))
        $cache=Resolve-WinCareLocalPath -Path (Join-Path $project '__pycache__') -Directory
        $original=Join-Path $cache $name
        $kind='bytecode'
    } elseif ($Path -match '^(?<project>[A-Z]:\\.+)\\tsconfig\.tsbuildinfo$') {
        $cache=Get-WinCareCleanupRoot -Root $Matches.project
        $config=Resolve-WinCareLocalPath -Path (Join-Path $cache 'tsconfig.json')
        if ((Get-Item -LiteralPath $config).Length -gt 256KB) { throw 'Select a bounded TypeScript project configuration.' }
        $options=(Get-Content -LiteralPath $config -Raw | ConvertFrom-Json -ErrorAction Stop).PSObject.Properties['compilerOptions']
        $declared=$false
        if ($options -and $options.Value) {
            foreach($name in @('incremental','composite')) {
                $flag=$options.Value.PSObject.Properties[$name]
                if ($flag -and $flag.Value -is [bool] -and $flag.Value) { $declared=$true }
            }
        }
        if (-not $declared) { throw 'Select a TypeScript project with incremental or composite compilation configured.' }
        $buildInfo=$options.Value.PSObject.Properties['tsBuildInfoFile']
        if ($buildInfo -and $buildInfo.Value -cnotin @('tsconfig.tsbuildinfo','./tsconfig.tsbuildinfo')) {
            throw 'Select the declared direct TypeScript compiler cache.'
        }
        $original=Join-Path $cache 'tsconfig.tsbuildinfo'
        $kind='typescript'
    } else {
        throw 'Select an exact artifact from Cleanup review.'
    }
    if ($RecoveryId -and $RecoveryId -cnotmatch '^[a-f0-9]{32}$') { throw 'Select a valid recovery identifier.' }
    $held=if ($RecoveryId) {Join-Path $cache ".wincare-$RecoveryId.cache"} else {$null}
    if ($held -and -not $InspectCustody -and (Test-Path -LiteralPath $original)) { throw 'Restore blocked because the original cache path is already occupied.' }
    $source=if ($held) {$held} else {$original}
    $file=Open-WinCareCacheFile -Path $source -Kind $kind
    try {
        return [pscustomobject]@{Path=$original;Hash=$file.Hash;Length=$file.Length;LastWriteUtc=$file.LastWriteUtc;RecoveryId=$RecoveryId;Kind=$kind}
    } finally { $file.Stream.Dispose() }
}

function Move-WinCareCacheArtifact {
    param([object]$Snapshot,[string]$OperationId,[switch]$Restore)
    $fresh=Get-WinCareCacheTarget -Path $Snapshot.Path -RecoveryId $Snapshot.RecoveryId
    if ($fresh.Hash -cne $Snapshot.Hash -or $fresh.Length -ne $Snapshot.Length -or $fresh.LastWriteUtc -cne $Snapshot.LastWriteUtc) {
        throw 'The preview is stale. Collect a new preview.'
    }
    $folder=Split-Path -LiteralPath $fresh.Path
    $recoveryId=if ($Restore) {$Snapshot.RecoveryId} else {$OperationId}
    $held=Join-Path $folder ".wincare-$recoveryId.cache"
    $from=if ($Restore) {$held} else {$fresh.Path}
    $to=if ($Restore) {$fresh.Path} else {$held}
    $source=Open-WinCareCacheFile -Path $from -Kind $fresh.Kind
    try {
        if ($source.Hash -cne $Snapshot.Hash -or $source.LastWriteUtc -cne $Snapshot.LastWriteUtc) {
            throw 'The preview is stale. Collect a new preview.'
        }
        $null=Resolve-WinCareLocalPath -Path $folder -Directory
        if (Test-Path -LiteralPath $to) { throw 'The destination is occupied. No files were overwritten.' }
        [IO.File]::Move($source.Path,$to)
        try {
            $destination=Open-WinCareCacheFile -Path $to -Kind $fresh.Kind
            try { $verified=$destination.Hash -ceq $source.Hash -and -not (Test-Path -LiteralPath $from) }
            finally { $destination.Stream.Dispose() }
        } catch { $verified=$false }
        return [pscustomobject]@{Verified=$verified;Bytes=$source.Length;RecoveryId=$recoveryId;ReclaimedBytes=0}
    } finally { $source.Stream.Dispose() }
}

function Measure-WinCareCustodyRemoval {
    param([object]$Snapshot,[switch]$Apply)
    $folder=Split-Path -LiteralPath $Snapshot.Path
    $held=Join-Path $folder ".wincare-$($Snapshot.RecoveryId).cache"
    $file=Open-WinCareCustodyFile -Path $held -Delete:$Apply
    try {
        $identity=[WinCare.CustodyFile]::GetIdentity($file)
        $info=[WinCare.CustodyFile]::GetStandardInfo($file)
        if ($info.EndOfFile -ne $Snapshot.Length) { throw 'The preview is stale. The custody length changed.' }
        if ($Apply -and ($identity -cne $Snapshot.FileIdentity -or $info.AllocationSize -ne $Snapshot.AllocatedBytes)) {
            throw 'The preview is stale. The custody file or its allocation changed.'
        }
        $stream=[IO.FileStream]::new($file,[IO.FileAccess]::Read)
        try {
            $sha=[Security.Cryptography.SHA256]::Create()
            try { $hash=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') } finally { $sha.Dispose() }
            if ($hash -cne $Snapshot.Hash) { throw 'The preview is stale. The custody hash changed.' }
            if ($Apply) { [WinCare.CustodyFile]::MarkForRemoval($file) }
        } finally { $stream.Dispose() }
    } finally { $file.Dispose() }
    if (-not $Apply) {
        $Snapshot | Add-Member -NotePropertyName CustodyPath -NotePropertyValue $held
        $Snapshot | Add-Member -NotePropertyName FileIdentity -NotePropertyValue $identity
        $Snapshot | Add-Member -NotePropertyName AllocatedBytes -NotePropertyValue $info.AllocationSize
        return $Snapshot
    }
    $verified=$false
    try {
        $null=Resolve-WinCareLocalPath -Path $folder -Directory
        $verified=-not (Test-Path -LiteralPath $held -ErrorAction Stop)
    } catch { $verified=$false }
    return [pscustomobject]@{Verified=$verified;Bytes=$info.EndOfFile;RecoveryId=$Snapshot.RecoveryId;
        ReclaimedBytes=$null;RemovedAllocationBytes=if($verified){$info.AllocationSize}}
}

Export-ModuleMember -Function Get-WinCareCleanupCandidates,Get-WinCareCacheTarget,Move-WinCareCacheArtifact,Measure-WinCareCustodyRemoval
