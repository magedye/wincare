#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[a-z][a-z0-9-]{0,39}$')][string]$Feature,
    [Parameter(Mandatory)][string]$EngineRoot,
    [ValidateLength(0,1024)][string]$InputValue,
    [ValidateLength(0,1024)][string]$OtherInput
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'Requests.psm1') -DisableNameChecking
$timer=[Diagnostics.Stopwatch]::StartNew()
$catalog=Get-WinCareCatalog
try {
    $matches=@($catalog.Items | Where-Object Id -CEQ $Feature)
    if ($matches.Count -ne 1) { throw 'Unknown feature.' }
    $definition=$matches[0]
    if (($definition.Input -eq 'None' -and $InputValue) -or ($definition.Input -ne 'Pair' -and $OtherInput)) {
        throw 'This feature does not accept the supplied input.'
    }
    if ($definition.Input -notin @('None','OptionalRoot') -and [string]::IsNullOrWhiteSpace($InputValue)) {
        throw 'Provide the required input before collecting.'
    }
    $arguments=@{Mode=$definition.Route}
    switch ($definition.Input) {
        'Root' { $arguments.Root=Resolve-WinCareLocalPath -Path $InputValue -Directory }
        'OptionalRoot' { if ($InputValue) { $arguments.ProjectRoots=@(Resolve-WinCareLocalPath -Path $InputValue -Directory) } }
        'Csv' {
            $file=Resolve-WinCareLocalPath -Path $InputValue
            if ([IO.Path]::GetExtension($file) -ne '.csv' -or (Get-Item -LiteralPath $file).Length -gt 8MB) { throw 'Select an SRUM CSV no larger than 8 MiB.' }
            $arguments.SrumCsvPath=$file
        }
        'Pair' {
            foreach ($pair in @(@('BeforePath',$InputValue),@('AfterPath',$OtherInput))) {
                $file=Resolve-WinCareLocalPath -Path $pair[1]
                if ([IO.Path]::GetExtension($file) -ne '.json' -or (Get-Item -LiteralPath $file).Length -gt 16MB) { throw 'Select two JSON snapshots no larger than 16 MiB.' }
                $arguments[$pair[0]]=$file
            }
        }
        'Folder' { $arguments.OutputDirectory=Resolve-WinCareLocalPath -Path $InputValue -Directory }
        'Port' {
            $port=0
            if (-not [int]::TryParse($InputValue,[ref]$port) -or $port -lt 1 -or $port -gt 65535) { throw 'Select a port from 1 through 65535.' }
            $arguments.Port=$port
        }
        'Record' {
            if ($InputValue -notmatch '^[\w.:/-]{1,128}$') { throw 'Select a valid Inspector record identifier.' }
            $arguments.RecordId=$InputValue
        }
    }

    if ($definition.Route -eq 'Package') {
        $result=Confirm-WinCareEngine -EngineRoot $EngineRoot
        $status='Completed'
    } elseif ($definition.Route -in @('System','Applications','Workspace','Management')) {
        Import-Module (Join-Path $PSScriptRoot 'Providers.psm1') -DisableNameChecking
        $data=switch ($definition.Route) {
            'System' { Get-WinCareSystem }
            'Applications' { Get-WinCareApplications }
            'Workspace' { Get-WinCareWorkspace -Root $arguments.Root }
            'Management' { Get-WinCareManagementCatalog }
        }
        $quality=if (@($data.coverage | Where-Object Status -ne 'Complete').Count -eq 0) {'Complete'}
        elseif (@($data.coverage | Where-Object Status -ne 'Unavailable').Count -eq 0) {'Unavailable'} else {'Partial'}
        $status=switch ($quality) {'Complete' {'Completed'} default {$quality}}
        $result=[pscustomobject]@{contractVersion='1.0';provider='WinCare';completedAtUtc=[datetime]::UtcNow.ToString('o');dataQuality=$quality;records=$data.records;coverage=$data.coverage}
    } else {
        $result=Invoke-WinCareInspector -EngineRoot $EngineRoot -Arguments $arguments
        $status=[string]$result.executionStatus
    }
    [pscustomobject]@{version=$catalog.Version;feature=$Feature;status=$status;elapsedMs=$timer.ElapsedMilliseconds;result=$result;message=$null}
} catch {
    $detail=if ($_.Exception.Message -match '^Pinned LSDR|^LSDR package|^Unexpected LSDR|^This feature|^Unknown feature|^Provide the required|^Select |^Credential and private') { $_.Exception.Message }
    else { 'The request could not be completed. Check the selected input and engine installation.' }
    [pscustomobject]@{version=$catalog.Version;feature=$Feature;status='Unavailable';elapsedMs=$timer.ElapsedMilliseconds;result=$null;message=$detail}
}
