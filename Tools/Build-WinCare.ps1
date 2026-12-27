#requires -Version 5.1
<#
.SYNOPSIS
    Authoritative WinCare v2 build, dev-preparation, and packaging entry point.
.DESCRIPTION
    Coordinates internal LSDR engine preparation, SQLite adapter provenance verification,
    build-time integrity binding into Desktop/Engine.psm1, deterministic ZIP packaging,
    and receipt generation from a single authoritative entry point.

    Modes:
      -PrepareDev : Prepares a verified gitignored development engine under .wincare-dev/
                    for local source-checkout execution without weakening integrity checks.
      Default     : Builds a Standard (default, unsigned) or optional Signed distributable
                    WinCare ZIP package and .manifest.json receipt into -OutputDirectory.
.EXAMPLE
    .\Tools\Build-WinCare.ps1 -PrepareDev
.EXAMPLE
    .\Tools\Build-WinCare.ps1 -OutputDirectory C:\Temp\wincare-out
#>
[CmdletBinding(DefaultParameterSetName = 'Package')]
param(
    [Parameter(ParameterSetName = 'PrepareDev', Mandatory)]
    [switch]$PrepareDev,

    [Parameter(ParameterSetName = 'Package', Mandatory)]
    [string]$OutputDirectory,

    [Parameter(ParameterSetName = 'Package')]
    [Alias('Profile')]
    [ValidateSet('Standard', 'Signed')]
    [string]$DistributionProfile = 'Standard',

    [Parameter(ParameterSetName = 'Package')]
    [ValidatePattern('^$|^[A-Fa-f0-9]{40}$')]
    [string]$SignerThumbprint = '',

    [Parameter(ParameterSetName = 'Package')]
    [switch]$LocalCandidate,

    [Parameter(ParameterSetName = 'Package')]
    [switch]$AllowDirtyTree
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot -Parent
$lsdrRoot = Join-Path $root 'Engine\LSDR'
$lsdrBuildScript = Join-Path $lsdrRoot 'Tools\Build-Release.ps1'
$lsdrSignScript = Join-Path $lsdrRoot 'Tools\Sign-WindowsInspector.ps1'
$lsdrSqliteScript = Join-Path $lsdrRoot 'Tools\Build-SqliteAdapter.ps1'
$powershell51 = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'

Import-Module (Join-Path $root 'Desktop\Engine.psm1') -Force -DisableNameChecking

function Resolve-WinCareBuildOutputDirectory {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$SourceRoot
    )
    if ($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.Substring(2) -match '[:*?"]' -or
        $Path -match '[\x00-\x1F]' -or $Path.Length -gt 1024) {
        throw 'OutputDirectory must be an absolute local path.'
    }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    $driveRoot = [IO.Path]::GetPathRoot($full)
    if (([IO.DriveInfo]::new($driveRoot)).DriveType -notin @('Fixed', 'Removable', 'Ram')) {
        throw 'OutputDirectory must reside on a local disk.'
    }
    $normalizedRoot = [IO.Path]::GetFullPath($SourceRoot).TrimEnd('\')
    if ($full.StartsWith($normalizedRoot + '\', [StringComparison]::OrdinalIgnoreCase) -or
        $full.Equals($normalizedRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Choose an output directory outside the source checkout.'
    }
    $cursor = $driveRoot
    $ancestor = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
    if ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'OutputDirectory drive root is a reparse point.'
    }
    foreach ($part in $full.Substring($driveRoot.Length).Split([char[]]@('\', '/'), [StringSplitOptions]::RemoveEmptyEntries)) {
        $cursor = Join-Path $cursor $part
        if (Test-Path -LiteralPath $cursor) {
            $item = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "OutputDirectory traverses a reparse point: $cursor"
            }
            if (-not $item.PSIsContainer) {
                throw "OutputDirectory ancestor is a file, not a directory: $cursor"
            }
        }
    }
    $null = [IO.Directory]::CreateDirectory($full)
    return (Resolve-WinCareLocalPath -Path $full -Directory)
}

function Set-SingleMarkerValue {
    param(
        [Parameter(Mandatory)][string]$Content,
        [Parameter(Mandatory)][string]$Marker,
        [Parameter(Mandatory)][string]$Replacement
    )
    $matches = [regex]::Matches($Content, [regex]::Escape($Marker))
    if ($matches.Count -ne 1) {
        throw "Expected exactly one occurrence of build binding marker: $Marker (found $($matches.Count))."
    }
    return $Content.Replace($Marker, $Replacement)
}

function Invoke-PackagedEngineSelfCheck {
    param(
        [Parameter(Mandatory)][string]$EngineModulePath,
        [Parameter(Mandatory)][string]$EngineRootPath,
        [Parameter(Mandatory)][string]$ProfileName
    )
    if (-not (Test-Path -LiteralPath $powershell51 -PathType Leaf)) {
        throw 'Windows PowerShell 5.1 is required to verify the built engine binding.'
    }
    $prevMod = $env:WC_CHECK_MOD
    $prevEng = $env:WC_CHECK_ENG
    $prevProf = $env:WC_CHECK_PROF
    try {
        $env:WC_CHECK_MOD = $EngineModulePath
        $env:WC_CHECK_ENG = $EngineRootPath
        $env:WC_CHECK_PROF = $ProfileName
        $cmd = "& { Set-StrictMode -Version Latest; `$ErrorActionPreference = 'Stop'; Import-Module `$env:WC_CHECK_MOD -Force -DisableNameChecking; (Confirm-WinCareEngine -EngineRoot `$env:WC_CHECK_ENG -DistributionProfile `$env:WC_CHECK_PROF) | ConvertTo-Json -Depth 5 }`n`n"
        $json = $cmd | & $powershell51 -NoProfile -NonInteractive -Command -
        if ($LASTEXITCODE -ne 0) {
            throw "Built engine verification failed in child PowerShell 5.1 process (exit code $LASTEXITCODE)."
        }
        return (($json -join "`n") | ConvertFrom-Json)
    }
    finally {
        $env:WC_CHECK_MOD = $prevMod
        $env:WC_CHECK_ENG = $prevEng
        $env:WC_CHECK_PROF = $prevProf
    }
}

$productVersion = Get-WinCareProductVersion
$commit = [string](& git -C $root rev-parse HEAD)
if ($LASTEXITCODE -ne 0 -or $commit -notmatch '^[a-f0-9]{40}$') {
    throw 'Cannot identify the source commit.'
}
$sourceEpoch = [string](& git -C $root show -s --format=%ct $commit)
if ($LASTEXITCODE -ne 0 -or $sourceEpoch -notmatch '^\d+$') {
    throw 'Cannot identify the source timestamp.'
}
$sourceTime = [DateTimeOffset]::FromUnixTimeSeconds([long]$sourceEpoch)
$dirtyLines = @(& git -C $root --no-optional-locks status --porcelain)
if ($LASTEXITCODE -ne 0) {
    throw 'Cannot query Git working tree status.'
}
$isDirty = $dirtyLines.Count -gt 0

# Verify SQLite adapter source-to-binary provenance before preparing any runtime engine.
$sqliteProof = & $lsdrSqliteScript -Verify
if (-not $sqliteProof.Verified) {
    throw 'SQLite adapter provenance verification failed.'
}

Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem

if ($PrepareDev) {
    $devBase = Join-Path $root '.wincare-dev'
    $devEngineRoot = Join-Path $devBase 'Engine\LSDR'
    $devPinPath = Join-Path $devBase 'engine-pin.json'
    $tempWork = Join-Path ([IO.Path]::GetTempPath()) ('wc-prepdev-' + [guid]::NewGuid().ToString('N'))
    $lsdrOut = Join-Path $tempWork 'lsdr-out'
    $extractStage = Join-Path $tempWork 'extracted'
    $null = [IO.Directory]::CreateDirectory($lsdrOut)
    $null = [IO.Directory]::CreateDirectory($extractStage)
    try {
        $buildOut = & $lsdrBuildScript -OutputDirectory $lsdrOut -AllowDirtyTree
        $lsdrManifest = @($buildOut | Where-Object { $_ -is [psobject] -and $null -ne $_.PSObject.Properties['zipFileName'] } | Select-Object -Last 1)
        if ($lsdrManifest.Count -ne 1) {
            throw 'Internal LSDR engine build did not return a manifest object.'
        }
        $lsdrZipPath = Join-Path $lsdrOut $lsdrManifest[0].zipFileName
        $lsdrZipSha = (Get-FileHash -LiteralPath $lsdrZipPath -Algorithm SHA256).Hash.ToUpperInvariant()
        [IO.Compression.ZipFile]::ExtractToDirectory($lsdrZipPath, $extractStage)

        $verifierPath = Join-Path $extractStage 'Tools\Test-WindowsInspectorPackage.ps1'
        $manifestPath = Join-Path $extractStage 'PACKAGE-MANIFEST.json'
        $verification = & $verifierPath -PackageRoot $extractStage -ManifestPath $manifestPath
        if (-not $verification.isValid -or $verification.hashStatus -ne 'Passed') {
            throw ('Prepared LSDR development engine failed integrity verification: ' + ($verification.errors -join '; '))
        }

        $manifestSha = (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash.ToUpperInvariant()
        $verifierSha = (Get-FileHash -LiteralPath $verifierPath -Algorithm SHA256).Hash.ToUpperInvariant()

        $null = [IO.Directory]::CreateDirectory((Join-Path $devBase 'Engine'))
        if (Test-Path -LiteralPath $devEngineRoot) {
            Remove-Item -LiteralPath $devEngineRoot -Recurse -Force
        }
        Copy-Item -LiteralPath $extractStage -Destination $devEngineRoot -Recurse -Force

        $pinDoc = [ordered]@{
            schemaVersion        = '1.0'
            mode                 = 'SourceDevelopment'
            profile              = 'Standard'
            productVersion       = $productVersion
            engineRelease        = [string]$lsdrManifest[0].productVersion
            sourceCommit         = $commit
            sourceTreeDirty      = $isDirty
            manifest             = 'PACKAGE-MANIFEST.json'
            manifestSha256       = $manifestSha
            verifierSha256       = $verifierSha
            zipSha256            = $lsdrZipSha
            sqliteAdapterSha256  = $sqliteProof.AssemblySha256
            preparedAtUtc        = [datetime]::UtcNow.ToString('o')
        }
        $pinTmp = $devPinPath + '.tmp'
        [IO.File]::WriteAllText($pinTmp, ($pinDoc | ConvertTo-Json -Depth 4), [Text.UTF8Encoding]::new($false))
        Move-Item -LiteralPath $pinTmp -Destination $devPinPath -Force

        $selfProof = Invoke-PackagedEngineSelfCheck -EngineModulePath (Join-Path $root 'Desktop\Engine.psm1') -EngineRootPath $devEngineRoot -ProfileName 'Standard'
        if ($selfProof.HashStatus -ne 'Passed' -or $selfProof.ExecutionMode -ne 'SourceDevelopment') {
            throw 'Source-development engine self-verification failed.'
        }

        return [pscustomobject]@{
            mode                = 'SourceDevelopment'
            productVersion      = $productVersion
            engineRelease       = [string]$lsdrManifest[0].productVersion
            sourceCommit        = $commit
            sourceTreeDirty     = $isDirty
            engineRoot          = $devEngineRoot
            pinPath             = $devPinPath
            manifestSha256      = $manifestSha
            verifierSha256      = $verifierSha
            zipSha256           = $lsdrZipSha
            sqliteAdapterSha256 = $sqliteProof.AssemblySha256
            preparedAtUtc       = $pinDoc.preparedAtUtc
        }
    }
    finally {
        if (Test-Path -LiteralPath $tempWork) {
            Remove-Item -LiteralPath $tempWork -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# Package build path (Standard or Signed)
if (-not $AllowDirtyTree -and $isDirty) {
    throw 'Build from a clean source checkout (or pass -AllowDirtyTree for local unverified testing only).'
}

$output = Resolve-WinCareBuildOutputDirectory -Path $OutputDirectory -SourceRoot $root
$certificate = $null
if ($DistributionProfile -eq 'Signed') {
    if ([string]::IsNullOrWhiteSpace($SignerThumbprint)) {
        throw 'Signed profile requires an explicit -SignerThumbprint.'
    }
    $certificate = Get-Item -LiteralPath (Join-Path 'Cert:\CurrentUser\My' $SignerThumbprint) -ErrorAction Stop
    $now = [DateTime]::Now
    if (-not $certificate.HasPrivateKey -or $certificate.NotBefore -gt $now -or $certificate.NotAfter -le $now) {
        throw 'The selected local signer certificate is unavailable or outside its validity window.'
    }
    $hasCodeSigningEku = $false
    foreach ($ext in $certificate.Extensions) {
        if ($ext -is [Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]) {
            foreach ($eku in $ext.EnhancedKeyUsages) {
                if ($eku.Value -eq '1.3.6.1.5.5.7.3.3') { $hasCodeSigningEku = $true }
            }
        }
    }
    if (-not $hasCodeSigningEku) {
        throw 'The selected certificate does not explicitly permit Code Signing.'
    }
}

$leaf = 'WinCare-' + $productVersion + '-' + $DistributionProfile
$zipFileName = $leaf + '.zip'
$receiptFileName = $leaf + '.manifest.json'
$artifact = Join-Path $output $zipFileName
$receipt = Join-Path $output $receiptFileName
if ((Test-Path -LiteralPath $artifact) -or (Test-Path -LiteralPath $receipt)) {
    throw 'Specify a fresh output directory; target package or receipt already exists.'
}

$workDir = Join-Path $output ('.build-' + [guid]::NewGuid().ToString('N'))
$lsdrOut = Join-Path $workDir 'lsdr-out'
$stage = Join-Path $workDir $leaf
$null = [IO.Directory]::CreateDirectory($lsdrOut)
try {
    # 1. Build the internal LSDR engine cleanly from Engine/LSDR/
    $lsdrBuildParams = @{ OutputDirectory = $lsdrOut }
    if ($AllowDirtyTree) { $lsdrBuildParams['AllowDirtyTree'] = $true }
    $lsdrBuildOutput = & $lsdrBuildScript @lsdrBuildParams
    $lsdrMeta = @($lsdrBuildOutput | Where-Object { $_ -is [psobject] -and $null -ne $_.PSObject.Properties['zipFileName'] } | Select-Object -Last 1)
    if ($lsdrMeta.Count -ne 1) {
        throw 'Internal LSDR engine build did not return a manifest object.'
    }
    $lsdrZipPath = Join-Path $lsdrOut $lsdrMeta[0].zipFileName
    $engineRelease = [string]$lsdrMeta[0].productVersion
    $engineZipSha256 = (Get-FileHash -LiteralPath $lsdrZipPath -Algorithm SHA256).Hash.ToUpperInvariant()

    # 2. Prepare WinCare staging layout
    foreach ($sub in @('', 'Configuration', 'Docs', 'Docs\Qualification', 'Desktop', 'Engine', 'Tests', 'Tools')) {
        $dirPath = if ($sub) { Join-Path $stage $sub } else { $stage }
        $null = [IO.Directory]::CreateDirectory($dirPath)
    }

    # 2a. Load the explicit package allowlist (separate from Feature Catalog and Active Test Manifest)
    $packageManifestPath = Join-Path $root 'Packaging\PackageManifest.json'
    if (-not (Test-Path -LiteralPath $packageManifestPath -PathType Leaf)) {
        throw 'Packaging/PackageManifest.json is missing.'
    }
    $packageManifest = Get-Content -LiteralPath $packageManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($packageManifest.schemaVersion -ne '1.0' -or @($packageManifest.sourceFiles).Count -eq 0 -or
        @($packageManifest.trackedDirectories).Count -eq 0 -or
        @($packageManifest.forbiddenPathPrefixes).Count -eq 0 -or
        @($packageManifest.forbiddenPathRegexes).Count -eq 0 -or
        [string]$packageManifest.builtEngineRoot -ne 'Engine/LSDR') {
        throw 'Packaging/PackageManifest.json is invalid, empty, or missing required forbidden-path policy.'
    }
    $packageFiles = @($packageManifest.sourceFiles | ForEach-Object { [string]$_ })
    foreach ($relFile in $packageFiles) {
        if ([string]::IsNullOrWhiteSpace($relFile) -or $relFile -match '(^/|\\|:|(^|/)\.\.?(/|$))') {
            throw "Unsafe package manifest source path: $relFile"
        }
        $src = Join-Path $root $relFile
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) {
            throw "Package manifest source file is missing: $relFile"
        }
        $dst = Join-Path $stage $relFile
        $null = [IO.Directory]::CreateDirectory((Split-Path $dst -Parent))
        Copy-Item -LiteralPath $src -Destination $dst -ErrorAction Stop
    }
    foreach ($trackedDirectory in @($packageManifest.trackedDirectories | ForEach-Object { [string]$_ })) {
        if ($trackedDirectory -notmatch '^(Desktop|Engine/LSDR)$') {
            throw "Unsupported package manifest tracked directory: $trackedDirectory"
        }
        $trackedFiles = @(& git --literal-pathspecs -C $root ls-files -- $trackedDirectory)
        if ($LASTEXITCODE -ne 0 -or $trackedFiles.Count -eq 0) {
            throw "Cannot enumerate tracked $trackedDirectory/ files from Git."
        }
        foreach ($relTracked in $trackedFiles) {
            $src = Join-Path $root $relTracked
            $dst = Join-Path $stage $relTracked
            $null = [IO.Directory]::CreateDirectory((Split-Path $dst -Parent))
            Copy-Item -LiteralPath $src -Destination $dst -ErrorAction Stop
        }
    }

    # 3. Extract the freshly built internal LSDR engine into its manifest-declared root
    $stagedEngine = Join-Path $stage ([string]$packageManifest.builtEngineRoot).Replace('/', '\')
    [IO.Compression.ZipFile]::ExtractToDirectory($lsdrZipPath, $stagedEngine)

    # 3a. Enforce the package manifest's forbidden-path rules on every staged file
    $forbiddenPrefixes = @($packageManifest.forbiddenPathPrefixes | ForEach-Object { [string]$_ })
    $forbiddenRegexes = @($packageManifest.forbiddenPathRegexes | ForEach-Object { [string]$_ })
    foreach ($stagedFile in @(Get-ChildItem -LiteralPath $stage -Recurse -File)) {
        $relStaged = $stagedFile.FullName.Substring($stage.Length + 1).Replace('\', '/')
        foreach ($prefix in $forbiddenPrefixes) {
            if ($relStaged.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                throw "Package manifest forbids path: $relStaged"
            }
        }
        foreach ($pattern in $forbiddenRegexes) {
            if ([regex]::IsMatch($relStaged, $pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
                throw "Package manifest forbids path: $relStaged"
            }
        }
    }

    # 4. Sign internal LSDR engine if Signed profile is requested
    $engineManifestName = 'PACKAGE-MANIFEST.json'
    if ($DistributionProfile -eq 'Signed') {
        $signResult = & $lsdrSignScript -PackageRoot $stagedEngine -Thumbprint $SignerThumbprint -Confirm:$false
        if ($signResult.status -ne 'SignedAndVerified' -or -not $signResult.verification.isValid) {
            throw ('Signing internal LSDR engine failed: ' + ($signResult.errors -join '; '))
        }
        $engineManifestName = 'SIGNED-MANIFEST.json'
    }

    # 5. Compute authoritative engine integrity hashes and bind staged Desktop/Engine.psm1
    $stagedEngineManifest = Join-Path $stagedEngine $engineManifestName
    $stagedEngineVerifier = Join-Path $stagedEngine 'Tools\Test-WindowsInspectorPackage.ps1'
    $engineManifestHash = (Get-FileHash -LiteralPath $stagedEngineManifest -Algorithm SHA256).Hash.ToUpperInvariant()
    $engineVerifierHash = (Get-FileHash -LiteralPath $stagedEngineVerifier -Algorithm SHA256).Hash.ToUpperInvariant()
    $signerUpper = if ($certificate) { $certificate.Thumbprint.ToUpperInvariant() } else { '' }

    if ($engineRelease -notmatch '^\d+\.\d+\.\d+(?:-rc\.\d+)?$') {
        throw "Invalid internal LSDR engine release identifier: '$engineRelease'."
    }
    $stagedEngineAdapter = Join-Path $stage 'Desktop\Engine.psm1'
    $adapterSource = [IO.File]::ReadAllText($stagedEngineAdapter, [Text.Encoding]::UTF8)
    $adapterSource = Set-SingleMarkerValue -Content $adapterSource -Marker "`$script:ExecutionMode = 'SourceDevelopment'" -Replacement "`$script:ExecutionMode = 'Packaged'"
    $adapterSource = Set-SingleMarkerValue -Content $adapterSource -Marker "`$script:DistributionProfile = 'Standard'" -Replacement "`$script:DistributionProfile = '$DistributionProfile'"
    $adapterSource = Set-SingleMarkerValue -Content $adapterSource -Marker "`$script:ExpectedSigner = ''" -Replacement "`$script:ExpectedSigner = '$signerUpper'"
    $relMatch = [regex]::Matches($adapterSource, '(?m)^\$script:EngineRelease = ''[^'']+''\r?$')
    if ($relMatch.Count -ne 1) { throw "Expected exactly one EngineRelease binding marker (found $($relMatch.Count))." }
    $adapterSource = $adapterSource.Replace($relMatch[0].Value.TrimEnd("`r"), "`$script:EngineRelease = '$engineRelease'")
    $adapterSource = Set-SingleMarkerValue -Content $adapterSource -Marker "`$script:EngineSourceCommit = ''" -Replacement "`$script:EngineSourceCommit = '$commit'"
    $adapterSource = Set-SingleMarkerValue -Content $adapterSource -Marker "`$script:EngineManifestName = 'PACKAGE-MANIFEST.json'" -Replacement "`$script:EngineManifestName = '$engineManifestName'"
    $adapterSource = Set-SingleMarkerValue -Content $adapterSource -Marker "`$script:EngineManifestHash = ''" -Replacement "`$script:EngineManifestHash = '$engineManifestHash'"
    $adapterSource = Set-SingleMarkerValue -Content $adapterSource -Marker "`$script:EngineVerifierHash = ''" -Replacement "`$script:EngineVerifierHash = '$engineVerifierHash'"
    $adapterSource = Set-SingleMarkerValue -Content $adapterSource -Marker "`$script:EngineZipSha256 = ''" -Replacement "`$script:EngineZipSha256 = '$engineZipSha256'"
    [IO.File]::WriteAllText($stagedEngineAdapter, $adapterSource, [Text.UTF8Encoding]::new($true))

    # 6. Sign WinCare shell scripts (outside Engine/LSDR) if Signed profile is requested
    $signedScriptCount = 0
    if ($DistributionProfile -eq 'Signed') {
        $enginePrefix = $stagedEngine.TrimEnd('\') + '\'
        $shellScripts = @(
            Get-ChildItem -LiteralPath $stage -Recurse -File |
                Where-Object {
                    $_.Extension -in @('.ps1', '.psm1', '.psd1') -and
                    -not $_.FullName.StartsWith($enginePrefix, [StringComparison]::OrdinalIgnoreCase)
                }
        )
        foreach ($scriptFile in $shellScripts) {
            $sig = Set-AuthenticodeSignature -LiteralPath $scriptFile.FullName -Certificate $certificate -HashAlgorithm SHA256
            if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Thumbprint -ne $signerUpper) {
                throw ("Signing failed for WinCare script: $($scriptFile.Name)")
            }
            $signedScriptCount++
        }
    }

    # 7. Self-verify staged engine through the bound Packaged Desktop/Engine.psm1
    $engineProof = Invoke-PackagedEngineSelfCheck -EngineModulePath $stagedEngineAdapter -EngineRootPath $stagedEngine -ProfileName $DistributionProfile
    if ($engineProof.HashStatus -ne 'Passed' -or $engineProof.ExecutionMode -ne 'Packaged') {
        throw 'Staged packaged engine verification failed.'
    }

    # 8. Generate WINCARE-MANIFEST.json with deterministic file inventory
    $paths = [string[]]@(
        Get-ChildItem -LiteralPath $stage -Recurse -File |
            ForEach-Object { $_.FullName.Substring($stage.Length + 1).Replace('\', '/') }
    )
    [Array]::Sort($paths, [StringComparer]::Ordinal)
    $files = @(
        foreach ($relPath in $paths) {
            $fileItem = Get-Item -LiteralPath (Join-Path $stage $relPath)
            [pscustomobject]@{
                path      = $relPath
                sizeBytes = $fileItem.Length
                sha256    = (Get-FileHash -LiteralPath $fileItem.FullName -Algorithm SHA256).Hash
            }
        }
    )

    $signerValue = if ($certificate) { $signerUpper } else { $null }
    $manifest = [ordered]@{
        schemaVersion           = '1.0'
        productVersion          = $productVersion
        sourceCommit            = $commit
        sourceTreeDirty         = $isDirty
        profile                 = $DistributionProfile
        engineRelease           = $engineRelease
        engineSourceCommit      = $commit
        engineManifestName      = $engineManifestName
        engineManifestSha256    = $engineManifestHash
        engineVerifierSha256    = $engineVerifierHash
        engineZipSha256         = $engineZipSha256
        sqliteAdapterSha256     = $sqliteProof.AssemblySha256
        sqliteSourceSha256      = $sqliteProof.SourceSha256
        sqliteFingerprintSha256 = $sqliteProof.FingerprintSha256
        signerThumbprint        = $signerValue
        shellSignedScripts      = $signedScriptCount
        signingState            = if ($certificate) { 'SignedLocally' } else { 'UnsignedBuild' }
        distribution            = if ($LocalCandidate) { 'LocalCandidate' } else { 'PublicPrerelease' }
        builtAtUtc              = $sourceTime.ToString('o')
        sourceTimestampUtc      = $sourceTime.ToString('o')
        files                   = $files
    }
    $packageManifestPath = Join-Path $stage 'WINCARE-MANIFEST.json'
    $manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $packageManifestPath -Encoding UTF8

    # 9. Create deterministic ZIP archive
    $zipStream = [IO.File]::Open($artifact, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
    try {
        $archive = [IO.Compression.ZipArchive]::new($zipStream, [IO.Compression.ZipArchiveMode]::Create)
        try {
            $members = [string[]](@($files | ForEach-Object path) + @('WINCARE-MANIFEST.json'))
            [Array]::Sort($members, [StringComparer]::Ordinal)
            foreach ($member in $members) {
                $entry = $archive.CreateEntry($member, [IO.Compression.CompressionLevel]::Optimal)
                $entry.LastWriteTime = $sourceTime
                $sourceStream = [IO.File]::OpenRead((Join-Path $stage $member))
                try {
                    $targetStream = $entry.Open()
                    try { $sourceStream.CopyTo($targetStream) } finally { $targetStream.Dispose() }
                }
                finally { $sourceStream.Dispose() }
            }
        }
        finally { $archive.Dispose() }
    }
    finally { $zipStream.Dispose() }

    # 10. Write authoritative build receipt (.manifest.json)
    $artifactInfo = Get-Item -LiteralPath $artifact
    $summary = [ordered]@{
        schemaVersion        = '1.0'
        productVersion       = $productVersion
        release              = $productVersion
        profile              = $DistributionProfile
        distribution         = $manifest.distribution
        artifact             = $artifact
        zipFileName          = $zipFileName
        receiptPath          = $receipt
        sha256               = (Get-FileHash -LiteralPath $artifact -Algorithm SHA256).Hash
        manifestSha256       = (Get-FileHash -LiteralPath $packageManifestPath -Algorithm SHA256).Hash
        sizeBytes            = $artifactInfo.Length
        fileCount            = $files.Count + 1
        sourceCommit         = $commit
        sourceTreeDirty      = $isDirty
        engineRelease        = $engineRelease
        engineSourceCommit   = $commit
        engineManifestSha256 = $engineManifestHash
        engineVerifierSha256 = $engineVerifierHash
        engineZipSha256      = $engineZipSha256
        sqliteAdapterSha256  = $sqliteProof.AssemblySha256
        signerThumbprint     = $signerValue
        packagedAtUtc        = [datetime]::UtcNow.ToString('o')
    }
    $summary | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $receipt -Encoding UTF8
    return [pscustomobject]$summary
}
finally {
    if (Test-Path -LiteralPath $workDir) {
        Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
