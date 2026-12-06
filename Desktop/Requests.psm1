#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking

$script:WinCareAllowedInputs = @(
    'None','Root','Csv','Json','Script','Pair','Folder','OptionalRoot','Record','Port','Query',
    'OptionalModules','Scenario','Run','Baseline','RunPair','ActionPair','HistoryQuery','SettingsAction'
)
$script:WinCareAllowedSafetyClasses = @(
    'ReadOnly','CatalogOnly','HistoricalReadOnly','PreviewOnly','GovernedWrite','ElevatedGovernedWrite','LocalPreferences'
)
$script:WinCareAllowedInspectorTabs = @('Summary','Provenance','RawJson')

function Test-WinCareCatalog {
    <#
    .SYNOPSIS
        Validates the authoritative Unified Feature Catalog against strict schema,
        route, presentation-family, component, action, and safety invariants.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Catalog)

    $errors = [System.Collections.Generic.List[string]]::new()
    $version = if ($Catalog.ContainsKey('Version')) { [string]$Catalog['Version'] } else { '' }
    if ($version -notmatch '^\d+\.\d+\.\d+(?:-rc\.\d+)?$') {
        $errors.Add("Invalid or missing catalog product version: '$version'.")
    }

    $families = if ($Catalog.ContainsKey('PresentationFamilies') -and $Catalog['PresentationFamilies'] -is [hashtable]) { $Catalog['PresentationFamilies'] } else { @{} }
    if ($families.Count -eq 0) { $errors.Add('PresentationFamilies registry is missing or empty.') }

    $components = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    if ($Catalog.ContainsKey('Components')) {
        foreach ($c in @($Catalog['Components'])) { if (-not [string]::IsNullOrWhiteSpace([string]$c)) { $null = $components.Add([string]$c) } }
    }
    if ($components.Count -eq 0) { $errors.Add('Components registry is missing or empty.') }

    $actions = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    if ($Catalog.ContainsKey('Actions')) {
        foreach ($a in @($Catalog['Actions'])) { if (-not [string]::IsNullOrWhiteSpace([string]$a)) { $null = $actions.Add([string]$a) } }
    }
    if ($actions.Count -eq 0) { $errors.Add('Actions registry is missing or empty.') }

    $routes = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    if ($Catalog.ContainsKey('SupportedRoutes')) {
        foreach ($r in @($Catalog['SupportedRoutes'])) { if (-not [string]::IsNullOrWhiteSpace([string]$r)) { $null = $routes.Add([string]$r) } }
    }
    if ($routes.Count -eq 0) { $errors.Add('SupportedRoutes registry is missing or empty.') }

    foreach ($famName in $families.Keys) {
        $fam = $families[$famName]
        if ($fam -isnot [hashtable] -or [string]::IsNullOrWhiteSpace([string]$fam['DisplayName'])) {
            $errors.Add("Presentation family '$famName' must define DisplayName.")
            continue
        }
        $defComps = @(if ($fam.ContainsKey('DefaultComponents') -and $null -ne $fam['DefaultComponents']) { $fam['DefaultComponents'] })
        if ($defComps.Count -eq 0) { $errors.Add("Presentation family '$famName' must declare at least one DefaultComponent.") }
        foreach ($dc in $defComps) {
            if (-not $components.Contains([string]$dc)) {
                $errors.Add("Presentation family '$famName' references unregistered component '$dc'.")
            }
        }
        $famTabs = @(if ($fam.ContainsKey('InspectorTabs') -and $null -ne $fam['InspectorTabs']) { $fam['InspectorTabs'] })
        if ($famTabs.Count -eq 0) { $errors.Add("Presentation family '$famName' must declare at least one InspectorTab.") }
        foreach ($tab in $famTabs) {
            if ([string]$tab -cnotin $script:WinCareAllowedInspectorTabs) {
                $errors.Add("Presentation family '$famName' declares unsupported Inspector tab '$tab'.")
            }
        }
    }

    if (-not $Catalog.ContainsKey('Settings') -or $Catalog['Settings'] -isnot [hashtable]) {
        $errors.Add('Catalog Settings hashtable is missing or invalid.')
    }

    $items = @(if ($Catalog.ContainsKey('Items') -and $null -ne $Catalog['Items']) { $Catalog['Items'] })
    if ($items.Count -eq 0) { $errors.Add('Catalog Items list is empty.') }

    $identified = @{}
    foreach ($item in $items) {
        if ($item -isnot [hashtable]) { $errors.Add('Catalog entry is not a hashtable.'); continue }
        $id = if ($item.ContainsKey('Id')) { [string]$item['Id'] } else { '' }
        if ($id -cnotmatch '^[a-z][a-z0-9-]{0,39}$') { $errors.Add("Invalid feature identifier: '$id'."); continue }
        if ($identified.ContainsKey($id)) { $errors.Add("Duplicate feature identifier: '$id'."); continue }
        $identified[$id] = $true

        if (-not $item.ContainsKey('Name') -or [string]::IsNullOrWhiteSpace([string]$item['Name'])) { $errors.Add("Feature '$id' is missing Name.") }
        if (-not $item.ContainsKey('Description') -or [string]::IsNullOrWhiteSpace([string]$item['Description'])) { $errors.Add("Feature '$id' is missing Description.") }
        if (-not $item.ContainsKey('Group') -or [string]::IsNullOrWhiteSpace([string]$item['Group'])) { $errors.Add("Feature '$id' is missing Group.") }
        if (-not $item.ContainsKey('PrimaryActionLabel') -or [string]::IsNullOrWhiteSpace([string]$item['PrimaryActionLabel'])) { $errors.Add("Feature '$id' is missing PrimaryActionLabel.") }
        if (-not $item.ContainsKey('ColumnTemplate') -or [string]::IsNullOrWhiteSpace([string]$item['ColumnTemplate'])) { $errors.Add("Feature '$id' is missing ColumnTemplate.") }

        $route = if ($item.ContainsKey('Route')) { [string]$item['Route'] } else { '' }
        if (-not $routes.Contains($route)) { $errors.Add("Feature '$id' references unsupported route '$route'.") }

        $inputType = if ($item.ContainsKey('Input')) { [string]$item['Input'] } else { '' }
        if ($inputType -cnotin $script:WinCareAllowedInputs) { $errors.Add("Feature '$id' declares unsupported Input '$inputType'.") }

        if (-not $item.ContainsKey('Seconds') -or $item['Seconds'] -isnot [int] -or $item['Seconds'] -lt 5 -or $item['Seconds'] -gt 900) {
            $errors.Add("Feature '$id' has invalid Seconds timeout (must be integer 5..900).")
        }

        $family = if ($item.ContainsKey('Family')) { [string]$item['Family'] } else { '' }
        if (-not $families.ContainsKey($family)) { $errors.Add("Feature '$id' references unregistered presentation family '$family'.") }

        $safety = if ($item.ContainsKey('SafetyClass')) { [string]$item['SafetyClass'] } else { '' }
        if ($safety -cnotin $script:WinCareAllowedSafetyClasses) { $errors.Add("Feature '$id' declares invalid SafetyClass '$safety'.") }

        if (-not $item.ContainsKey('SupportsExport') -or $item['SupportsExport'] -isnot [bool]) { $errors.Add("Feature '$id' must declare boolean SupportsExport.") }
        if (-not $item.ContainsKey('SupportsHistory') -or $item['SupportsHistory'] -isnot [bool]) { $errors.Add("Feature '$id' must declare boolean SupportsHistory.") }

        $featComponents = @(if ($item.ContainsKey('Components') -and $null -ne $item['Components']) { $item['Components'] })
        if ($featComponents.Count -eq 0) { $errors.Add("Feature '$id' must declare at least one registered component.") }
        foreach ($fc in $featComponents) {
            if (-not $components.Contains([string]$fc)) { $errors.Add("Feature '$id' references unregistered component '$fc'.") }
        }

        $featActions = @(if ($item.ContainsKey('Actions') -and $null -ne $item['Actions']) { $item['Actions'] })
        if ($featActions.Count -eq 0) { $errors.Add("Feature '$id' must declare at least one registered action.") }
        foreach ($fa in $featActions) {
            if (-not $actions.Contains([string]$fa)) { $errors.Add("Feature '$id' references unregistered action '$fa'.") }
        }

        # Safety invariant: read-only/catalog/historical/local-preference features may never bind
        # to ActionApply/ActionPreview or declare mutation preview/approval actions (case-insensitive).
        if ($safety -in @('ReadOnly','CatalogOnly','HistoricalReadOnly','LocalPreferences')) {
            if ($route -ieq 'ActionApply' -or $route -ieq 'ActionPreview') {
                $errors.Add("Read-only/historical feature '$id' cannot bind to '$route' route.")
            }
            foreach ($fa in $featActions) {
                if ([string]$fa -in @('PrepareApproval','PreviewAction','PreviewPurge','PreviewTerminate')) {
                    $errors.Add("Feature '$id' with SafetyClass '$safety' cannot register action '$fa'.")
                }
            }
        }
        elseif ($safety -eq 'PreviewOnly') {
            if ($route -ieq 'ActionApply') {
                $errors.Add("PreviewOnly feature '$id' cannot bind to ActionApply route.")
            }
        }
    }

    return [pscustomobject]@{
        IsValid      = ($errors.Count -eq 0)
        Errors       = $errors.ToArray()
        FeatureCount = $items.Count
        FamilyCount  = $families.Count
    }
}

function Get-WinCareCatalog {
    [CmdletBinding()]
    param([string]$CatalogPath = '')
    $sourcePath = if ([string]::IsNullOrWhiteSpace($CatalogPath)) { Join-Path $PSScriptRoot 'Features.psd1' } else { Resolve-WinCareLocalPath -Path $CatalogPath }
    $catalog = Import-PowerShellDataFile -LiteralPath $sourcePath -ErrorAction Stop
    $catalog['Version'] = Get-WinCareProductVersion
    $validation = Test-WinCareCatalog -Catalog $catalog
    if (-not $validation.IsValid) {
        throw ('Invalid WinCare catalog: ' + ($validation.Errors -join '; '))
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

Export-ModuleMember -Function Test-WinCareCatalog,Get-WinCareCatalog,Start-WinCareRequest,Stop-WinCareRequest,Receive-WinCareRequest,Invoke-WinCareBoundedRequest
