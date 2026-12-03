#requires -Version 5.1
Set-StrictMode -Version Latest
$script:DistributionProfile = 'Standard'
$script:ExpectedSigner = '64151D531E7D16326C56788BA665C7B413563AC4'
$script:EnginePins = @{
    Standard = @{
        Manifest = 'PACKAGE-MANIFEST.json'
        ManifestHash = '545EF35E678C3DFA9C9568CCB02A5CCB70A44BB1169D77DA3AB2078FC418177D'
        VerifierHash = 'C9964E459C499E464C7F1C92A898FF4BAA9816684BF9EF8AECA031B7CE0DBACB'
        ZipSha256 = 'ADD461C72C3F5F68FEFF5E3B870D6EC6348253D8BE2B18C1BCE82B2DF9EFEEA4'
    }
    Signed = @{
        Manifest = 'SIGNED-MANIFEST.json'
        ManifestHash = '5DD6444A4B0AA7F95990560562374879A15080694DF52DB84015E4BF78CF6818'
        VerifierHash = 'E7E6B0EAD69C587150D9F06F1E67E8C48CD32EE09708F75B869BF8FF65989A77'
        ZipSha256 = '2D8EC6AAB815DF58266DFE0659927DBCF4B7A9C31A581550335BCE8627915572'
    }
}
$script:EngineRelease = '0.2.0-rc.6'
$script:EngineSourceCommit = 'b40d36c8a0bbd1299c243ecb659ae909ef883379'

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
    if ($mode -notin @('Readiness','Resources','Scan','History','Projects','Network','Srum','Compare','Report','Port','Inspect')) {
        throw 'Unsupported Inspector request.'
    }
    $proof = Confirm-WinCareEngine -EngineRoot $EngineRoot
    $entry = Join-Path $proof.Root 'Inspect-Windows.ps1'
    $packet = & $entry @Arguments -Format Object -NoSave
    if (@($packet).Count -ne 1 -or $null -eq $packet -or
        $packet.PSObject.Properties['contractVersion'].Value -cne $proof.Contract) { throw 'Unexpected LSDR response contract.' }
    $inspector = $packet.extensions.inspector
    $expectedView = if ($mode -eq 'Report') { 'Scan' } else { $mode }
    $executionId = [guid]::Empty
    $runId = [guid]::Empty
    $observed = [datetimeoffset]::MinValue
    if ($inspector.schemaVersion -cne $proof.InspectorSchema -or $inspector.view -cne $expectedView -or
        -not [guid]::TryParse([string]$packet.executionId,[ref]$executionId) -or
        -not [guid]::TryParse([string]$packet.runId,[ref]$runId) -or
        -not [datetimeoffset]::TryParse([string]$packet.completedAtUtc,[ref]$observed) -or
        $packet.executionStatus -notin @('Completed','Partial','Failed','TimedOut','Cancelled') -or
        $packet.dataQuality -notin @('Complete','Partial','Unavailable','Unsupported') -or
        $inspector.coverage -isnot [array] -or $inspector.evidence -isnot [array] -or
        $packet.findings -isnot [array] -or $packet.errors -isnot [array]) { throw 'Unexpected LSDR result shape.' }
    return $packet
}

Export-ModuleMember -Function Get-WinCareEnginePin,Resolve-WinCareLocalPath,Confirm-WinCareEngine,Invoke-WinCareInspector
