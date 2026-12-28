#requires -Version 5.1
<#
.SYNOPSIS
    D09 - Driver and PnP Health diagnostic module.
.DESCRIPTION
    Detects problem devices, unsigned/abnormal drivers, recent PnP failures,
    and driver-related event context. Does not download or install drivers.
#>
param(
    [Parameter(Mandatory)][string]$InputPath,
    [Parameter(Mandatory)][string]$OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$startedAtUtc = [System.DateTime]::UtcNow
$startedAtStr = $startedAtUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')

$inputData = Get-Content -LiteralPath $InputPath -Raw -Encoding UTF8 | ConvertFrom-Json
$executionId = $inputData.executionId
$runId = $inputData.runId
$moduleId = 'LSDR.DIAG.DriverPnp'
$moduleVersion = '1.0.0'

$metrics = [System.Collections.Generic.List[object]]::new()
$findings = [System.Collections.Generic.List[object]]::new()
$warnings = [System.Collections.Generic.List[object]]::new()
$errors = [System.Collections.Generic.List[object]]::new()
$dataQuality = 'Complete'

$eventWindowDays = 7
if (($null -ne $inputData.PSObject.Properties['parameters']) -and $null -ne $inputData.parameters) {
    if ($null -ne $inputData.parameters.PSObject.Properties['eventWindowDays']) {
        $eventWindowDays = [int]$inputData.parameters.eventWindowDays
    }
}

$since = $startedAtUtc.AddDays(-$eventWindowDays)

function Get-LsdrEventQueryStatus {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([AllowNull()][object]$ErrorRecord)
    $fqid = ''
    $message = ''
    $isAccessDenied = $false
    if ($null -ne $ErrorRecord) {
        if ($null -ne $ErrorRecord.PSObject.Properties['FullyQualifiedErrorId']) { $fqid = [string]$ErrorRecord.FullyQualifiedErrorId }
        if ($null -ne $ErrorRecord.PSObject.Properties['Exception'] -and $null -ne $ErrorRecord.Exception) {
            $message = [string]$ErrorRecord.Exception.Message
            $isAccessDenied = $ErrorRecord.Exception -is [System.UnauthorizedAccessException]
        }
        elseif ($null -ne $ErrorRecord.PSObject.Properties['Message']) { $message = [string]$ErrorRecord.Message }
    }
    if ($fqid -like 'NoMatchingEventsFound*' -or $message -match 'No events were found that match the specified selection criteria') {
        return [PSCustomObject]@{ queryStatus = 'NoMatchingEvents'; observedZero = $true; dataQuality = 'Complete'; category = 'ObservedZero'; message = $null }
    }
    if ($isAccessDenied -or $message -match 'Access is denied|AccessDenied|UnauthorizedAccess|not authorized') {
        return [PSCustomObject]@{ queryStatus = 'AccessDenied'; observedZero = $false; dataQuality = 'Unavailable'; category = 'AccessDenied'; message = 'Access is denied while querying the event log.' }
    }
    if ($fqid -like 'NoMatchingLogFile*' -or $message -match 'does not exist|not found|cannot find the file|log.*not.*available') {
        return [PSCustomObject]@{ queryStatus = 'Unsupported'; observedZero = $false; dataQuality = 'Unsupported'; category = 'Unsupported'; message = 'The requested event log or provider is unavailable on this system.' }
    }
    return [PSCustomObject]@{ queryStatus = 'QueryFailed'; observedZero = $false; dataQuality = 'Unavailable'; category = 'QueryFailed'; message = 'The event log query failed.' }
}

try {
    # --- Problem devices (ConfigManagerErrorCode != 0) ---
    $devices = Get-CimInstance -ClassName Win32_PnPEntity
    $problemDevices = @($devices | Where-Object { $_.ConfigManagerErrorCode -ne 0 })
    $problemCount = $problemDevices.Count

    $metrics.Add([PSCustomObject]@{
        metricId = 'driver.problemDevices.count'; name = 'Problem Devices'
        value = $problemCount; unit = 'Count'; aggregation = 'Count'; targetKey = 'Host'
        dataQuality = 'Complete'; sampleStartUtc = $null; sampleEndUtc = $null
        referenceRange = $null; sensitivity = 'Low'
    })
    $metrics.Add([PSCustomObject]@{
        metricId = 'driver.totalDevices.count'; name = 'Total PnP Devices'
        value = $devices.Count; unit = 'Count'; aggregation = 'Count'; targetKey = 'Host'
        dataQuality = 'Complete'; sampleStartUtc = $null; sampleEndUtc = $null
        referenceRange = $null; sensitivity = 'Low'
    })

    if ($problemCount -gt 0) {
        $devNames = ($problemDevices | Select-Object -First 5 | ForEach-Object {
            $name = if ($_.Name) { $_.Name } else { $_.DeviceID }
            "$name (Error $($_.ConfigManagerErrorCode))"
        }) -join '; '

        $findings.Add([PSCustomObject]@{
            findingId = [guid]::NewGuid().ToString(); ruleId = 'DRV.ProblemDevice'
            moduleId = $moduleId; category = 'Driver'; targetKey = 'Host'
            status = 'Finding'; severity = 'Medium'; confidence = 'High'
            dataQuality = 'Complete'; title = "$problemCount device(s) with errors"
            summary = "Devices with configuration errors detected: $devNames. These devices may not function correctly."
            evidence = @([PSCustomObject]@{
                evidenceType = 'Device'; source = $moduleId; label = 'Problem Devices'
                value = $problemCount; unit = 'Count'; targetKey = 'Host'
                observedAtUtc = $startedAtStr; summary = $devNames; sensitivity = 'Low'
            })
            possibleCauses = @('Missing driver', 'Driver conflict', 'Hardware failure', 'Disabled device'); likelyCause = $null
            temporalContext = $null; recommendation = 'Check Device Manager for affected devices. LSDR does not install or update drivers.'
            suggestedRemediationIds = @(); references = @()
        })
    }

    # --- Unsigned or problematic drivers ---
    try {
        $drivers = Get-CimInstance -ClassName Win32_SystemDriver
        $unsignedDrivers = @($drivers | Where-Object {
            $_.State -eq 'Running' -and (-not $_.PathName -or $_.PathName -eq '')
        })

        $metrics.Add([PSCustomObject]@{
            metricId = 'driver.running.count'; name = 'Running System Drivers'
            value = $drivers.Count; unit = 'Count'; aggregation = 'Count'; targetKey = 'Host'
            dataQuality = 'Complete'; sampleStartUtc = $null; sampleEndUtc = $null
            referenceRange = $null; sensitivity = 'Low'
        })

        if ($unsignedDrivers.Count -gt 0) {
            $warnings.Add([PSCustomObject]@{
                code = 'DriverNoPath'
                message = "$($unsignedDrivers.Count) running driver(s) have no path information"
            })
        }
    }
    catch {
        $warnings.Add([PSCustomObject]@{ code = 'DriverEnumFailed'; message = "Could not enumerate system drivers: $($_.Exception.Message)" })
    }

    # --- PnP events (driver install/failure) ---
    $pnpEventCount = 0
    $lastPnpEventUtc = $null
    $pnpQueryStatus = $null
    try {
        # PnP events: 200-299 range in Microsoft-Windows-DriverFrameworks-UserMode/Operational
        $pnpEvents = @(Get-WinEvent -LogName 'Microsoft-Windows-DriverFrameworks-UserMode/Operational' -MaxEvents 50 -ErrorAction Stop |
            Where-Object { $_.TimeCreated -ge $since })
        $pnpQueryStatus = [PSCustomObject]@{ queryStatus = if ($pnpEvents.Count -eq 0) { 'NoMatchingEvents' } else { 'Observed' }; observedZero = ($pnpEvents.Count -eq 0); dataQuality = 'Complete'; category = if ($pnpEvents.Count -eq 0) { 'ObservedZero' } else { 'Observed' }; message = $null }
        $pnpEventCount = $pnpEvents.Count
        if ($pnpEventCount -gt 0) {
            $lastPnpEventUtc = ($pnpEvents | ForEach-Object { $_.TimeCreated.ToUniversalTime() } | Measure-Object -Maximum).Maximum
        }
    }
    catch {
        $pnpQueryStatus = Get-LsdrEventQueryStatus -ErrorRecord $_
        if ($pnpQueryStatus.queryStatus -ne 'NoMatchingEvents') {
            $dataQuality = 'Partial'
            $warnings.Add([PSCustomObject]@{ code = 'DriverPnpLogUnavailable'; message = "PnP event log query $($pnpQueryStatus.queryStatus): $($pnpQueryStatus.message)" })
        }
    }

    # Also check System log for driver-related events
    $driverEventCount = 0
    $lastDriverEventUtc = $null
    $driverQueryStatus = $null
    try {
        $driverEvents = @(Get-WinEvent -FilterHashtable @{
            LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-PnP'; StartTime = $since
        } -MaxEvents 50 -ErrorAction Stop)
        $driverQueryStatus = [PSCustomObject]@{ queryStatus = if ($driverEvents.Count -eq 0) { 'NoMatchingEvents' } else { 'Observed' }; observedZero = ($driverEvents.Count -eq 0); dataQuality = 'Complete'; category = if ($driverEvents.Count -eq 0) { 'ObservedZero' } else { 'Observed' }; message = $null }
        $driverEventCount = $driverEvents.Count
        if ($driverEventCount -gt 0) {
            $lastDriverEventUtc = ($driverEvents | ForEach-Object { $_.TimeCreated.ToUniversalTime() } | Measure-Object -Maximum).Maximum
        }
    }
    catch {
        $driverQueryStatus = Get-LsdrEventQueryStatus -ErrorRecord $_
        if ($driverQueryStatus.queryStatus -ne 'NoMatchingEvents') {
            $dataQuality = 'Partial'
            $warnings.Add([PSCustomObject]@{ code = 'DriverKernelPnpLogUnavailable'; message = "Kernel-PnP event query $($driverQueryStatus.queryStatus): $($driverQueryStatus.message)" })
        }
    }

    $lastDriverActivityUtc = @($lastPnpEventUtc, $lastDriverEventUtc) | Where-Object { $null -ne $_ } | Measure-Object -Maximum | ForEach-Object { $_.Maximum }
    $pnpMetricQuality = if ($pnpQueryStatus.dataQuality -in @('Unavailable', 'Unsupported') -or $driverQueryStatus.dataQuality -in @('Unavailable', 'Unsupported')) { 'Unavailable' }
    elseif ($pnpQueryStatus.dataQuality -eq 'Partial' -or $driverQueryStatus.dataQuality -eq 'Partial') { 'Partial' }
    else { 'Complete' }
    $totalDriverEvents = if ($pnpMetricQuality -eq 'Unavailable') { 'Unknown' } else { $pnpEventCount + $driverEventCount }
    $metrics.Add([PSCustomObject]@{
        metricId = 'driver.pnpEvents.count'; name = 'PnP/Driver Events'
        value = $totalDriverEvents; unit = 'Count'; aggregation = 'Count'; targetKey = 'Host'
        dataQuality = $pnpMetricQuality; sampleStartUtc = $since.ToString('yyyy-MM-ddTHH:mm:ss.fffZ'); sampleEndUtc = $startedAtStr
        referenceRange = $null; sensitivity = 'Low'
        extensions = [PSCustomObject]@{ pnpQueryStatus = $pnpQueryStatus.queryStatus; kernelPnpQueryStatus = $driverQueryStatus.queryStatus; observedZero = ($pnpEventCount -eq 0 -and $driverEventCount -eq 0) }
    })

    if ($pnpMetricQuality -eq 'Complete' -and $totalDriverEvents -ge 5 -and $problemCount -gt 0) {
        # Fall back to "now" only if neither event source yielded a usable
        # timestamp (both counts were 0, which the -ge 5 guard above already
        # rules out) - $lastDriverActivityUtc is always set on this path.
        $lastDriverActivityStr = $lastDriverActivityUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        $findings.Add([PSCustomObject]@{
            findingId = [guid]::NewGuid().ToString(); ruleId = 'DRV.PnpEventCluster'
            moduleId = $moduleId; category = 'Driver'; targetKey = 'Host'
            status = 'Finding'; severity = 'Medium'; confidence = 'Medium'
            dataQuality = 'Complete'; title = "PnP event activity with problem devices"
            summary = "Elevated PnP/driver event activity ($totalDriverEvents events) combined with $problemCount problem device(s) suggests recent driver or hardware changes may be causing issues."
            evidence = @([PSCustomObject]@{
                evidenceType = 'EventLog'; source = $moduleId; label = 'PnP Events'
                value = $totalDriverEvents; unit = 'Count'; targetKey = 'Host'
                observedAtUtc = $lastDriverActivityStr; summary = "PnP events: $pnpEventCount, Kernel-PnP: $driverEventCount"; sensitivity = 'Low'
            })
            possibleCauses = @('Recent driver update', 'Hardware change', 'Windows Update driver replacement'); likelyCause = $null
            temporalContext = [PSCustomObject]@{ observedAtUtc = $lastDriverActivityStr; windowStartUtc = $since.ToString('yyyy-MM-ddTHH:mm:ss.fffZ'); windowEndUtc = $startedAtStr; eventWindowDays = $eventWindowDays }
            recommendation = 'Review recent driver changes and correlate with crash events (D08).'
            suggestedRemediationIds = @(); references = @()
            extensions = [PSCustomObject]@{ assertionType = 'Direct observation'; queryStatus = 'Observed'; eventWindowDays = $eventWindowDays }
        })
    }
}
catch {
    $dataQuality = 'Partial'
    $errors.Add([PSCustomObject]@{ code = 'DriverPnpError'; message = $_.Exception.Message })
}

$hasIncompleteMetric = @($metrics | Where-Object { $_.dataQuality -ne 'Complete' }).Count -gt 0
if ($hasIncompleteMetric -or $warnings.Count -gt 0 -or $errors.Count -gt 0) {
    if ($dataQuality -eq 'Complete') { $dataQuality = 'Partial' }
}
$completedAtUtc = [System.DateTime]::UtcNow
$completedAtStr = $completedAtUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
$durationMs = [int]($completedAtUtc - $startedAtUtc).TotalMilliseconds

$result = [PSCustomObject]@{
    contractVersion = '1.0'; executionId = $executionId; runId = $runId
    moduleId = $moduleId; moduleVersion = $moduleVersion
    startedAtUtc = $startedAtStr; completedAtUtc = $completedAtStr; durationMs = $durationMs
    executionStatus = if ($errors.Count -eq 0 -and $dataQuality -eq 'Complete') { 'Completed' } else { 'Partial' }
    dataQuality = $dataQuality; metrics = $metrics.ToArray(); findings = $findings.ToArray()
    warnings = $warnings.ToArray(); errors = $errors.ToArray(); rawOutputReference = $null
}

$result | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $OutputPath -Encoding UTF8
exit 0
