#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$LsdrZip,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [Alias('Profile')][ValidateSet('Standard','Signed')][string]$DistributionProfile='Standard',
    [ValidatePattern('^[A-Fa-f0-9]{40}$')][string]$SignerThumbprint='',
    [switch]$LocalCandidate
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'Desktop/Engine.psm1') -DisableNameChecking
$zip=Resolve-WinCareLocalPath -Path $LsdrZip
$pin=Get-WinCareEnginePin -DistributionProfile $DistributionProfile
if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $pin.ZipSha256) { throw "The LSDR ZIP does not match the $DistributionProfile pin." }
$output=Resolve-WinCareLocalPath -Path $OutputDirectory -Directory
if ($output.TrimEnd('\').StartsWith($root.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase) -or $output.TrimEnd('\') -eq $root.TrimEnd('\')) {
    throw 'Choose an output directory outside the source checkout.'
}
$dirty=@(& git -C $root --no-optional-locks status --porcelain)
if ($LASTEXITCODE -ne 0 -or $dirty.Count) { throw 'Build from a clean source checkout.' }
$commit=[string](& git -C $root rev-parse HEAD)
if ($LASTEXITCODE -ne 0 -or $commit -notmatch '^[a-f0-9]{40}$') { throw 'Cannot identify the source commit.' }
$sourceEpoch=[string](& git -C $root show -s --format=%ct $commit)
if ($LASTEXITCODE -ne 0 -or $sourceEpoch -notmatch '^\d+$') { throw 'Cannot identify the source timestamp.' }
$sourceTime=[DateTimeOffset]::FromUnixTimeSeconds([long]$sourceEpoch)
$catalog=Import-PowerShellDataFile -LiteralPath (Join-Path $root 'Desktop/Features.psd1')
$certificate=$null
if ($DistributionProfile -eq 'Signed') {
    if ([string]::IsNullOrWhiteSpace($SignerThumbprint)) { throw 'Signed profile requires an explicit -SignerThumbprint.' }
    $certificate=Get-Item -LiteralPath (Join-Path 'Cert:\CurrentUser\My' $SignerThumbprint)
    if (-not $certificate.HasPrivateKey) { throw 'The selected local signer is unavailable.' }
}
$leaf='WinCare-'+$catalog.Version+'-'+$DistributionProfile
$stage=Join-Path $output $leaf
$artifact=Join-Path $output ($leaf+'.zip')
$receipt=Join-Path $output ($leaf+'.json')
if ((Test-Path -LiteralPath $stage) -or (Test-Path -LiteralPath $artifact) -or (Test-Path -LiteralPath $receipt)) { throw 'Specify a fresh output directory.' }
$null=New-Item -ItemType Directory -Path $stage,(Join-Path $stage 'Configuration'),(Join-Path $stage 'Docs'),(Join-Path $stage 'Docs/Qualification'),(Join-Path $stage 'Desktop'),(Join-Path $stage 'Engine'),(Join-Path $stage 'Tests')
$qualDoc = "Docs/Qualification/WinCare-$($catalog.Version).md"
$packageFiles = @('WinCare.ps1','Run.bat','LICENSE','NOTICE.md','README.md','RELEASE-NOTES.md','Configuration/Apps.json','Configuration/Features.json',
    'Docs/Unified-UI-Coverage.md','Docs/Management-Coverage.md','Tests/Test-WinCareDesktop.ps1','Tests/Test-WinCareCandidate.ps1',
    'Tests/WinCare.Integration.Tests.ps1')
if (Test-Path -LiteralPath (Join-Path $root $qualDoc) -PathType Leaf) { $packageFiles += $qualDoc }
foreach ($file in $packageFiles) {
    Copy-Item -LiteralPath (Join-Path $root $file) -Destination (Join-Path $stage $file)
}
Get-ChildItem -LiteralPath (Join-Path $root 'Desktop') | Copy-Item -Destination (Join-Path $stage 'Desktop') -Recurse
$signedScriptCount=0
if ($DistributionProfile -eq 'Signed') {
    $adapter=Join-Path $stage 'Desktop/Engine.psm1'
    $source=[IO.File]::ReadAllText($adapter)
    $marker='$script:DistributionProfile = ''Standard'''
    if ([regex]::Matches($source,[regex]::Escape($marker)).Count -ne 1) { throw 'Cannot bind the Signed runtime profile.' }
    $source=$source.Replace($marker,'$script:DistributionProfile = ''Signed''')
    [IO.File]::WriteAllText($adapter,$source,[Text.UTF8Encoding]::new($true))
    foreach ($script in @(Get-ChildItem -LiteralPath $stage -Recurse -File | Where-Object Extension -in @('.ps1','.psm1','.psd1'))) {
        $signature=Set-AuthenticodeSignature -LiteralPath $script.FullName -Certificate $certificate -HashAlgorithm SHA256
        if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $SignerThumbprint) { throw ('Signing failed: '+$script.Name) }
        $signedScriptCount++
    }
}
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
$engine=Join-Path $stage 'Engine/LSDR'
[IO.Compression.ZipFile]::ExtractToDirectory($zip,$engine)
$engineProof=Confirm-WinCareEngine -EngineRoot $engine -DistributionProfile $DistributionProfile
$signer=if ($certificate) { $certificate.Thumbprint } else { $null }
$paths=[string[]]@(Get-ChildItem -LiteralPath $stage -Recurse -File | ForEach-Object {$_.FullName.Substring($stage.Length+1).Replace('\','/')})
[Array]::Sort($paths,[StringComparer]::Ordinal)
$files=@(foreach($path in $paths) {
    $file=Get-Item -LiteralPath (Join-Path $stage $path)
    [pscustomobject]@{path=$path;sizeBytes=$file.Length;sha256=(Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash}
})
$manifest=[ordered]@{
    schemaVersion='1.0';productVersion=$catalog.Version;sourceCommit=$commit;sourceTreeDirty=$false
    profile=$DistributionProfile;engineRelease=$engineProof.Release;engineSourceCommit=$engineProof.SourceCommit
    engineZipSha256=$pin.ZipSha256;signerThumbprint=$signer
    shellSignedScripts=$signedScriptCount;signingState=if($certificate){'SignedLocally'}else{'UnsignedBuild'}
    distribution=if($LocalCandidate){'LocalCandidate'}else{'PublicPrerelease'}
    builtAtUtc=$sourceTime.ToString('o');sourceTimestampUtc=$sourceTime.ToString('o');files=$files
}
$packageManifest=Join-Path $stage 'WINCARE-MANIFEST.json'
$manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $packageManifest -Encoding UTF8
$zipStream=[IO.File]::Open($artifact,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
try {
    $archive=[IO.Compression.ZipArchive]::new($zipStream,[IO.Compression.ZipArchiveMode]::Create)
    try {
        $members=[string[]](@($files | ForEach-Object path)+@('WINCARE-MANIFEST.json'))
        [Array]::Sort($members,[StringComparer]::Ordinal)
        foreach($member in $members) {
            $entry=$archive.CreateEntry($member,[IO.Compression.CompressionLevel]::Optimal)
            $entry.LastWriteTime=$sourceTime
            $sourceStream=[IO.File]::OpenRead((Join-Path $stage $member))
            try {
                $targetStream=$entry.Open()
                try {$sourceStream.CopyTo($targetStream)}finally{$targetStream.Dispose()}
            } finally {$sourceStream.Dispose()}
        }
    } finally {$archive.Dispose()}
} finally {$zipStream.Dispose()}
$summary=[ordered]@{
    artifact=$artifact;sha256=(Get-FileHash -LiteralPath $artifact -Algorithm SHA256).Hash
    manifestSha256=(Get-FileHash -LiteralPath $packageManifest -Algorithm SHA256).Hash;fileCount=$files.Count+1
    sourceCommit=$commit;release=$catalog.Version;profile=$DistributionProfile;signerThumbprint=$signer;distribution=$manifest.distribution
    packagedAtUtc=[datetime]::UtcNow.ToString('o')
}
$summary | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $receipt -Encoding UTF8
[pscustomobject]$summary
