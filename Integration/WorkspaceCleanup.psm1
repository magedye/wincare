#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking -ErrorAction Stop

function Get-WinCarePytestScope {
    param([Parameter(Mandatory)][string]$Root)
    $path=Resolve-WinCareLocalPath -Path $Root -Directory
    $segments=$path.Split([char[]]@('\','/'))
    if ($path -eq [IO.Path]::GetPathRoot($path) -or @($segments | Where-Object {
            $_ -in @('Windows','Program Files','Program Files (x86)','ProgramData','.git','.ssh','.aws','.azure','.kube','.gnupg','.codex','credentials','secrets')
        }).Count) { throw 'Select a supported project folder outside protected locations.' }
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
    param([string]$Path,[ValidateSet('lastfailed','nodeids')][string]$Name)
    $safe=Resolve-WinCareLocalPath -Path $Path
    $item=Get-Item -LiteralPath $safe -Force
    $unsafe=[IO.FileAttributes]::System -bor [IO.FileAttributes]::Offline -bor [IO.FileAttributes]::Encrypted -bor [IO.FileAttributes]::ReadOnly
    if ($item.Length -gt 1MB -or ($item.Attributes -band $unsafe)) { throw 'Select a normal pytest cache file no larger than 1 MiB.' }
    # While verifying and moving, the source may be read or renamed but not written.
    $stream=[IO.File]::Open($safe,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::Read -bor [IO.FileShare]::Delete))
    try {
        if ($stream.Length -gt 1MB) { throw 'Select a bounded cache file.' }
        $reader=[IO.StreamReader]::new($stream,[Text.Encoding]::UTF8,$true,1024,$true)
        try { $text=$reader.ReadToEnd() } finally { $reader.Dispose() }
        $parse=ConvertFrom-Json -InputObject ('{"data":'+$text+'}') -ErrorAction Stop
        $values=$parse.data
        $valid=switch ($Name) {
            'nodeids' { $values -is [array] -and @($values | Where-Object {$_ -isnot [string]}).Count -eq 0 }
            'lastfailed' { $values -is [pscustomobject] -and @($values.PSObject.Properties | Where-Object {$_.Value -isnot [bool]}).Count -eq 0 }
        }
        if (-not $valid) { throw 'The file does not have the expected pytest cache format.' }
        $stream.Position=0
        $sha=[Security.Cryptography.SHA256]::Create()
        try { $hash=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') } finally { $sha.Dispose() }
        return [pscustomobject]@{Stream=$stream;Path=$safe;Length=$stream.Length;Hash=$hash;LastWriteUtc=$item.LastWriteTimeUtc.ToString('o')}
    } catch {
        $stream.Dispose()
        throw
    }
}

function Get-WinCarePytestCandidates {
    param([Parameter(Mandatory)][string]$Root)
    $rows=[Collections.Generic.List[object]]::new()
    try { $cache=Get-WinCarePytestScope -Root $Root }
    catch {
        $rows.Add([pscustomobject]@{Kind='Cleanup scope';Name='pytest';State='Unavailable';Detail='An explicit pytest project and a safe, tagged local cache are required.'})
        return $rows.ToArray()
    }
    foreach($name in @('nodeids','lastfailed')) {
        $path=Join-Path $cache $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        try {
            $file=Open-WinCareCacheFile -Path $path -Name $name
            try {
                $rows.Add([pscustomobject]@{Kind='Cache artifact';Name=$name;State='Review';Detail=("$($file.Length) bytes measured. Quarantine retains the bytes.")
                    Bytes=$file.Length;Path=$file.Path;LastWriteUtc=$file.LastWriteUtc;ActionId='WinCare.Cache.Quarantine';ActionTarget=$file.Path})
            } finally { $file.Stream.Dispose() }
        } catch {
            $rows.Add([pscustomobject]@{Kind='Excluded artifact';Name=$name;State='Excluded';Detail='The object is inaccessible, unsafe, locked, or has unexpected contents.'})
        }
    }
    return $rows.ToArray()
}

function Get-WinCareCacheTarget {
    param([string]$Path,[string]$RecoveryId)
    if ($Path -notmatch '^(?<project>[A-Z]:\\.+)\\\.pytest_cache\\v\\cache\\(?<name>nodeids|lastfailed)$') {
        throw 'Select an exact artifact from Cleanup review.'
    }
    $name=$Matches.name.ToLowerInvariant()
    $cache=Get-WinCarePytestScope -Root $Matches.project
    $original=Join-Path $cache $name
    $held=if ($RecoveryId) {Join-Path $cache ".wincare-$RecoveryId.cache"} else {$null}
    if ($held -and (Test-Path -LiteralPath $original)) { throw 'Restore blocked because the original cache path is already occupied.' }
    $source=if ($held) {$held} else {$original}
    $file=Open-WinCareCacheFile -Path $source -Name $name
    try {
        return [pscustomobject]@{Path=$original;Hash=$file.Hash;Length=$file.Length;LastWriteUtc=$file.LastWriteUtc;RecoveryId=$RecoveryId}
    } finally { $file.Stream.Dispose() }
}

function Move-WinCareCacheArtifact {
    param([object]$Snapshot,[string]$OperationId,[switch]$Restore)
    $fresh=Get-WinCareCacheTarget -Path $Snapshot.Path -RecoveryId $Snapshot.RecoveryId
    if ($fresh.Hash -cne $Snapshot.Hash -or $fresh.Length -ne $Snapshot.Length -or $fresh.LastWriteUtc -cne $Snapshot.LastWriteUtc) {
        throw 'The preview is stale. Collect a new preview.'
    }
    $folder=Split-Path -LiteralPath $fresh.Path
    $name=[IO.Path]::GetFileName($fresh.Path)
    $recoveryId=if ($Restore) {$Snapshot.RecoveryId} else {$OperationId}
    $held=Join-Path $folder ".wincare-$recoveryId.cache"
    $from=if ($Restore) {$held} else {$fresh.Path}
    $to=if ($Restore) {$fresh.Path} else {$held}
    $source=Open-WinCareCacheFile -Path $from -Name $name
    try {
        if ($source.Hash -cne $Snapshot.Hash -or $source.LastWriteUtc -cne $Snapshot.LastWriteUtc) {
            throw 'The preview is stale. Collect a new preview.'
        }
        $null=Resolve-WinCareLocalPath -Path $folder -Directory
        if (Test-Path -LiteralPath $to) { throw 'The destination is occupied. No files were overwritten.' }
        [IO.File]::Move($source.Path,$to)
        try {
            $destination=Open-WinCareCacheFile -Path $to -Name $name
            try { $verified=$destination.Hash -ceq $source.Hash -and -not (Test-Path -LiteralPath $from) }
            finally { $destination.Stream.Dispose() }
        } catch { $verified=$false }
        return [pscustomobject]@{Verified=$verified;Bytes=$source.Length;RecoveryId=$recoveryId;ReclaimedBytes=0}
    } finally { $source.Stream.Dispose() }
}

Export-ModuleMember -Function Get-WinCarePytestCandidates,Get-WinCareCacheTarget,Move-WinCareCacheArtifact
