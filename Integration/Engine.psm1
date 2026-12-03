#requires -Version 5.1
Set-StrictMode -Version Latest
$script:DistributionProfile = 'Standard'
$script:ExpectedSigner = '64151D531E7D16326C56788BA665C7B413563AC4'
$script:EnginePins = @{
    Standard = @{
        Manifest = 'PACKAGE-MANIFEST.json'
        ManifestHash = '7439E35A42932A4C3162332FA75F57E0DABDB2E5D5D82EDF13C839AB022B4581'
        VerifierHash = 'B6587BB7A02271C00FF323C9B0693853FC082AFFF5F307EA1B22ECE767623D91'
        ZipSha256 = 'B3B9B0F8CE5AD178B6BD0434B2C257FA7F1EE332A8426E671FB8A1E270920A63'
    }
    Signed = @{
        Manifest = 'SIGNED-MANIFEST.json'
        ManifestHash = '0B248966B0CFD893F0D70E0A676A28291725AE509EB2238A088071E339A51982'
        VerifierHash = '8307D922ECD2F7B4745FB69F8CA2C62A0BD00945193F2AE7D4F77DF53AB063DC'
        ZipSha256 = 'A5BE33E38D4C7B1DD7A41F05DA5F180FC7404268691FF42E9D481469DF87290E'
    }
}
$script:EngineRelease = '0.2.0-rc.7'
$script:EngineSourceCommit = 'adfa5c0f7b7440511748f79eca62dc98f19c9765'

function Get-WinCareEnginePin {
    [CmdletBinding()]
    param([ValidateSet('Standard','Signed')][string]$Profile = $script:DistributionProfile)
    return [pscustomobject]($script:EnginePins[$Profile].Clone())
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

function Confirm-WinCareEngine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$EngineRoot,
        [ValidateSet('Standard','Signed')][string]$Profile = $script:DistributionProfile
    )
    $pin = Get-WinCareEnginePin -Profile $Profile
    $root = Resolve-WinCareLocalPath -Path $EngineRoot -Directory
    $verifier = Resolve-WinCareLocalPath -Path (Join-Path $root 'Tools/Test-WindowsInspectorPackage.ps1')
    $manifest = Resolve-WinCareLocalPath -Path (Join-Path $root $pin.Manifest)
    if ((Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash -ne $pin.ManifestHash -or
        (Get-FileHash -LiteralPath $verifier -Algorithm SHA256).Hash -ne $pin.VerifierHash) { throw 'Pinned LSDR package metadata does not match.' }
    $arguments = @{PackageRoot=$root; ManifestPath=$manifest}
    $requireSigning = $Profile -eq 'Signed'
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
    return [pscustomobject]@{
        Root=$root; Release=$script:EngineRelease; SourceCommit=$script:EngineSourceCommit
        Profile=$Profile; Contract='1.0'; InspectorSchema='1.1'
        HashStatus=$proof.hashStatus; SignatureStatus=$proof.signatureStatus; AllSignedReady=$proof.allSignedReady
    }
}

function Invoke-WinCareInspector {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$EngineRoot,[Parameter(Mandatory)][hashtable]$Arguments)
    $mode = [string]$Arguments.Mode
    if ($mode -notin @('Readiness','Resources','Scan','Search','History','Watch','Projects','Network','Srum','Compare','Report','Port','Inspect')) {
        throw 'Unsupported Inspector request.'
    }
    $proof = Confirm-WinCareEngine -EngineRoot $EngineRoot
    $expectedView = if ($mode -eq 'Report') { 'Scan' } else { $mode }
    if ($Arguments.ContainsKey('Sources')) {
        # The Inspector console uses this same pinned runtime for source-scoped discovery.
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
    if (@($packet).Count -ne 1 -or $null -eq $packet -or
        $packet.PSObject.Properties['contractVersion'].Value -cne '1.0') { throw 'Unexpected LSDR response contract.' }
    $inspector = $packet.extensions.inspector
    $executionId = [guid]::Empty
    $runId = [guid]::Empty
    $observed = [datetimeoffset]::MinValue
    if ($inspector.schemaVersion -cne '1.1' -or ($ExpectedView -and $inspector.view -cne $ExpectedView) -or
        -not [guid]::TryParse([string]$packet.executionId,[ref]$executionId) -or
        -not [guid]::TryParse([string]$packet.runId,[ref]$runId) -or
        -not [datetimeoffset]::TryParse([string]$packet.completedAtUtc,[ref]$observed) -or
        $packet.executionStatus -notin @('Completed','Partial','Failed','TimedOut','Cancelled') -or
        $packet.dataQuality -notin @('Complete','Partial','Unavailable','Unsupported') -or
        $inspector.coverage -isnot [array] -or $inspector.evidence -isnot [array] -or
        $packet.findings -isnot [array] -or $packet.errors -isnot [array]) { throw 'Unexpected LSDR result shape.' }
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

Export-ModuleMember -Function Get-WinCareEnginePin,Resolve-WinCareLocalPath,Confirm-WinCareEngine,Invoke-WinCareInspector,Read-WinCareInspectorReport
