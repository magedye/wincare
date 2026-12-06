#requires -Version 5.1
[CmdletBinding(DefaultParameterSetName='Desktop')]
param(
    [Parameter(ParameterSetName='Automation',Mandatory)][ValidatePattern('^[a-z][a-z0-9-]{0,39}$')][string]$Feature,
    [Parameter(ParameterSetName='Automation')][string]$InputValue,
    [Parameter(ParameterSetName='Automation')][string]$OtherInput,
    [Parameter(ParameterSetName='Automation')][hashtable]$Options=@{},
    [Parameter(ParameterSetName='Catalog',Mandatory)][switch]$ListFeatures,
    [string]$EngineRoot
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'Use Windows PowerShell 5.1 for this candidate.' }
$desktop=Join-Path $PSScriptRoot 'Desktop'
Import-Module (Join-Path $desktop 'Engine.psm1') -DisableNameChecking
Import-Module (Join-Path $desktop 'Requests.psm1') -DisableNameChecking
if (-not $EngineRoot) { $EngineRoot=Get-WinCareDefaultEngineRoot }
if ($ListFeatures) { Get-WinCareCatalog | ConvertTo-Json -Depth 5; return }
if ($Feature) {
    $result=Invoke-WinCareBoundedRequest -Feature $Feature -EngineRoot $EngineRoot -InputValue $InputValue -OtherInput $OtherInput -Options $Options
    $result | ConvertTo-Json -Depth 32
    if ($result.status -in @('Failed','Unavailable','Cancelled','TimedOut','Blocked')) { exit 1 }
    return
}
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') { throw 'Start WinCare in an STA Windows PowerShell session.' }
Import-Module (Join-Path $desktop 'Desktop.psm1') -DisableNameChecking
$window=New-WinCareWindow -EngineRoot $EngineRoot
$null=$window.ShowDialog()
