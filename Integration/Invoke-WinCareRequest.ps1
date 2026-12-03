#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[a-z][a-z0-9-]{0,39}$')][string]$Feature,
    [Parameter(Mandatory)][string]$EngineRoot,
    [string]$InputValue,
    [string]$OtherInput
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking
$timer=[Diagnostics.Stopwatch]::StartNew()
try {
    $catalog=Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot 'Features.psd1')
    $matches=@($catalog.Items | Where-Object Id -CEQ $Feature)
    if ($matches.Count -ne 1) { throw 'Unknown feature.' }
    $definition=$matches[0]
    if ($InputValue -or $OtherInput) { throw 'This feature does not accept input.' }
    if ($definition.Route -eq 'Package') {
        $result=Confirm-WinCareEngine -EngineRoot $EngineRoot
        $status='Completed'
    } else {
        $result=Invoke-WinCareInspector -EngineRoot $EngineRoot -Arguments @{Mode=$definition.Route}
        $status=[string]$result.executionStatus
    }
    [pscustomobject]@{version=$catalog.Version; feature=$Feature; status=$status; elapsedMs=$timer.ElapsedMilliseconds; result=$result; message=$null}
} catch {
    $detail = if ($_.Exception.Message -match '^Pinned LSDR|^LSDR package|^Unexpected LSDR|^This feature|^Unknown feature') { $_.Exception.Message } else { 'This request could not be completed. Check the selected input and engine installation.' }
    [pscustomobject]@{version='4.1.0-rc.1'; feature=$Feature; status='Unavailable'; elapsedMs=$timer.ElapsedMilliseconds; result=$null; message=$detail}
}
