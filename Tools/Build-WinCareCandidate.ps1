#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$LsdrZip,
    [Parameter(Mandatory)][string]$OutputDirectory
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'Integration/Engine.psm1') -DisableNameChecking
$zip=Resolve-WinCareLocalPath -Path $LsdrZip
if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne '2FEB520AB6B6F11098F05565DDEE3CA8C26CDD84541F342B46BE2A29909E1099') { throw 'The LSDR ZIP does not match the RC5 pin.' }
$output=Resolve-WinCareLocalPath -Path $OutputDirectory -Directory
if ($output.TrimEnd('\').StartsWith($root.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase) -or $output.TrimEnd('\') -eq $root.TrimEnd('\')) {
    throw 'Choose an output directory outside the source checkout.'
}
$dirty=@(& git -C $root --no-optional-locks status --porcelain)
if ($LASTEXITCODE -ne 0 -or $dirty.Count) { throw 'Build from a clean source checkout.' }
$commit=[string](& git -C $root rev-parse HEAD)
if ($LASTEXITCODE -ne 0 -or $commit -notmatch '^[a-f0-9]{40}$') { throw 'Cannot identify the source commit.' }
$catalog=Import-PowerShellDataFile -LiteralPath (Join-Path $root 'Integration/Features.psd1')
$certificate=Get-Item -LiteralPath 'Cert:\CurrentUser\My\64151D531E7D16326C56788BA665C7B413563AC4'
if (-not $certificate.HasPrivateKey) { throw 'The reviewed local signer is unavailable.' }
$leaf='WinCare-'+$catalog.Version
$stage=Join-Path $output $leaf
$artifact=Join-Path $output ($leaf+'.zip')
$receipt=Join-Path $output ($leaf+'.json')
if ((Test-Path -LiteralPath $stage) -or (Test-Path -LiteralPath $artifact) -or (Test-Path -LiteralPath $receipt)) { throw 'Specify a fresh output directory.' }
$null=New-Item -ItemType Directory -Path $stage,(Join-Path $stage 'Config'),(Join-Path $stage 'Engine'),(Join-Path $stage 'Tests')
foreach ($file in @('WinCare.ps1','Run.bat','LICENSE','NOTICE.md','README.md','RELEASE-NOTES.md','Config/Apps.json','Config/Features.json','Tests/Test-WinCareDesktop.ps1','Tests/Test-WinCareCandidate.ps1')) {
    Copy-Item -LiteralPath (Join-Path $root $file) -Destination (Join-Path $stage $file)
}
Copy-Item -LiteralPath (Join-Path $root 'Integration') -Destination (Join-Path $stage 'Integration') -Recurse
$shellScripts=@(Get-ChildItem -LiteralPath $stage -Recurse -File | Where-Object Extension -in @('.ps1','.psm1','.psd1'))
foreach ($script in $shellScripts) {
    $signature=Set-AuthenticodeSignature -LiteralPath $script.FullName -Certificate $certificate -HashAlgorithm SHA256
    if ($signature.Status -ne 'Valid') { throw ('Signing failed: '+$script.Name) }
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$engine=Join-Path $stage 'Engine/LSDR'
[IO.Compression.ZipFile]::ExtractToDirectory($zip,$engine)
$engineProof=Confirm-WinCareEngine -EngineRoot $engine
$files=@(Get-ChildItem -LiteralPath $stage -Recurse -File | Sort-Object FullName | ForEach-Object {
    [pscustomobject]@{path=$_.FullName.Substring($stage.Length+1).Replace('\','/');sizeBytes=$_.Length;sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash}
})
$manifest=[ordered]@{
    schemaVersion='1.0';productVersion=$catalog.Version;sourceCommit=$commit;sourceTreeDirty=$false
    engineRelease=$engineProof.Release;engineSourceCommit='8da1774b19b9e15612cba1bf5549d28e2236cd1c'
    engineZipSha256=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash;signerThumbprint=$certificate.Thumbprint
    shellSignedScripts=$shellScripts.Count;signingState='SignedLocally';distribution='PublicPrerelease'
    builtAtUtc=[datetime]::UtcNow.ToString('o');files=$files
}
$packageManifest=Join-Path $stage 'WINCARE-MANIFEST.json'
$manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $packageManifest -Encoding UTF8
[IO.Compression.ZipFile]::CreateFromDirectory($stage,$artifact,[IO.Compression.CompressionLevel]::Optimal,$false)
$summary=[ordered]@{
    artifact=$artifact;sha256=(Get-FileHash -LiteralPath $artifact -Algorithm SHA256).Hash
    manifestSha256=(Get-FileHash -LiteralPath $packageManifest -Algorithm SHA256).Hash;fileCount=$files.Count+1
    sourceCommit=$commit;release=$catalog.Version;signerThumbprint=$certificate.Thumbprint;distribution=$manifest.distribution
}
$summary | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $receipt -Encoding UTF8
[pscustomobject]$summary
