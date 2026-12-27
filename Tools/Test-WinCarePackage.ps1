#requires -Version 5.1
<#
.SYNOPSIS
    Read-only integrity verifier for an extracted WinCare v2 package.
.DESCRIPTION
    Validates WINCARE-MANIFEST.json, verifies exact file membership (no missing,
    modified, extra, or reparse-point files), validates optional Authenticode
    signatures for Signed packages, and runs Confirm-WinCareEngine from the
    extracted package's Desktop/Engine.psm1 in a clean Windows PowerShell 5.1 process.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$PackageRoot,

    [ValidateSet('Standard', 'Signed')]
    [string]$ExpectedProfile
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath($PackageRoot).TrimEnd('\')
if ($root -notmatch '^[A-Za-z]:\\' -or -not (Test-Path -LiteralPath $root -PathType Container)) {
    throw 'PackageRoot must be an existing absolute local directory.'
}

$manifestPath = Join-Path $root 'WINCARE-MANIFEST.json'
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    throw "WINCARE-MANIFEST.json not found in $root"
}

$manifest = [IO.File]::ReadAllText($manifestPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
if ($manifest.schemaVersion -ne '1.0' -or $null -eq $manifest.files -or @($manifest.files).Count -eq 0) {
    throw 'WINCARE-MANIFEST.json is invalid or empty.'
}
if ($ExpectedProfile -and $manifest.profile -ne $ExpectedProfile) {
    throw "Expected package profile '$ExpectedProfile', but manifest declares '$($manifest.profile)'."
}

$errors = [System.Collections.Generic.List[string]]::new()
$seen = @{}

foreach ($entry in @($manifest.files)) {
    $rel = [string]$entry.path
    if ([string]::IsNullOrWhiteSpace($rel) -or $rel -match '(^/|\\|:|(^|/)\.\.?(/|$))') {
        $errors.Add("Unsafe manifest path: $rel")
        continue
    }
    if ($rel -match '^(?i:Legacy|Scripts|Regfiles|Schemas|Packaging|my-inbox|dist|\.wincare-dev)/' -or
        $rel -match '(?i)(^|/)Legacy/' -or
        $rel -match '(?i)(^|/)Reference/' -or
        $rel -match '(?i)(^|/)Retired-WinCare-Carried-Assets/' -or
        $rel -match '(?i)(^|/)Apni[^/]*$' -or
        $rel -match '^Docs/Qualification/(?:WinCare-|APNI-)') {
        $errors.Add("Forbidden package path: $rel")
        continue
    }
    $key = $rel.ToLowerInvariant()
    if ($seen.ContainsKey($key)) {
        $errors.Add("Duplicate manifest path: $rel")
        continue
    }
    $seen[$key] = $true
    $full = [IO.Path]::GetFullPath((Join-Path $root $rel))
    if (-not $full.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) {
        $errors.Add("Manifest path escapes package root: $rel")
        continue
    }
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
        $errors.Add("Missing package file: $rel")
        continue
    }
    $item = Get-Item -LiteralPath $full -Force
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        $errors.Add("Reparse point detected: $rel")
        continue
    }
    $actualHash = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash
    if ($item.Length -ne [long]$entry.sizeBytes -or $actualHash -ne ([string]$entry.sha256).ToUpperInvariant()) {
        $errors.Add("Hash or size mismatch: $rel")
    }
    if ($manifest.profile -eq 'Signed' -and $item.Extension -in @('.ps1', '.psm1', '.psd1', '.dll')) {
        $sig = Get-AuthenticodeSignature -LiteralPath $full
        if ($sig.Status -ne 'Valid' -or $null -eq $sig.SignerCertificate -or
            $sig.SignerCertificate.Thumbprint -ne ([string]$manifest.signerThumbprint).ToUpperInvariant()) {
            $errors.Add("Invalid Authenticode signature: $rel")
        }
    }
}

# Detect extra untracked files or reparse points inside the extracted package.
$queue = New-Object 'System.Collections.Generic.Queue[string]'
$queue.Enqueue($root)
while ($queue.Count -gt 0) {
    $dir = $queue.Dequeue()
    foreach ($child in @(Get-ChildItem -LiteralPath $dir -Force)) {
        $rel = $child.FullName.Substring($root.Length + 1).Replace('\', '/')
        if (($child.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            $errors.Add("Reparse point inside package: $rel")
            continue
        }
        if ($child.PSIsContainer) {
            $queue.Enqueue($child.FullName)
            continue
        }
        if ($rel -eq 'WINCARE-MANIFEST.json') { continue }
        if (-not $seen.ContainsKey($rel.ToLowerInvariant())) {
            $errors.Add("Unexpected extra file in package: $rel")
        }
    }
}

# Verify internal engine using the package's own Desktop/Engine.psm1 in a clean PS 5.1 child process
# via inline -Command (never executes an unsigned temporary .ps1, preserving AllSigned compatibility).
$engineProof = $null
if ($errors.Count -eq 0) {
    $powershell51 = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $engineModule = Join-Path $root 'Desktop\Engine.psm1'
    $engineRoot = Join-Path $root 'Engine\LSDR'
    $prevMod = $env:WC_PKG_MOD
    $prevEng = $env:WC_PKG_ENG
    $prevProf = $env:WC_PKG_PROF
    try {
        $env:WC_PKG_MOD = $engineModule
        $env:WC_PKG_ENG = $engineRoot
        $env:WC_PKG_PROF = [string]$manifest.profile
        $cmd = "& { Set-StrictMode -Version Latest; `$ErrorActionPreference = 'Stop'; Import-Module `$env:WC_PKG_MOD -Force -DisableNameChecking; [pscustomobject]@{ ProductVersion = (Get-WinCareProductVersion); Proof = (Confirm-WinCareEngine -EngineRoot `$env:WC_PKG_ENG -DistributionProfile `$env:WC_PKG_PROF) } | ConvertTo-Json -Depth 6 }`n`n"
        $raw = $cmd | & $powershell51 -NoProfile -NonInteractive -Command -
        if ($LASTEXITCODE -ne 0) {
            $errors.Add("Engine verification failed with exit code $LASTEXITCODE.")
        }
        else {
            $parsed = ($raw -join "`n") | ConvertFrom-Json
            $engineProof = $parsed.Proof
            if ($parsed.ProductVersion -ne $manifest.productVersion) {
                $errors.Add("VERSION mismatch: package VERSION '$($parsed.ProductVersion)' vs manifest '$($manifest.productVersion)'.")
            }
            if ($engineProof.ExecutionMode -ne 'Packaged' -or $engineProof.HashStatus -ne 'Passed') {
                $errors.Add("Unexpected engine proof state: Mode=$($engineProof.ExecutionMode), HashStatus=$($engineProof.HashStatus).")
            }
        }
    }
    finally {
        $env:WC_PKG_MOD = $prevMod
        $env:WC_PKG_ENG = $prevEng
        $env:WC_PKG_PROF = $prevProf
    }
}

$result = [pscustomobject]@{
    isValid         = ($errors.Count -eq 0)
    packageRoot     = $root
    productVersion  = [string]$manifest.productVersion
    profile         = [string]$manifest.profile
    sourceCommit    = [string]$manifest.sourceCommit
    engineRelease   = [string]$manifest.engineRelease
    verifiedFiles   = $seen.Count
    engineProof     = $engineProof
    errors          = $errors.ToArray()
}

if (-not $result.isValid) {
    throw ("WinCare package verification failed ($($errors.Count) error(s)): " + ($errors -join '; '))
}
return $result
