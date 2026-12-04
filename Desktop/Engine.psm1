#requires -Version 5.1
Set-StrictMode -Version Latest
$script:DistributionProfile = 'Standard'
$script:ExpectedSigner = '64151D531E7D16326C56788BA665C7B413563AC4'
$script:EnginePins = @{
    Standard = @{
        Manifest     = 'PACKAGE-MANIFEST.json'
        ManifestHash = '51622D21AE45AB2BE9EE26C775019806077F1E6FF986F0777089C98E43772099'
        VerifierHash = '75FF92C4810AB2AAC7F33372AB08192CC2CC4155A8E06D97FE1FF4A04C65DE0B'
        ZipSha256    = '0727602127a5468d47ad11efac8affcabbc22257f9618a68b30d1f215f9934c8'
    }
    Signed = @{
        Manifest     = 'SIGNED-MANIFEST.json'
        ManifestHash = '4552CCC0F1528CB7AD46E6E70BF2539010BCF1B704AA76BAFF63747EDA6D8AA6'
        VerifierHash = 'DBF9633F6C272AD0864B6590C8E5D31CC0BC76A886E0F3CF03ACACF6EAFDD8A0'
        ZipSha256    = '26366104DD0DBA1690FBE43B34CE61E2732912CE2C0C4A76BF09882B3FE21085'
    }
}
$script:EngineRelease = '0.3.0-rc.2'
$script:EngineSourceCommit = '7b1562392c034a9a90b551bfa8f649b6c3a4a6c0'
$script:SessionEngineCache = @{}

function Get-WinCareEnginePin {
    [CmdletBinding()]
    param([Alias('Profile')][ValidateSet('Standard','Signed')][string]$DistributionProfile = $script:DistributionProfile)
    return [pscustomobject]($script:EnginePins[$DistributionProfile].Clone())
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

function Get-WinCareExecutableStamps {
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][object[]]$Files)
    $stamps = @{}
    foreach ($entry in $Files) {
        $rel = [string]$entry.path
        $ext = [IO.Path]::GetExtension($rel)
        # Cover executables AND manifest/config/module JSON files so config tampering never slips past reuse.
        if ($ext -notin @('.ps1','.psm1','.psd1','.dll','.json')) { continue }
        $full = Resolve-WinCareLocalPath -Path (Join-Path $Root $rel)
        $stamps[$rel] = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash
    }
    return $stamps
}

function Test-WinCareSessionProofReusable {
    param([object]$Cached,[string]$Root,[string]$Manifest,[string]$Verifier,[object]$Pin)
    if ($null -eq $Cached) { return $false }
    if ((Get-FileHash -LiteralPath $Manifest -Algorithm SHA256).Hash -ne $Pin.ManifestHash -or
        (Get-FileHash -LiteralPath $Verifier -Algorithm SHA256).Hash -ne $Pin.VerifierHash) { return $false }
    foreach ($kv in $Cached.Stamps.GetEnumerator()) {
        $rawPath = Join-Path $Root $kv.Key
        try {
            $safePath = Resolve-WinCareLocalPath -Path $rawPath
        }
        catch { return $false }
        if ((Get-FileHash -LiteralPath $safePath -Algorithm SHA256).Hash -ne $kv.Value) { return $false }
    }
    return $true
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
    $verifier = Resolve-WinCareLocalPath -Path (Join-Path $root 'Tools/Test-WindowsInspectorPackage.ps1')
    $manifest = Resolve-WinCareLocalPath -Path (Join-Path $root $pin.Manifest)
    $cacheKey = "$root|$DistributionProfile"

    # Safe read-only session reuse: verifies manifest hash, verifier hash, and every
    # executable's size+timestamp. Any modification forces full fail-closed verification.
    if ($AllowSessionReuse -and $script:SessionEngineCache.ContainsKey($cacheKey)) {
        $cached = $script:SessionEngineCache[$cacheKey]
        if (Test-WinCareSessionProofReusable -Cached $cached -Root $root -Manifest $manifest -Verifier $verifier -Pin $pin) {
            return $cached.Proof
        }
        $script:SessionEngineCache.Remove($cacheKey)
    }

    if ((Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash -ne $pin.ManifestHash -or
        (Get-FileHash -LiteralPath $verifier -Algorithm SHA256).Hash -ne $pin.VerifierHash) { throw 'Pinned LSDR package metadata does not match.' }
    $arguments = @{PackageRoot=$root; ManifestPath=$manifest}
    $requireSigning = $DistributionProfile -eq 'Signed'
    if ($requireSigning) {
        $arguments.RequireSignatures = $true
        $arguments.ExpectedThumbprint = $script:ExpectedSigner
    }
    $proof = & $verifier @arguments
    if (-not $proof.isValid -or $proof.hashStatus -ne 'Passed' -or $proof.signaturesRequired -ne $requireSigning) {
        throw 'LSDR package integrity or profile verification failed.'
    }
    if ($requireSigning -and ($proof.signatureStatus -ne 'Passed' -or -not $proof.allSignedReady)) {
        throw 'LSDR package signature or publisher verification failed.'
    }
    $result = [pscustomobject]@{
        Root=$root; Release=$script:EngineRelease; SourceCommit=$script:EngineSourceCommit
        Profile=$DistributionProfile; Contract='1.0'; InspectorSchema='1.1'
        HashStatus=$proof.hashStatus; SignatureStatus=$proof.signatureStatus; AllSignedReady=[bool]$proof.allSignedReady
    }
    $stamps = Get-WinCareExecutableStamps -Root $root -Files @($proof.files)
    if ($null -ne $stamps) {
        $script:SessionEngineCache[$cacheKey] = [pscustomobject]@{ Proof=$result; Stamps=$stamps; VerifiedAtUtc=[datetime]::UtcNow.ToString('o') }
    }
    return $result
}

function Invoke-WinCareInspector {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$EngineRoot,[Parameter(Mandatory)][hashtable]$Arguments,[switch]$AllowSessionReuse)
    $mode = [string]$Arguments.Mode
    if ($mode -notin @('Readiness','Resources','Scan','Search','History','Watch','Projects','Network','Srum','Compare','Report','Port','Inspect')) {
        throw 'Unsupported Inspector request.'
    }
    $proof = Confirm-WinCareEngine -EngineRoot $EngineRoot -AllowSessionReuse:$AllowSessionReuse
    $expectedView = if ($mode -eq 'Report') { 'Scan' } else { $mode }
    if ($Arguments.ContainsKey('Sources')) {
        Import-Module (Join-Path $proof.Root 'Core/InspectorRuntime.psm1') -DisableNameChecking -ErrorAction Stop
        $parameters=$Arguments.Clone()
        $parameters.Remove('Mode')
        $parameters.View=$expectedView
        $packet=Invoke-WIQuery -Parameters $parameters -NoSave
    } else {
        $entry = Join-Path $proof.Root 'Inspect-Windows.ps1'
        $packet = & $entry @Arguments -Format Object -NoSave
    }
    Assert-WinCareInspectorResult -Packet $packet -ExpectedView $expectedView
    return $packet
}

function Assert-WinCareInspectorResult {
    param([object]$Packet,[string]$ExpectedView)
    if (@($Packet).Count -ne 1 -or $null -eq $Packet -or
        $Packet.PSObject.Properties['contractVersion'].Value -cne '1.0') { throw 'Unexpected LSDR response contract.' }
    $inspector = $Packet.extensions.inspector
    $executionId = [guid]::Empty
    $runId = [guid]::Empty
    $observed = [datetimeoffset]::MinValue
    if ($inspector.schemaVersion -cne '1.1' -or ($ExpectedView -and $inspector.view -cne $ExpectedView) -or
        -not [guid]::TryParse([string]$Packet.executionId,[ref]$executionId) -or
        -not [guid]::TryParse([string]$Packet.runId,[ref]$runId) -or
        -not [datetimeoffset]::TryParse([string]$Packet.completedAtUtc,[ref]$observed) -or
        $Packet.executionStatus -notin @('Completed','Partial','Failed','TimedOut','Cancelled') -or
        $Packet.dataQuality -notin @('Complete','Partial','Unavailable','Unsupported') -or
        $inspector.coverage -isnot [array] -or $inspector.evidence -isnot [array] -or
        $Packet.findings -isnot [array] -or $Packet.errors -isnot [array]) { throw 'Unexpected LSDR result shape.' }
}

function Read-WinCareInspectorReport {
    param([object]$Proof,[string]$Path)
    foreach ($name in @('InspectorCommon','InspectorContracts','InspectorRedaction')) {
        Import-Module (Join-Path $Proof.Root "Core/$name.psm1") -DisableNameChecking -ErrorAction Stop
    }
    $packet=Read-WIJsonDocument -Path $Path -MaxBytes 16MB
    if (-not (Test-WIResult -Result $packet).IsValid) { throw 'Select a valid Inspector report JSON.' }
    Assert-WinCareInspectorResult -Packet $packet
    return (Protect-WIObject -InputObject $packet)
}

Export-ModuleMember -Function Get-WinCareEnginePin,Get-WinCareLocalAppDataPath,Resolve-WinCareLocalPath,Confirm-WinCareEngine,Invoke-WinCareInspector,Read-WinCareInspectorReport
