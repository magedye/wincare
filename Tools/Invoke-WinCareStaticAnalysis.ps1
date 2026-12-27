#requires -Version 5.1
<#
.SYNOPSIS
    Unified static-analysis and Windows PowerShell 5.1 parser gate for WinCare v2.
.DESCRIPTION
    1. Verifies Windows PowerShell 5.1 syntax parsing across all active WinCare
       Desktop, Tools, packaged Tests, and internal LSDR engine scripts.
    2. Runs PSScriptAnalyzer on WinCare.ps1, Desktop/, Tools/, and all active
       WinCare tests, reporting findings by severity; Errors remain blocking.
    3. Runs the LSDR project static-analysis gate (Engine/LSDR/Tools/Invoke-LsdrStaticAnalysis.ps1).
    Excludes Legacy/, Engine/LSDR/Legacy/, Engine/LSDR/Reference/, dist/, and .wincare-dev/.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot -Parent
$powershell51 = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path -LiteralPath $powershell51 -PathType Leaf)) {
    throw 'Windows PowerShell 5.1 (powershell.exe) is required for the syntax parse gate.'
}

# 1. Windows PowerShell 5.1 parser check across the entire active & packaged product surface
$parseTargets = @(
    (Join-Path $root 'WinCare.ps1'),
    (Join-Path $root 'Desktop'),
    (Join-Path $root 'Tools'),
    (Join-Path $root 'Tests'),
    (Join-Path $root 'Engine\LSDR\Core'),
    (Join-Path $root 'Engine\LSDR\Modules'),
    (Join-Path $root 'Engine\LSDR\Tools'),
    (Join-Path $root 'Engine\LSDR\lsdr.ps1'),
    (Join-Path $root 'Engine\LSDR\Inspect-Windows.ps1')
)
$activeScripts = @(
    foreach ($t in $parseTargets) {
        if (Test-Path -LiteralPath $t -PathType Leaf) {
            Get-Item -LiteralPath $t
        }
        elseif (Test-Path -LiteralPath $t -PathType Container) {
            Get-ChildItem -LiteralPath $t -Recurse -File | Where-Object { $_.Extension -in @('.ps1', '.psm1', '.psd1') }
        }
    }
)

$pathListFile = Join-Path ([IO.Path]::GetTempPath()) ('wc-parse-list-' + [guid]::NewGuid().ToString('N') + '.txt')
$prevList = $env:WC_PARSE_LIST
try {
    [IO.File]::WriteAllLines($pathListFile, [string[]]@($activeScripts.FullName), [Text.UTF8Encoding]::new($false))
    $env:WC_PARSE_LIST = $pathListFile
    $parseCmd = @'
& {
    Set-StrictMode -Version Latest
    $ErrorActionPreference = 'Stop'
    $paths = [IO.File]::ReadAllLines($env:WC_PARSE_LIST, [Text.UTF8Encoding]::new($false))
    $errors = @()
    foreach ($p in $paths) {
        $tokens = $null; $errs = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$tokens, [ref]$errs)
        foreach ($e in $errs) {
            $errors += "$p`:$($e.Extent.StartLineNumber) - $($e.Message)"
        }
    }
    if ($errors.Count -gt 0) {
        $errors | Write-Output
        exit $errors.Count
    }
}
'@
    $parseOutput = ($parseCmd + "`n`n") | & $powershell51 -NoProfile -NonInteractive -Command -
    if ($LASTEXITCODE -ne 0) {
        $parseOutput | Write-Warning
        throw "Windows PowerShell 5.1 parser errors found in $LASTEXITCODE location(s)."
    }
}
finally {
    $env:WC_PARSE_LIST = $prevList
    Remove-Item -LiteralPath $pathListFile -Force -ErrorAction SilentlyContinue
}

# 2. PSScriptAnalyzer on WinCare shell, tools, and all active tests.
#    Findings are reported by severity; Errors remain blocking for WinCare.
Import-Module PSScriptAnalyzer -ErrorAction Stop
$wincareTargets = @(
    (Join-Path $root 'WinCare.ps1'),
    (Join-Path $root 'Desktop'),
    (Join-Path $root 'Tools'),
    (Join-Path $root 'Tests')
)
$wincareAllIssues = @(
    foreach ($target in $wincareTargets) {
        if (Test-Path -LiteralPath $target) {
            Invoke-ScriptAnalyzer -Path $target -Recurse
        }
    }
)
$wincareErrors = @($wincareAllIssues | Where-Object { $_.Severity -eq 'Error' })
$wincareWarnings = @($wincareAllIssues | Where-Object { $_.Severity -eq 'Warning' })
$wincareInformation = @($wincareAllIssues | Where-Object { $_.Severity -eq 'Information' })
Write-Output ("PSScriptAnalyzer WinCare active surface: Errors={0}; Warnings={1}; Information={2}" -f $wincareErrors.Count, $wincareWarnings.Count, $wincareInformation.Count)
if ($wincareErrors.Count -gt 0) {
    $wincareErrors | Select-Object RuleName, Severity, ScriptName, Line, Message | Format-Table -AutoSize | Out-String | Write-Warning
    throw "PSScriptAnalyzer reported $($wincareErrors.Count) Error(s) in WinCare active code."
}

# 3. LSDR internal engine static-analysis gate (Errors + Warnings per LSDR settings)
$lsdrAnalyzer = Join-Path $root 'Engine\LSDR\Tools\Invoke-LsdrStaticAnalysis.ps1'
$global:LASTEXITCODE = 0
& $lsdrAnalyzer
if ($LASTEXITCODE -ne 0) {
    throw "LSDR static analysis reported $LASTEXITCODE issue(s)."
}

Write-Output "WinCare v2 static analysis passed ($($activeScripts.Count) active PowerShell files parsed under PS 5.1; 0 analyzer errors)."
