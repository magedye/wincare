#requires -Version 5.1
Set-StrictMode -Version Latest
$script:ExecutionMode = 'SourceDevelopment'
$script:DistributionProfile = 'Standard'
$script:ExpectedSigner = ''
$script:EngineRelease = '0.3.0'
$script:EngineSourceCommit = ''
$script:EngineManifestName = 'PACKAGE-MANIFEST.json'
$script:EngineManifestHash = ''
$script:EngineVerifierHash = ''
$script:EngineZipSha256 = ''
$script:SessionEngineCache = @{}

function Get-WinCareObjectProperty {
    param([object]$InputObject,[Parameter(Mandatory)][string]$Name)
    if ($null -eq $InputObject) { return $null }
    $prop = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $null }
    return ,$prop.Value
}

function Get-WinCareProductVersion {
    [CmdletBinding()]
    [OutputType([string])]
    param()
    $appRoot = Split-Path $PSScriptRoot -Parent
    $versionRawPath = Join-Path $appRoot 'VERSION'
    if (-not (Test-Path -LiteralPath $versionRawPath -PathType Leaf)) {
        throw 'WinCare VERSION file is missing.'
    }
    $versionPath = Resolve-WinCareLocalPath -Path $versionRawPath
    $version = ([IO.File]::ReadAllText($versionPath, [Text.Encoding]::UTF8)).Trim()
    if ($version -notmatch '^\d+\.\d+\.\d+(?:-rc\.\d+)?$') {
        throw 'Invalid WinCare VERSION identifier.'
    }
    return $version
}

function Get-WinCareDefaultEngineRoot {
    [CmdletBinding()]
    [OutputType([string])]
    param()
    $appRoot = Split-Path $PSScriptRoot -Parent
    if ($script:ExecutionMode -eq 'Packaged') {
        return (Join-Path $appRoot 'Engine\LSDR')
    }
    return (Join-Path $appRoot '.wincare-dev\Engine\LSDR')
}

function Get-WinCareExecutionContext {
    [CmdletBinding()]
    param()
    return [pscustomobject]@{
        ExecutionMode       = $script:ExecutionMode
        DistributionProfile = $script:DistributionProfile
        ProductVersion      = (Get-WinCareProductVersion)
        EngineRelease       = $script:EngineRelease
        DefaultEngineRoot   = (Get-WinCareDefaultEngineRoot)
    }
}

function Get-WinCareEnginePin {
    [CmdletBinding()]
    param([Alias('Profile')][ValidateSet('Standard','Signed')][string]$DistributionProfile = $script:DistributionProfile)

    if ($script:ExecutionMode -eq 'Packaged') {
        if ($DistributionProfile -ne $script:DistributionProfile) {
            throw "Pinned LSDR package profile mismatch: this packaged build requires '$($script:DistributionProfile)', not '$DistributionProfile'."
        }
        $expectedManifest = if ($DistributionProfile -eq 'Signed') { 'SIGNED-MANIFEST.json' } else { 'PACKAGE-MANIFEST.json' }
        if ($script:EngineManifestName -cne $expectedManifest -or
            $script:EngineManifestHash -notmatch '^[A-Fa-f0-9]{64}$' -or
            $script:EngineVerifierHash -notmatch '^[A-Fa-f0-9]{64}$' -or
            $script:EngineZipSha256 -notmatch '^[A-Fa-f0-9]{64}$' -or
            $script:EngineSourceCommit -notmatch '^[A-Fa-f0-9]{40}$') {
            throw 'Pinned LSDR package metadata is incomplete.'
        }
        if ($DistributionProfile -eq 'Signed' -and $script:ExpectedSigner -notmatch '^[A-Fa-f0-9]{40}$') {
            throw 'Pinned LSDR package metadata is missing the expected signer thumbprint.'
        }
        return [pscustomobject]@{
            ExecutionMode  = 'Packaged'
            Profile        = $DistributionProfile
            Manifest       = $script:EngineManifestName
            ManifestHash   = $script:EngineManifestHash.ToUpperInvariant()
            VerifierHash   = $script:EngineVerifierHash.ToUpperInvariant()
            ZipSha256      = $script:EngineZipSha256.ToUpperInvariant()
            EngineRelease  = $script:EngineRelease
            SourceCommit   = $script:EngineSourceCommit.ToLowerInvariant()
            ExpectedSigner = $script:ExpectedSigner.ToUpperInvariant()
        }
    }

    if ($DistributionProfile -eq 'Signed') {
        throw 'LSDR package Signed profile requires a packaged Signed WinCare build; source-development mode supports Standard only.'
    }
    $appRoot = Split-Path $PSScriptRoot -Parent
    $pinRawPath = Join-Path $appRoot '.wincare-dev\engine-pin.json'
    if (-not (Test-Path -LiteralPath $pinRawPath -PathType Leaf)) {
        throw 'Development engine is not prepared. Run .\Tools\Build-WinCare.ps1 -PrepareDev from the repository root first.'
    }
    $pinPath = Resolve-WinCareLocalPath -Path $pinRawPath
    if ((Get-Item -LiteralPath $pinPath -Force).Length -gt 65536) {
        throw 'Pinned LSDR development metadata exceeds the allowed size.'
    }
    try {
        $pinDoc = [IO.File]::ReadAllText($pinPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
    }
    catch {
        throw 'Pinned LSDR development metadata is invalid. Re-run .\Tools\Build-WinCare.ps1 -PrepareDev.'
    }
    $schemaVer   = [string](Get-WinCareObjectProperty -InputObject $pinDoc -Name 'schemaVersion')
    $modeVal     = [string](Get-WinCareObjectProperty -InputObject $pinDoc -Name 'mode')
    $profileVal  = [string](Get-WinCareObjectProperty -InputObject $pinDoc -Name 'profile')
    $manifestVal = [string](Get-WinCareObjectProperty -InputObject $pinDoc -Name 'manifest')
    $mHashVal    = [string](Get-WinCareObjectProperty -InputObject $pinDoc -Name 'manifestSha256')
    $vHashVal    = [string](Get-WinCareObjectProperty -InputObject $pinDoc -Name 'verifierSha256')
    $zHashVal    = [string](Get-WinCareObjectProperty -InputObject $pinDoc -Name 'zipSha256')
    $commitVal   = [string](Get-WinCareObjectProperty -InputObject $pinDoc -Name 'sourceCommit')
    $releaseVal  = [string](Get-WinCareObjectProperty -InputObject $pinDoc -Name 'engineRelease')

    if ($null -eq $pinDoc -or
        $schemaVer -cne '1.0' -or
        $modeVal -cne 'SourceDevelopment' -or
        $profileVal -cne 'Standard' -or
        $manifestVal -cne 'PACKAGE-MANIFEST.json' -or
        $mHashVal -notmatch '^[A-Fa-f0-9]{64}$' -or
        $vHashVal -notmatch '^[A-Fa-f0-9]{64}$' -or
        $zHashVal -notmatch '^[A-Fa-f0-9]{64}$' -or
        $commitVal -notmatch '^[A-Fa-f0-9]{40}$' -or
        [string]::IsNullOrWhiteSpace($releaseVal)) {
        throw 'Pinned LSDR development metadata is invalid. Re-run .\Tools\Build-WinCare.ps1 -PrepareDev.'
    }
    return [pscustomobject]@{
        ExecutionMode  = 'SourceDevelopment'
        Profile        = 'Standard'
        Manifest       = 'PACKAGE-MANIFEST.json'
        ManifestHash   = $mHashVal.ToUpperInvariant()
        VerifierHash   = $vHashVal.ToUpperInvariant()
        ZipSha256      = $zHashVal.ToUpperInvariant()
        EngineRelease  = $releaseVal
        SourceCommit   = $commitVal.ToLowerInvariant()
        ExpectedSigner = ''
    }
}

function Get-WinCareLocalAppDataPath {
    [CmdletBinding()]
    [OutputType([string])]
    param()
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        return (Resolve-WinCareLocalPath -Path $env:LOCALAPPDATA -Directory)
    }
    return (Resolve-WinCareLocalPath -Path ([Environment]::GetFolderPath('LocalApplicationData')) -Directory)
}

function Resolve-WinCareLocalPath {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path,[switch]$Directory)
    if ($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.Substring(2) -match '[:*?"]' -or
        $Path -match '[\x00-\x1F]' -or $Path.Length -gt 1024) { throw 'An absolute local path is required.' }
    $full = [IO.Path]::GetFullPath($Path)
    $root = [IO.Path]::GetPathRoot($full)
    if (([IO.DriveInfo]::new($root)).DriveType -notin @('Fixed','Removable','Ram')) { throw 'Use a local disk.' }
    $cursor = $root
    $ancestor = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
    if ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse points are excluded.' }
    foreach ($part in $full.Substring($root.Length).Split([char[]]@('\','/'),[StringSplitOptions]::RemoveEmptyEntries)) {
        $cursor = Join-Path $cursor $part
        $ancestor = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
        if ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse points are excluded.' }
    }
    if ([bool]$ancestor.PSIsContainer -ne [bool]$Directory) { throw 'A path of the requested type is required.' }
    return $full
}

function New-WinCareSha256 {
    try { return [System.Security.Cryptography.SHA256Cng]::new() }
    catch { return [System.Security.Cryptography.SHA256]::Create() }
}

function Get-WinCareFastSha256Hex {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][System.Security.Cryptography.SHA256]$Hasher
    )
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'Engine file is missing, a directory, or a reparse point.'
    }
    $stream = [System.IO.File]::OpenRead($Path)
    try {
        $bytes = $Hasher.ComputeHash($stream)
        return ([BitConverter]::ToString($bytes).Replace('-', ''))
    }
    finally {
        $stream.Dispose()
    }
}

function Get-WinCareDirectoryInventoryStrict {
    param([Parameter(Mandatory)][string]$Root)
    # Single-pass non-reparse walk returning the exact HashSet of verified full file paths.
    $paths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $queue = New-Object 'System.Collections.Generic.Queue[string]'
    $queue.Enqueue($Root)
    while ($queue.Count -gt 0) {
        $dir = $queue.Dequeue()
        foreach ($entry in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction Stop)) {
            if (($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw 'Reparse point detected inside engine root.'
            }
            if ($entry.PSIsContainer) {
                $queue.Enqueue($entry.FullName)
            }
            else {
                $null = $paths.Add([IO.Path]::GetFullPath($entry.FullName))
            }
        }
    }
    return ,$paths
}

function Get-WinCarePackageFileStamps {
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][object[]]$Files,
        [Parameter(Mandatory)][string]$ManifestPath,
        [Parameter(Mandatory)][System.Collections.Generic.HashSet[string]]$Inventory
    )
    # Stamp ALL manifest-listed files PLUS active manifest(s) so zero unhashed file slots exist
    # (prevents delete-and-drop swap of PACKAGE-MANIFEST.json in Signed builds or stray manifests).
    $stamps = @{}
    $rootPrefix = $Root.TrimEnd('\') + '\'
    $expectedPaths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $hasher = New-WinCareSha256
    try {
        foreach ($entry in $Files) {
            $rel = [string]$entry.path
            $full = [IO.Path]::GetFullPath((Join-Path $Root $rel))
            if (-not $full.StartsWith($rootPrefix, [StringComparison]::OrdinalIgnoreCase) -or -not $Inventory.Contains($full)) {
                throw 'Engine file path escapes root or is absent from verified inventory.'
            }
            $stamps[$rel] = Get-WinCareFastSha256Hex -Path $full -Hasher $hasher
            $null = $expectedPaths.Add($full)
        }
        $manifestFull = [IO.Path]::GetFullPath($ManifestPath)
        $null = $expectedPaths.Add($manifestFull)
        # In Signed builds, PACKAGE-MANIFEST.json is also present beside SIGNED-MANIFEST.json; stamp it too!
        $baseManifestFull = [IO.Path]::GetFullPath((Join-Path $Root 'PACKAGE-MANIFEST.json'))
        if ($Inventory.Contains($baseManifestFull) -and -not $expectedPaths.Contains($baseManifestFull)) {
            $stamps['PACKAGE-MANIFEST.json'] = Get-WinCareFastSha256Hex -Path $baseManifestFull -Hasher $hasher
            $null = $expectedPaths.Add($baseManifestFull)
        }
        if ($Inventory.Count -ne $expectedPaths.Count) {
            throw 'Engine directory contains unexpected files outside the verified manifest set.'
        }
    }
    finally {
        $hasher.Dispose()
    }
    return [pscustomobject]@{ Stamps = $stamps; ExpectedPaths = $expectedPaths }
}

function Test-WinCareSessionProofReusable {
    param([object]$Cached,[string]$Root,[string]$Manifest,[string]$Verifier,[object]$Pin)
    if ($null -eq $Cached) { return $false }
    $hasher = New-WinCareSha256
    try {
        if ((Get-WinCareFastSha256Hex -Path $Manifest -Hasher $hasher) -ne $Pin.ManifestHash -or
            (Get-WinCareFastSha256Hex -Path $Verifier -Hasher $hasher) -ne $Pin.VerifierHash) { return $false }
        # Full strict directory walk confirms zero reparse points AND exact file path set equality.
        $currentInventory = Get-WinCareDirectoryInventoryStrict -Root $Root
        if ($currentInventory.Count -ne $Cached.ExpectedPaths.Count) { return $false }
        foreach ($p in $currentInventory) {
            if (-not $Cached.ExpectedPaths.Contains($p)) { return $false }
        }
        $rootPrefix = $Root.TrimEnd('\') + '\'
        foreach ($kv in $Cached.Stamps.GetEnumerator()) {
            $full = [IO.Path]::GetFullPath((Join-Path $Root $kv.Key))
            if (-not $full.StartsWith($rootPrefix, [StringComparison]::OrdinalIgnoreCase)) { return $false }
            if ((Get-WinCareFastSha256Hex -Path $full -Hasher $hasher) -ne $kv.Value) { return $false }
        }
        return $true
    }
    catch {
        return $false
    }
    finally {
        $hasher.Dispose()
    }
}

function Confirm-WinCareEngine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$EngineRoot,
        [Alias('Profile')][ValidateSet('Standard','Signed')][string]$DistributionProfile = $script:DistributionProfile,
        [switch]$AllowSessionReuse
    )
    $pin = Get-WinCareEnginePin -DistributionProfile $DistributionProfile
    $root = Resolve-WinCareLocalPath -Path $EngineRoot -Directory
    $verifierRaw = Join-Path $root 'Tools/Test-WindowsInspectorPackage.ps1'
    $manifestRaw = Join-Path $root $pin.Manifest
    if (-not (Test-Path -LiteralPath $verifierRaw -PathType Leaf) -or
        -not (Test-Path -LiteralPath $manifestRaw -PathType Leaf)) {
        throw 'LSDR package manifest or verifier is missing.'
    }
    $verifier = Resolve-WinCareLocalPath -Path $verifierRaw
    $manifest = Resolve-WinCareLocalPath -Path $manifestRaw
    $cacheKey = "$root|$DistributionProfile|$($pin.ExecutionMode)|$($pin.ManifestHash)"

    # Safe read-only session reuse: verifies manifest hash, verifier hash, strict non-reparse
    # file count, and every packaged file's SHA-256. Any mismatch forces full fail-closed verification.
    if ($AllowSessionReuse -and $script:SessionEngineCache.ContainsKey($cacheKey)) {
        $cached = $script:SessionEngineCache[$cacheKey]
        if (Test-WinCareSessionProofReusable -Cached $cached -Root $root -Manifest $manifest -Verifier $verifier -Pin $pin) {
            return $cached.Proof
        }
        $script:SessionEngineCache.Remove($cacheKey)
    }

    if ((Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash -ne $pin.ManifestHash -or
        (Get-FileHash -LiteralPath $verifier -Algorithm SHA256).Hash -ne $pin.VerifierHash) {
        throw 'Pinned LSDR package metadata does not match.'
    }
    $arguments = @{ PackageRoot = $root; ManifestPath = $manifest }
    $requireSigning = $DistributionProfile -eq 'Signed'
    if ($requireSigning) {
        $arguments.RequireSignatures = $true
        $arguments.ExpectedThumbprint = $pin.ExpectedSigner
    }
    $proof = & $verifier @arguments
    if (-not $proof.isValid -or $proof.hashStatus -ne 'Passed' -or $proof.signaturesRequired -ne $requireSigning) {
        throw 'LSDR package integrity or profile verification failed.'
    }
    if ($requireSigning -and ($proof.signatureStatus -ne 'Passed' -or -not $proof.allSignedReady)) {
        throw 'LSDR package signature or publisher verification failed.'
    }
    $result = [pscustomobject]@{
        Root            = $root
        ExecutionMode   = $pin.ExecutionMode
        Release         = $pin.EngineRelease
        SourceCommit    = $pin.SourceCommit
        Profile         = $DistributionProfile
        Contract        = '1.0'
        InspectorSchema = '1.1'
        HashStatus      = $proof.hashStatus
        SignatureStatus = $proof.signatureStatus
        AllSignedReady  = [bool]$proof.allSignedReady
    }
    $inventory = Get-WinCareDirectoryInventoryStrict -Root $root
    $stampBundle = Get-WinCarePackageFileStamps -Root $root -Files @($proof.files) -ManifestPath $manifest -Inventory $inventory
    if ($null -ne $stampBundle) {
        $script:SessionEngineCache[$cacheKey] = [pscustomobject]@{
            Proof         = $result
            Stamps        = $stampBundle.Stamps
            ExpectedPaths = $stampBundle.ExpectedPaths
            VerifiedAtUtc = [datetime]::UtcNow.ToString('o')
        }
    }
    return $result
}

function Invoke-WinCareInspector {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$EngineRoot,[Parameter(Mandatory)][hashtable]$Arguments,[switch]$AllowSessionReuse)
    $mode = [string]$Arguments.Mode
    if ($mode -notin @('Readiness','Resources','Scan','Search','History','Watch','Projects','Network','Apni','Srum','Compare','Report','Port','Inspect')) {
        throw 'Unsupported Inspector request.'
    }
    $proof = Confirm-WinCareEngine -EngineRoot $EngineRoot -AllowSessionReuse:$AllowSessionReuse
    $expectedView = if ($mode -eq 'Report') { 'Scan' } else { $mode }
    if ($Arguments.ContainsKey('Sources')) {
        Import-Module (Join-Path $proof.Root 'Core/InspectorRuntime.psm1') -DisableNameChecking -ErrorAction Stop
        $parameters = $Arguments.Clone()
        $parameters.Remove('Mode')
        $parameters.View = $expectedView
        $packet = Invoke-WIQuery -Parameters $parameters -NoSave
    } else {
        $entry = Join-Path $proof.Root 'Inspect-Windows.ps1'
        $packet = & $entry @Arguments -Format Object -NoSave
    }
    Assert-WinCareInspectorResult -Packet $packet -ExpectedView $expectedView
    return $packet
}

function Assert-WinCareInspectorResult {
    param([object]$Packet,[string]$ExpectedView)
    $contractVersion = Get-WinCareObjectProperty -InputObject $Packet -Name 'contractVersion'
    if (@($Packet).Count -ne 1 -or $null -eq $Packet -or $contractVersion -cne '1.0') {
        throw 'Unexpected LSDR response contract.'
    }
    $extensions = Get-WinCareObjectProperty -InputObject $Packet -Name 'extensions'
    $inspector = Get-WinCareObjectProperty -InputObject $extensions -Name 'inspector'
    if ($null -eq $inspector) { throw 'Unexpected LSDR result shape.' }
    $executionId = [guid]::Empty
    $runId = [guid]::Empty
    $observed = [datetimeoffset]::MinValue
    if ((Get-WinCareObjectProperty -InputObject $inspector -Name 'schemaVersion') -cne '1.1' -or
        ($ExpectedView -and (Get-WinCareObjectProperty -InputObject $inspector -Name 'view') -cne $ExpectedView) -or
        -not [guid]::TryParse([string](Get-WinCareObjectProperty -InputObject $Packet -Name 'executionId'),[ref]$executionId) -or
        -not [guid]::TryParse([string](Get-WinCareObjectProperty -InputObject $Packet -Name 'runId'),[ref]$runId) -or
        -not [datetimeoffset]::TryParse([string](Get-WinCareObjectProperty -InputObject $Packet -Name 'completedAtUtc'),[ref]$observed) -or
        (Get-WinCareObjectProperty -InputObject $Packet -Name 'executionStatus') -notin @('Completed','Partial','Failed','TimedOut','Cancelled') -or
        (Get-WinCareObjectProperty -InputObject $Packet -Name 'dataQuality') -notin @('Complete','Partial','Unavailable','Unsupported') -or
        (Get-WinCareObjectProperty -InputObject $inspector -Name 'coverage') -isnot [array] -or
        (Get-WinCareObjectProperty -InputObject $inspector -Name 'evidence') -isnot [array] -or
        (Get-WinCareObjectProperty -InputObject $Packet -Name 'findings') -isnot [array] -or
        (Get-WinCareObjectProperty -InputObject $Packet -Name 'errors') -isnot [array]) { throw 'Unexpected LSDR result shape.' }
}

function Read-WinCareInspectorReport {
    param([object]$Proof,[string]$Path)
    foreach ($name in @('InspectorCommon','InspectorContracts','InspectorRedaction')) {
        Import-Module (Join-Path $Proof.Root "Core/$name.psm1") -DisableNameChecking -ErrorAction Stop
    }
    $packet = Read-WIJsonDocument -Path $Path -MaxBytes 16MB
    if (-not (Test-WIResult -Result $packet).IsValid) { throw 'Select a valid Inspector report JSON.' }
    Assert-WinCareInspectorResult -Packet $packet
    return (Protect-WIObject -InputObject $packet)
}

Export-ModuleMember -Function Get-WinCareProductVersion,Get-WinCareDefaultEngineRoot,Get-WinCareExecutionContext,Get-WinCareEnginePin,Get-WinCareLocalAppDataPath,Resolve-WinCareLocalPath,Confirm-WinCareEngine,Invoke-WinCareInspector,Read-WinCareInspectorReport
