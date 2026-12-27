#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AppRoot,[Parameter(Mandatory)][string]$FixtureRoot,[ValidateSet('Standard','Signed')][string]$Profile='Standard')
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if ($Profile -eq 'Signed' -and (Get-ExecutionPolicy) -ne 'AllSigned') { throw 'Effective AllSigned is required.' }
$root=(Resolve-Path -LiteralPath $AppRoot).Path.TrimEnd('\')
$engine=Join-Path $root 'Engine/LSDR'
$manifest=Get-Content -LiteralPath (Join-Path $root 'WINCARE-MANIFEST.json') -Raw | ConvertFrom-Json
if ($manifest.profile -ne $Profile) { throw 'Expected package profile differs.' }
$members=@(Get-ChildItem -LiteralPath $root -Recurse -File)
if ($manifest.files.Count+1 -ne $members.Count) { throw 'Package file count differs.' }
foreach ($file in $manifest.files) {
    $path=Join-Path $root $file.path
    if ((Get-Item -LiteralPath $path).Length -ne $file.sizeBytes -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $file.sha256) {
        throw ('Package integrity failure: '+$file.path)
    }
    if ($Profile -eq 'Signed' -and [IO.Path]::GetExtension($path) -in @('.ps1','.psm1','.psd1','.dll')) {
        $signature=Get-AuthenticodeSignature -LiteralPath $path
        if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $manifest.signerThumbprint) { throw ('Invalid signature: '+$file.path) }
    }
}
$entry=Join-Path $root 'WinCare.ps1'
$features=(& $entry -ListFeatures) | ConvertFrom-Json
$attempts=[Collections.Generic.List[object]]::new()

function Invoke-TestRequest {
    param([string]$Feature,[string]$InputValue,[string]$OtherInput,[string]$EnginePath=$engine,[switch]$ExpectUnavailable)
    $packet=(& $entry -Feature $Feature -InputValue $InputValue -OtherInput $OtherInput -EngineRoot $EnginePath) | ConvertFrom-Json
    $allowed=if ($ExpectUnavailable) { @('Unavailable') } else { @('Completed','Partial') }
    $view=$null
    if ($packet.result -and $packet.result.PSObject.Properties['extensions']) { $view=$packet.result.extensions.inspector.view }
    $engineErrors=@()
    if ($packet.result -and $packet.result.PSObject.Properties['errors']) {
        $engineErrors=@($packet.result.errors | ForEach-Object { [string]$_.code + ':' + [string]$_.message })
    }
    $row=[pscustomobject]@{Feature=$Feature;Status=$packet.status;ElapsedMs=$packet.elapsedMs;EngineView=$view;Expected=($packet.status -in $allowed);Message=$packet.message;ErrorCode=$packet.errorCode;EngineErrors=$engineErrors}
    $attempts.Add($row)
    [IO.File]::AppendAllText((Join-Path $FixtureRoot 'workflow-progress.jsonl'),($row | ConvertTo-Json -Compress)+[Environment]::NewLine)
    if ($packet.status -notin $allowed) { Write-Warning ("Unexpected status for {0} : {1} message={2} errorCode={3} engineErrors={4}" -f $Feature,$packet.status,$packet.message,$packet.errorCode,($engineErrors -join '; ')) }
    return $packet
}

$fixture=(Resolve-Path -LiteralPath $FixtureRoot).Path
$workspace=Join-Path $fixture 'workspace'
$report=Join-Path $fixture 'report'
$invalidEngine=Join-Path $fixture 'invalid-engine'
$null=New-Item -ItemType Directory -Path $workspace,$report,$invalidEngine,(Join-Path $workspace '.pytest_cache'),(Join-Path $workspace 'node_modules'),(Join-Path $workspace '.ssh')
[IO.File]::WriteAllBytes((Join-Path $workspace '.pytest_cache/sample'),[byte[]](1,2,3,4))
[IO.File]::WriteAllBytes((Join-Path $workspace 'node_modules/sample'),[byte[]](5,6,7))
[IO.File]::WriteAllBytes((Join-Path $workspace '.ssh/hidden-fixture'),[byte[]](1,2,3,4,5))
$fixtureLink=Join-Path $workspace 'unsafe-link'
New-Item -ItemType Junction -Path $fixtureLink -Target $report | Out-Null
$csv=Join-Path $fixture 'srum.csv'
@('Timestamp,App,BytesSent,BytesReceived','2026-12-03T00:00:00Z,Example,123,456') | Set-Content -LiteralPath $csv -Encoding UTF8

$null=Invoke-TestRequest -Feature readiness
$null=Invoke-TestRequest -Feature package
$null=Invoke-TestRequest -Feature readiness -EnginePath $invalidEngine -ExpectUnavailable
$null=Invoke-TestRequest -Feature system
$null=Invoke-TestRequest -Feature applications
$null=Invoke-TestRequest -Feature management
$fileScan=Invoke-TestRequest -Feature workspace -InputValue $workspace
if ($fileScan.result.records[0].ObservedBytes -ne 7 -or $fileScan.result.records[0].Excluded -ne 2 -or
    -not (Test-Path -LiteralPath (Join-Path $workspace '.pytest_cache/sample'))) { throw 'Workspace boundaries or preservation failed.' }
$null=Invoke-TestRequest -Feature workspace -InputValue $fixtureLink -ExpectUnavailable
$null=Invoke-TestRequest -Feature port -InputValue '0' -ExpectUnavailable
$srum=Invoke-TestRequest -Feature srum -InputValue $csv
if ($srum.result.extensions.inspector.data.srum.sentBytes -ne '123' -or $srum.result.extensions.inspector.data.srum.receivedBytes -ne '456') { throw 'Incorrect SRUM fixture totals.' }
$null=Invoke-TestRequest -Feature resources
$null=Invoke-TestRequest -Feature history
$null=Invoke-TestRequest -Feature projects -InputValue $workspace
$null=Invoke-TestRequest -Feature network
$null=Invoke-TestRequest -Feature port -InputValue '135'
$inventory=Invoke-TestRequest -Feature inventory
$record=@($inventory.result.extensions.inspector.data.records | Where-Object { $_.Id -match '^[\w.:/-]{1,128}$' } | Select-Object -First 1)
if ($record.Count) { $null=Invoke-TestRequest -Feature record -InputValue $record[0].Id }
$export=Invoke-TestRequest -Feature report -InputValue $report
if ($export.status -in @('Completed','Partial')) {
    $exported=$export.result.extensions.inspector.data.exports
    foreach ($file in @($exported.Json,$exported.Html,$exported.Csv)) {
        if (-not $file.StartsWith($report,[StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $file -PathType Leaf)) { throw 'Report output is missing or outside selected target.' }
    }
    $comparison=Invoke-TestRequest -Feature compare -InputValue $exported.Json -OtherInput $exported.Json
    if ($comparison.status -in @('Completed','Partial') -and -not $comparison.result.extensions.inspector.data.comparison.Comparable) { throw 'The same report must produce a comparable result.' }
}
# This preserves the RC3 automation regression. New desktop routes are
# exercised through the actual WPF controls by Test-WinCareUnifiedDesktop.ps1.
$baselineFeatures=@('readiness','package','system','applications','management','workspace','srum','resources','history',
    'projects','network','port','inventory','report','compare')
$declaredMissing=@($baselineFeatures | Where-Object {$_ -notin $features.Items.Id -or $_ -notin @($attempts | Where-Object Expected | Select-Object -ExpandProperty Feature)})
[pscustomobject]@{SourceCommit=$manifest.sourceCommit;PackageFiles=$members.Count;Policy=(Get-ExecutionPolicy).ToString();Results=$attempts.ToArray();Missing=$declaredMissing} | ConvertTo-Json -Depth 6
if ($declaredMissing.Count -or @($attempts | Where-Object Expected -eq $false).Count) { exit 1 }
