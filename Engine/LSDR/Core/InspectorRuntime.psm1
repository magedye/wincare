#requires -Version 5.1
Set-StrictMode -Version Latest
foreach ($name in @('Bootstrap', 'Config', 'Contracts', 'ModuleRegistry', 'ModuleRunner', 'Storage', 'Security', 'InspectorCommon', 'InspectorRedaction', 'InspectorContracts')) {
    Import-Module (Join-Path $PSScriptRoot ($name + '.psm1')) -DisableNameChecking -ErrorAction Stop
}
$historyStoreModule = Join-Path $PSScriptRoot 'HistoryStore.psm1'
if (Test-Path -LiteralPath $historyStoreModule -PathType Leaf) {
    Import-Module $historyStoreModule -DisableNameChecking -ErrorAction SilentlyContinue
}

function Invoke-WIQuery {
    [CmdletBinding()]
    param([hashtable]$Parameters = @{}, [string]$DataPath, [switch]$NoSave)
    $started = [datetime]::UtcNow
    $view = [string](Get-WIProperty $Parameters View 'Scan')
    $result = $null; $context = $null
    try {
        if (-not (Test-WIWindows)) {
            if ($view -notin @('Readiness', 'Compare', 'Srum') -and -not (Get-WIProperty $Parameters InputSnapshot '') -and -not (Get-WIProperty $Parameters ScriptPath '')) {
                throw 'Live inventory requires Windows. Offline snapshot analysis and SelfTest are available on this platform.'
            }
            Import-Module (Join-Path $PSScriptRoot 'Inspector.psm1') -DisableNameChecking
            $result = Get-WIInspectorResult @Parameters
        }
        else {
            $context = Initialize-LsdrRuntime -Mode ReadOnly -Action Scan -DataPath $DataPath -Transient:$NoSave
            $config = Get-LsdrEffectiveConfig -DataRoot $context.DataRoot
            $registration = Get-LsdrModuleById -ModuleId 'LSDR.DIAG.RuntimeInspector'
            $result = Invoke-LsdrModule -RuntimeContext $context -ModuleRegistration $registration -Config $config -Parameters $Parameters
            $check = Test-WIResult -Result $result
            if (-not $check.IsValid) {
                $errorRows = @(Get-WIProperty $result errors @())
                if ($errorRows.Count -eq 0) { $errorRows = @([pscustomobject]@{ code = 'InspectorContractUnavailable'; message = ($check.Errors -join '; ') }) }
                $result = ConvertTo-WIResult -View $view -Data ([pscustomobject]@{ records = @() }) -RunId $context.RunId -StartedAtUtc $started -Errors $errorRows
            }
            if (-not $NoSave) {
                Save-LsdrModuleResult -RuntimeContext $context -ModuleId 'LSDR.DIAG.RuntimeInspector' -Result $result
                $completedUtc = if ($null -ne $result.PSObject.Properties['completedAtUtc']) { [string]$result.completedAtUtc } else { [datetime]::UtcNow.ToString('o') }
                $execStatus = if ($null -ne $result.PSObject.Properties['executionStatus']) { [string]$result.executionStatus } else { 'Completed' }
                $findingsArr = if ($null -ne $result.PSObject.Properties['findings']) { @($result.findings) } else { @() }
                $metricsArr = if ($null -ne $result.PSObject.Properties['metrics']) { @($result.metrics) } else { @() }
                $runManifest = [PSCustomObject]@{
                    contractVersion     = '1.0'
                    runId               = $context.RunId
                    productVersion      = $context.ProductVersion
                    hostId              = $context.MachineName
                    startedAtUtc        = $context.StartedAtUtc
                    completedAtUtc      = $completedUtc
                    mode                = $context.Mode
                    isElevated          = $context.IsElevated
                    action              = "Inspector:$view"
                    profile             = $view
                    scenario            = $null
                    status              = $execStatus
                    selectedModules     = @('LSDR.DIAG.RuntimeInspector')
                    configurationHash   = (Get-LsdrConfigHash -Config $config)
                    trustedRegistryHash = (Get-LsdrTrustedRegistryHash)
                    summary             = [PSCustomObject]@{
                        modulesRun     = 1
                        modulesFailed  = if ($execStatus -in @('Failed', 'TimedOut')) { 1 } else { 0 }
                        findingsCount  = $findingsArr.Count
                        metricsCount   = $metricsArr.Count
                        inspectorView  = $view
                    }
                }
                Save-LsdrRun -RuntimeContext $context -RunManifest $runManifest -Findings $findingsArr -Metrics $metricsArr
                if (Get-Command -Name 'Save-LsdrHistoryRun' -ErrorAction SilentlyContinue) {
                    try {
                        Save-LsdrHistoryRun -DataRoot $context.DataRoot -RunManifest $runManifest -Findings $findingsArr -Metrics $metricsArr -InspectorResult $result -SourceApp 'LSDR.Inspector' | Out-Null
                    }
                    catch { $null = $_ }
                }
            }
        }
    }
    catch {
        $result = ConvertTo-WIResult -View $view -Data ([pscustomobject]@{ records = @() }) -StartedAtUtc $started -Errors @([pscustomobject]@{ code = 'InspectorExecutionFailed'; message = 'The Inspector could not initialize or complete this request.' })
    }
    finally {
        if ($null -ne $context -and -not [string]::IsNullOrWhiteSpace($context.TempPath)) {
            $approvedTempRoot = if ($NoSave) { [IO.Path]::GetTempPath() } else { Join-Path $context.DataRoot 'Temp' }
            if ((Test-Path -LiteralPath $context.TempPath -PathType Container) -and
                (Test-LsdrPathSafe -Path $context.TempPath -ApprovedRoot $approvedTempRoot -MustExist)) {
                if (@(Get-ChildItem -LiteralPath $context.TempPath -Force -ErrorAction SilentlyContinue).Count -eq 0) {
                    try { [IO.Directory]::Delete($context.TempPath) } catch { $null = $_ }
                }
            }
        }
    }
    return $result
}
Export-ModuleMember -Function Invoke-WIQuery
