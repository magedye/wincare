#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking

function Get-WinCareCatalog {
    [CmdletBinding()]
    param()
    $catalog=Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot 'Features.psd1') -ErrorAction Stop
    $catalog['Version'] = Get-WinCareProductVersion
    if ($catalog.Version -notmatch '^\d+\.\d+\.\d+(?:-rc\.\d+)?$' -or $catalog.Items.Count -eq 0) { throw 'Invalid WinCare catalog.' }
    $identified=@{}
    foreach ($item in $catalog.Items) {
        if ($item.Id -notmatch '^[a-z][a-z0-9-]{0,39}$' -or $identified.ContainsKey($item.Id) -or
            [string]::IsNullOrWhiteSpace($item.Name) -or [string]::IsNullOrWhiteSpace($item.Description) -or
            $item.Seconds -isnot [int] -or $item.Seconds -lt 5 -or $item.Seconds -gt 900 -or
            $item.Input -notin @('None','Root','Csv','Json','Script','Pair','Folder','OptionalRoot','Record','Port','Query','OptionalModules','Scenario','Run','Baseline','RunPair','ActionPair','HistoryQuery','SettingsAction')) { throw 'Invalid feature registration.' }
        $identified.Add($item.Id,$true)
    }
    return $catalog
}

function Start-WinCareRequest {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Feature,[Parameter(Mandatory)][string]$EngineRoot,[string]$InputValue,[string]$OtherInput,
        [hashtable]$Options=@{},[object]$ExportResponse)
    $catalog=Get-WinCareCatalog
    $definition=@($catalog.Items | Where-Object Id -CEQ $Feature)
    if ($definition.Count -ne 1) { throw 'Unknown WinCare feature identifier.' }
    $pipeline=[PowerShell]::Create()
    try {
        $arguments=@{Feature=$Feature;EngineRoot=$EngineRoot;InputValue=$InputValue;OtherInput=$OtherInput;Options=$Options}
        if ($null -ne $ExportResponse) { $arguments.ExportResponse=$ExportResponse }
        $null=$pipeline.AddCommand((Join-Path $PSScriptRoot 'Invoke-WinCareRequest.ps1')).AddParameters($arguments)
        $pending=$pipeline.BeginInvoke()
        return [pscustomobject]@{
            Pipeline=$pipeline; Pending=$pending; Stop=$null; StopStatus=$null; Result=$null; Feature=$Feature
            Version=$catalog.Version; Limit=$definition[0].Seconds; Watch=[Diagnostics.Stopwatch]::StartNew()
        }
    } catch {
        $pipeline.Dispose()
        throw
    }
}

function Stop-WinCareRequest {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Operation,[ValidateSet('Cancelled','TimedOut')][string]$Status='Cancelled')
    if ($null -eq $Operation.Result -and $null -eq $Operation.Stop) {
        $Operation.StopStatus=$Status
        $Operation.Stop=$Operation.Pipeline.BeginStop($null,$null)
    }
}

function Receive-WinCareRequest {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Operation)
    if ($null -ne $Operation.Result) { return $Operation.Result }
    if ($null -eq $Operation.Stop -and -not $Operation.Pending.IsCompleted -and $Operation.Watch.Elapsed.TotalSeconds -ge $Operation.Limit) {
        Stop-WinCareRequest -Operation $Operation -Status TimedOut
    }
    if (($Operation.Stop -and -not $Operation.Stop.IsCompleted) -or -not $Operation.Pending.IsCompleted) { return }
    $result=$null
    try {
        if ($Operation.Stop) { $Operation.Pipeline.EndStop($Operation.Stop) }
        $response=$Operation.Pipeline.EndInvoke($Operation.Pending)
        if ($response.Count -eq 1) { $result=$response[0] }
    } catch {
        $result=$null
    } finally {
        $Operation.Watch.Stop()
        $Operation.Pipeline.Dispose()
    }
    if ($Operation.StopStatus -or $null -eq $result) {
        $status=if ($Operation.StopStatus) { $Operation.StopStatus } else { 'Failed' }
        $result=[pscustomobject]@{
            version=$Operation.Version; feature=$Operation.Feature; status=$status
            elapsedMs=$Operation.Watch.ElapsedMilliseconds; result=$null; message=if ($Operation.Feature -eq 'action-apply') {
                'The final state is unconfirmed. Consult Action history and recovery before attempting another operation.'
            } elseif ($status -eq 'TimedOut') { 'Request timed out.' } else { "Request $($status.ToLowerInvariant())." }
        }
    }
    $Operation.Result=$result
    return $result
}

function Invoke-WinCareBoundedRequest {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Feature,[Parameter(Mandatory)][string]$EngineRoot,[string]$InputValue,[string]$OtherInput,[hashtable]$Options=@{})
    $operation=Start-WinCareRequest @PSBoundParameters
    do {
        $null=$operation.Pending.AsyncWaitHandle.WaitOne(100)
        $result=Receive-WinCareRequest -Operation $operation
        if ($null -eq $result -and $operation.Pending.IsCompleted) { Start-Sleep -Milliseconds 25 }
    } while ($null -eq $result)
    return $result
}

Export-ModuleMember -Function Get-WinCareCatalog,Start-WinCareRequest,Stop-WinCareRequest,Receive-WinCareRequest,Invoke-WinCareBoundedRequest
