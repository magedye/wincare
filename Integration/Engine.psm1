#requires -Version 5.1
Set-StrictMode -Version Latest
$script:ExpectedSigner = '64151D531E7D16326C56788BA665C7B413563AC4'
$script:ManifestHash = '94C8A7CD3463F593BE967F53B7418852809A2C0407DF232DE4C19AE393602E3E'
$script:VerifierHash = '7DB16B2B8206596347A4E836EBD4EAEC39947E59C1C490502E3CB40FA7FC02BB'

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
    param([Parameter(Mandatory)][string]$EngineRoot)
    $root = Resolve-WinCareLocalPath -Path $EngineRoot -Directory
    $verifier = Resolve-WinCareLocalPath -Path (Join-Path $root 'Tools/Test-WindowsInspectorPackage.ps1')
    $manifest = Resolve-WinCareLocalPath -Path (Join-Path $root 'SIGNED-MANIFEST.json')
    if ((Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash -ne $script:ManifestHash -or
        (Get-FileHash -LiteralPath $verifier -Algorithm SHA256).Hash -ne $script:VerifierHash) { throw 'Pinned LSDR package metadata does not match.' }
    $proof = & $verifier -PackageRoot $root -ManifestPath $manifest -RequireSignatures -ExpectedThumbprint $script:ExpectedSigner
    if (-not $proof.isValid -or $proof.hashStatus -ne 'Passed' -or $proof.signatureStatus -ne 'Passed' -or
        -not $proof.allSignedReady) { throw 'LSDR package integrity or publisher verification failed.' }
    return [pscustomobject]@{
        Root=$root; Release='0.2.0-rc.5'; Contract='1.0'; InspectorSchema='1.1'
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

Export-ModuleMember -Function Resolve-WinCareLocalPath,Confirm-WinCareEngine,Invoke-WinCareInspector
