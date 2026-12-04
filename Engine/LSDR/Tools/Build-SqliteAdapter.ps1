#requires -Version 5.1
<#
.SYNOPSIS
    Reproducibly compiles Core/Native/LsdrSqlite.cs into Core/Bin/Lsdr.Sqlite.dll
    using the built-in Windows .NET Framework 4.x C# compiler.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
$sourcePath = Join-Path $repoRoot 'Core\Native\LsdrSqlite.cs'
$binDir = Join-Path $repoRoot 'Core\Bin'
$outDll = Join-Path $binDir 'Lsdr.Sqlite.dll'

if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
    throw "Source file not found: $sourcePath"
}

$cscCandidates = @(
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
)
$csc = $cscCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
if (-not $csc) {
    throw 'Built-in .NET Framework 4.x csc.exe was not found.'
}

$null = [System.IO.Directory]::CreateDirectory($binDir)
$argsList = @(
    '/nologo',
    '/target:library',
    '/platform:anycpu',
    '/optimize+',
    '/debug-',
    "/out:$outDll",
    $sourcePath
)

& $csc @argsList
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $outDll -PathType Leaf)) {
    throw "Failed to compile Lsdr.Sqlite.dll (exit code $LASTEXITCODE)."
}

$hash = (Get-FileHash -LiteralPath $outDll -Algorithm SHA256).Hash.ToLowerInvariant()
[PSCustomObject]@{
    AssemblyPath = $outDll
    SizeBytes    = (Get-Item -LiteralPath $outDll).Length
    Sha256       = $hash
    Compiler     = $csc
}
