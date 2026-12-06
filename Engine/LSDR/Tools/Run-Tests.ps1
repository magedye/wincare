#requires -Version 5.1
# Test runner for LSDR Toolkit
param(
    [string]$TestPath = '.\Tests\Unit',
    [string]$Verbosity = 'Normal'
)

Import-Module Pester -MinimumVersion 5.5.0 -MaximumVersion 5.999.999 -Force

$cfg = New-PesterConfiguration
$cfg.Run.Path = $TestPath
$cfg.Output.Verbosity = $Verbosity
$cfg.Run.Exit = $true

Invoke-Pester -Configuration $cfg
