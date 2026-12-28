#requires -Version 5.1
<#
.SYNOPSIS
    D06 - Process and Service Health diagnostic module.
.DESCRIPTION
    Reports cumulative process CPU attribution, stopped automatic services with
    startup/dependency/failure-event context, and service failure clusters.
    Does not disable, start, stop, or modify services or processes.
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
$moduleId = 'LSDR.DIAG.ProcessService'
$moduleVersion = '1.0.0'

$metrics = [System.Collections.Generic.List[object]]::new()
$findings = [System.Collections.Generic.List[object]]::new()
$warnings = [System.Collections.Generic.List[object]]::new()
$errors = [System.Collections.Generic.List[object]]::new()
$dataQuality = 'Complete'

# Parameters
$topConsumers = 10
if (($null -ne $inputData.PSObject.Properties['parameters']) -and $null -ne $inputData.parameters) {
    if ($null -ne $inputData.parameters.PSObject.Properties['topConsumers']) {
        $topConsumers = [int]$inputData.parameters.topConsumers
    }
}
$includeProcessPaths = $false
if (($null -ne $inputData.PSObject.Properties['parameters']) -and $null -ne $inputData.parameters) {
    if ($null -ne $inputData.parameters.PSObject.Properties['includeProcessPaths']) {
        $includeProcessPaths = [bool]$inputData.parameters.includeProcessPaths
    }
}
$includeStoppedServiceHealth = $true
$stoppedServiceFindingLimit = 20
$includeServiceCrashHistory = $true
if (($null -ne $inputData.PSObject.Properties['parameters']) -and $null -ne $inputData.parameters) {
    if ($null -ne $inputData.parameters.PSObject.Properties['includeStoppedServiceHealth']) {
        $includeStoppedServiceHealth = [bool]$inputData.parameters.includeStoppedServiceHealth
    }
    if ($null -ne $inputData.parameters.PSObject.Properties['stoppedServiceFindingLimit']) {
        $stoppedServiceFindingLimit = [Math]::Max(
            0,
            [Math]::Min(100, [int]$inputData.parameters.stoppedServiceFindingLimit)
        )
    }
    if ($null -ne $inputData.parameters.PSObject.Properties['includeServiceCrashHistory']) {
        $includeServiceCrashHistory = [bool]$inputData.parameters.includeServiceCrashHistory
    }
}

function ConvertTo-LsdrProcessStartTimeUtc {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()]
        [object]$CreationDate
    )

    if ($null -eq $CreationDate) {
        return $null
    }
    try {
        return ([datetime]$CreationDate).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    }
    catch {
        return $null
    }
}

function Get-LsdrProcessApplicationName {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$ProcessName,

        [AllowNull()]
        [string]$ExecutablePath
    )

    if ([string]::IsNullOrWhiteSpace($ExecutablePath)) {
        return $ProcessName
    }
    try {
        $description = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($ExecutablePath).FileDescription
        if (-not [string]::IsNullOrWhiteSpace($description)) {
            return $description
        }
    }
    catch {
        # Process name is the safe fallback when version metadata is unavailable.
        $null = $_.Exception
    }
    return $ProcessName
}

function Get-LsdrSafeExecutableLeaf {
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowNull()][string]$CommandLine)

    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return $null }
    $trimmed = $CommandLine.Trim()
    $path = $trimmed
    if ($trimmed.StartsWith('"')) {
        $endQuote = $trimmed.IndexOf('"', 1)
        if ($endQuote -gt 1) { $path = $trimmed.Substring(1, $endQuote - 1) }
    }
    else {
        $exeMatch = [regex]::Match($trimmed, '^(.*?\.(?:exe|sys|dll|com))(?:\s|$)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($exeMatch.Success) { $path = $exeMatch.Groups[1].Value }
        else {
            $match = [regex]::Match($trimmed, '^[^\s]+')
            if ($match.Success) { $path = $match.Value }
        }
    }
    try {
        $leaf = [System.IO.Path]::GetFileName($path)
        if ([string]::IsNullOrWhiteSpace($leaf)) { return $null }
        return $leaf
    }
    catch {
        return $null
    }
}

function Get-LsdrEventQueryStatus {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([AllowNull()][object]$ErrorRecord)

    $fqid = ''
    $message = ''
    $isAccessDenied = $false
    if ($null -ne $ErrorRecord) {
        if ($null -ne $ErrorRecord.PSObject.Properties['FullyQualifiedErrorId']) {
            $fqid = [string]$ErrorRecord.FullyQualifiedErrorId
        }
        if ($null -ne $ErrorRecord.PSObject.Properties['Exception'] -and $null -ne $ErrorRecord.Exception) {
            $message = [string]$ErrorRecord.Exception.Message
            $isAccessDenied = $ErrorRecord.Exception -is [System.UnauthorizedAccessException]
        }
        elseif ($null -ne $ErrorRecord.PSObject.Properties['Message']) {
            $message = [string]$ErrorRecord.Message
        }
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

function Get-LsdrEventDataValues {
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory)][object]$EventRecord)

    $values = [System.Collections.Generic.List[string]]::new()
    try {
        $xml = [xml]$EventRecord.ToXml()
        $nodes = @($xml.SelectNodes('/*[local-name()="Event"]/*[local-name()="EventData"]/*[local-name()="Data"]'))
        foreach ($node in $nodes) {
            if ($null -eq $node) { continue }
            $text = if ($null -ne $node.InnerText) { [string]$node.InnerText } else { [string]$node }
            $values.Add($text)
        }
    }
    catch {
        $null = $_.Exception
    }
    return $values.ToArray()
}

function Get-LsdrServiceFailureHistory {
    <#
    .SYNOPSIS
        Reads bounded service failure events (7031/7034/7043) from the System log.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    $since = $startedAtUtc.AddDays(-7)
    $events = @()
    try {
        $events = @(Get-WinEvent -FilterHashtable @{
                LogName = 'System'; Id = 7031, 7034, 7043; StartTime = $since
            } -MaxEvents 200 -ErrorAction Stop)
        $status = [PSCustomObject]@{ queryStatus = if ($events.Count -eq 0) { 'NoMatchingEvents' } else { 'Observed' }; observedZero = ($events.Count -eq 0); dataQuality = 'Complete'; category = if ($events.Count -eq 0) { 'ObservedZero' } else { 'Observed' }; message = $null }
    }
    catch {
        $status = Get-LsdrEventQueryStatus -ErrorRecord $_
        return [PSCustomObject]@{
            status             = $status
            windowStartUtc     = $since.ToString('yyyy-MM-ddTHH:mm:ss.000Z')
            windowEndUtc       = $startedAtStr
            totalCount         = $null
            truncated          = $false
            byService          = @{}
            events             = @()
        }
    }

    $byService = @{}
    $records = [System.Collections.Generic.List[object]]::new()
    foreach ($evt in $events) {
        $data = @(Get-LsdrEventDataValues -EventRecord $evt)
        $serviceName = if ($data.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($data[0])) { $data[0].Trim() } else { 'UnknownService' }
        if ($serviceName.Length -gt 160) { $serviceName = $serviceName.Substring(0, 160) }
        $timeUtc = $evt.TimeCreated.ToUniversalTime()
        $record = [PSCustomObject]@{
            serviceName   = $serviceName
            eventId       = [int]$evt.Id
            observedAtUtc = $timeUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        }
        $records.Add($record)
        if (-not $byService.ContainsKey($serviceName)) {
            $byService[$serviceName] = [System.Collections.Generic.List[object]]::new()
        }
        $byService[$serviceName].Add($record)
    }

    $truncated = ($events.Count -ge 200)
    if ($truncated) { $status.dataQuality = 'Partial' }
    return [PSCustomObject]@{
        status         = $status
        windowStartUtc = $since.ToString('yyyy-MM-ddTHH:mm:ss.000Z')
        windowEndUtc   = $startedAtStr
        totalCount     = $events.Count
        truncated      = $truncated
        byService      = $byService
        events         = $records.ToArray()
    }
}

function Get-LsdrDependentServiceMap {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    $map = @{}
    try {
        $links = @(Get-CimInstance -ClassName Win32_DependentService -ErrorAction Stop)
        foreach ($link in $links) {
            $antecedent = [string]$link.Antecedent
            $dependent = [string]$link.Dependent
            $aMatch = [regex]::Match($antecedent, 'Name="([^"]+)"')
            $dMatch = [regex]::Match($dependent, 'Name="([^"]+)"')
            if ($aMatch.Success -and $dMatch.Success) {
                $key = $aMatch.Groups[1].Value
                if (-not $map.ContainsKey($key)) { $map[$key] = [System.Collections.Generic.List[string]]::new() }
                $map[$key].Add($dMatch.Groups[1].Value)
            }
        }
        return [PSCustomObject]@{ queryStatus = 'Observed'; observedZero = ($links.Count -eq 0); dataQuality = 'Complete'; map = $map; message = $null }
    }
    catch {
        $status = Get-LsdrEventQueryStatus -ErrorRecord $_
        return [PSCustomObject]@{ queryStatus = 'Unavailable'; observedZero = $false; dataQuality = 'Unavailable'; map = $map; message = $status.message }
    }
}

try {
    # --- Service inventory and stopped automatic services ---
    $autoServices = @()
    $allServicesByName = @{}
    $serviceInventoryQuality = 'Complete'
    if ($includeStoppedServiceHealth -or $includeServiceCrashHistory) {
        try {
            $allServices = @(Get-CimInstance -ClassName Win32_Service -ErrorAction Stop)
            foreach ($svc in $allServices) { $allServicesByName[[string]$svc.Name] = $svc }
            $autoServices = @($allServices | Where-Object { $_.StartMode -eq 'Auto' })
        }
        catch {
            $serviceInventoryQuality = 'Unavailable'
            $dataQuality = 'Partial'
            $warnings.Add([PSCustomObject]@{ code = 'ServiceInventoryUnavailable'; message = 'Could not query Win32_Service.' })
        }
    }

    $failureHistory = $null
    if ($includeServiceCrashHistory) {
        $failureHistory = Get-LsdrServiceFailureHistory
        if ($failureHistory.status.dataQuality -ne 'Complete') {
            $dataQuality = 'Partial'
            $warnings.Add([PSCustomObject]@{ code = 'ServiceFailureLogUnavailable'; message = "Service failure event history is $($failureHistory.status.queryStatus): $($failureHistory.status.message)" })
        }
    }

    $dependencyInfo = $null
    if ($includeStoppedServiceHealth) {
        $dependencyInfo = Get-LsdrDependentServiceMap
        if ($dependencyInfo.dataQuality -ne 'Complete') {
            $dataQuality = 'Partial'
            $warnings.Add([PSCustomObject]@{ code = 'ServiceDependencyUnavailable'; message = "Could not query service dependencies: $($dependencyInfo.message)" })
        }
    }

    if ($includeStoppedServiceHealth -and $serviceInventoryQuality -eq 'Complete') {
        $stoppedAutoCandidates = @($autoServices | Where-Object { $_.State -eq 'Stopped' -and $_.Name -notin @('WSearch', 'SysMain') })

        # WMI's StartMode='Auto' does not distinguish trigger-start services
        # from plain automatic ones. A trigger-start service is expected to
        # remain stopped until its trigger fires, so it must not be treated as
        # a service-health failure.
        $stoppedAuto = @($stoppedAutoCandidates | Where-Object {
                -not (Test-Path -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$($_.Name)\TriggerInfo")
            })
        $stoppedCount = $stoppedAuto.Count

        $metrics.Add([PSCustomObject]@{
                metricId = 'service.automatic.stopped.count'; name = 'Stopped Automatic Services'
                value = $stoppedCount; unit = 'Count'; aggregation = 'Count'; targetKey = 'Host'
                dataQuality = $serviceInventoryQuality; sampleStartUtc = $null; sampleEndUtc = $null
                referenceRange = $null; sensitivity = 'Low'
                extensions = [PSCustomObject]@{
                    triggerStartServicesExcluded = $true
                    failureHistoryStatus = if ($null -ne $failureHistory) { $failureHistory.status.queryStatus } else { 'NotRequested' }
                }
            })

        if ($stoppedCount -gt 0 -and $stoppedServiceFindingLimit -gt 0) {
            # One finding per exact service target is required before Core may
            # offer the allowlisted single-service remediation. The explicit
            # limit bounds the result without hiding the aggregate metric.
            foreach ($stoppedService in @($stoppedAuto | Select-Object -First $stoppedServiceFindingLimit)) {
                $serviceName = [string]$stoppedService.Name
                $displayName = [string]$stoppedService.DisplayName
                $binaryName = Get-LsdrSafeExecutableLeaf -CommandLine ([string]$stoppedService.PathName)

                $failureKnown = $false
                $failureEvents = @()
                if ($null -ne $failureHistory -and $failureHistory.status.dataQuality -in @('Complete', 'Partial')) {
                    $failureKnown = $true
                    if ($failureHistory.byService.ContainsKey($serviceName)) {
                        $failureEvents = @($failureHistory.byService[$serviceName] | Sort-Object observedAtUtc)
                    }
                }
                elseif ($null -ne $failureHistory -and $failureHistory.status.observedZero) {
                    $failureKnown = $true
                }
                $failureCount = if ($failureKnown) { $failureEvents.Count } else { $null }
                $failureConfirmed = ($failureKnown -and $failureCount -gt 0)
                $lastFailureUtc = if ($failureEvents.Count -gt 0) { $failureEvents[$failureEvents.Count - 1].observedAtUtc } else { $null }

                $dependencyNames = @()
                $dependentStates = [System.Collections.Generic.List[object]]::new()
                if ($null -ne $dependencyInfo -and $dependencyInfo.dataQuality -in @('Complete', 'Partial')) {
                    if ($dependencyInfo.map.ContainsKey($serviceName)) {
                        $dependencyNames = @($dependencyInfo.map[$serviceName] | Select-Object -Unique)
                        foreach ($depName in $dependencyNames) {
                            $depState = if ($allServicesByName.ContainsKey($depName)) { [string]$allServicesByName[$depName].State } else { 'Unknown' }
                            $dependentStates.Add([PSCustomObject]@{ name = $depName; state = $depState })
                        }
                    }
                }
                $runningDependents = @($dependentStates | Where-Object { $_.state -eq 'Running' })
                $serviceDataQuality = if (($failureKnown -or $null -eq $failureHistory) -and $dependencyInfo -and $dependencyInfo.dataQuality -eq 'Complete') { 'Complete' } else { 'Partial' }
                if (-not $failureKnown -and $null -ne $failureHistory) { $serviceDataQuality = 'Partial' }
                if ($null -ne $failureHistory -and $failureHistory.status.dataQuality -eq 'Partial') { $serviceDataQuality = 'Partial' }

                $summaryParts = [System.Collections.Generic.List[string]]::new()
                $summaryParts.Add("Automatic service '$displayName' ($serviceName) is stopped (directly observed at $startedAtStr).")
                $summaryParts.Add("Startup=Auto; associated binary=$binaryName; dependent services observed=$(if ($dependencyNames.Count -gt 0) { ($dependentStates | ForEach-Object { "$($_.name) [$($_.state)]" }) -join ', ' } else { 'none' }).")
                if ($failureConfirmed) {
                    $summaryParts.Add("$failureCount service failure event(s) (7031/7034/7043) were recorded for this exact service in the preceding 7 days; latest $lastFailureUtc. The stopped state is observed and failure evidence is present.")
                }
                elseif ($failureKnown -and $failureCount -eq 0) {
                    $summaryParts.Add('No service failure events were recorded for this exact service in the preceding 7 days; no failure is confirmed by this evidence.')
                }
                elseif ($null -eq $failureHistory) {
                    $summaryParts.Add('Failure-event history was not requested; no failure is confirmed by this evidence.')
                }
                else {
                    $summaryParts.Add("Failure-event history could not be queried ($($failureHistory.status.queryStatus)); the stopped state is observed, but failure is not established.")
                }

                $severity = if ($failureConfirmed) { 'High' } elseif ($runningDependents.Count -gt 0) { 'Medium' } else { 'Low' }
                if (-not $failureConfirmed -and $failureKnown -and $failureCount -eq 0) {
                    $possibleCauses = @('Intentional manual stop or administrative action', 'Updater or on-demand component not currently active', 'Startup configuration or dependency state (no failure evidence observed)')
                }
                elseif ($failureConfirmed) {
                    $possibleCauses = @('Service terminated unexpectedly (failure events observed)', 'Dependency failure', 'Service binary or configuration issue', 'Manual stop after failure')
                }
                else {
                    $possibleCauses = @('Stopped state observed; cause not established (event history unavailable)')
                }
                $recommendation = if ($failureConfirmed) {
                    'Review the recorded failure events and dependent services. Restart only when the exact service is required and is an approved allowlisted target; LSDR does not expand restart permissions.'
                }
                else {
                    'The service is observed stopped; no failure was confirmed. Confirm whether the service is required before taking action. Restart is available only when the exact service is in the approved allowlist.'
                }

                $evidenceList = [System.Collections.Generic.List[object]]::new()
                $evidenceList.Add([PSCustomObject]@{
                        evidenceType = 'Service'; source = $moduleId; label = 'Service State'
                        value = 'Stopped'; unit = 'State'; targetKey = $serviceName
                        observedAtUtc = $startedAtStr
                        summary = "StartMode=Auto; State=Stopped; TriggerStart=False; Binary=$binaryName; Account=$($stoppedService.StartName)"
                        sensitivity = 'Low'
                    })
                $evidenceList.Add([PSCustomObject]@{
                        evidenceType = 'Service'; source = $moduleId; label = 'Service Failure Evidence'
                        value = if ($failureKnown) { $failureCount } else { 'Unknown' }
                        unit = 'Count'; targetKey = $serviceName
                        observedAtUtc = if ($lastFailureUtc) { $lastFailureUtc } else { $startedAtStr }
                        summary = if ($failureConfirmed) { "Observed $failureCount failure event(s) for $serviceName in 7d; latest $lastFailureUtc" }
                        elseif ($failureKnown) { "Observed zero failure events for $serviceName in 7d (query status: $($failureHistory.status.queryStatus))" }
                        else { "Failure-event history unavailable ($($failureHistory.status.queryStatus))" }
                        sensitivity = 'Low'
                    })
                $evidenceList.Add([PSCustomObject]@{
                        evidenceType = 'Service'; source = $moduleId; label = 'Service Dependencies'
                        value = $dependencyNames.Count; unit = 'Count'; targetKey = $serviceName
                        observedAtUtc = $startedAtStr
                        summary = if ($null -ne $dependencyInfo -and $dependencyInfo.dataQuality -in @('Complete', 'Partial')) { "Dependent services: $(if ($dependencyNames.Count -gt 0) { ($dependentStates | ForEach-Object { "$($_.name) [$($_.state)]" }) -join ', ' } else { 'none observed' })" } else { 'Dependency query unavailable' }
                        sensitivity = 'Low'
                    })

                $findings.Add([PSCustomObject]@{
                        findingId = [guid]::NewGuid().ToString(); ruleId = 'SVC.AutoStopped'
                        moduleId = $moduleId; category = 'ProcessService'; targetKey = $serviceName
                        status = 'Finding'; severity = $severity; confidence = 'High'
                        dataQuality = $serviceDataQuality; title = "Automatic service '$serviceName' is observed stopped"
                        summary = ($summaryParts -join ' ')
                        evidence = $evidenceList.ToArray()
                        possibleCauses = $possibleCauses; likelyCause = $null
                        temporalContext = [PSCustomObject]@{
                            observedAtUtc = $startedAtStr
                            windowStartUtc = if ($null -ne $failureHistory) { $failureHistory.windowStartUtc } else { $null }
                            windowEndUtc = if ($null -ne $failureHistory) { $failureHistory.windowEndUtc } else { $null }
                        }
                        recommendation = $recommendation
                        suggestedRemediationIds = @('LSDR.REM.RestartAllowedService'); references = @()
                        extensions = [PSCustomObject]@{
                            assertionType = 'Direct observation'
                            observedState = 'Stopped'
                            startupMode = [string]$stoppedService.StartMode
                            triggerStart = $false
                            associatedApplication = $binaryName
                            serviceBinary = $binaryName
                            dependentServices = $dependentStates.ToArray()
                            runningDependentServices = @($runningDependents | ForEach-Object { $_.name })
                            failureEventWindowDays = 7
                            failureEventQueryStatus = if ($null -ne $failureHistory) { $failureHistory.status.queryStatus } else { 'NotRequested' }
                            failureEventCount = $failureCount
                            lastFailureEventUtc = $lastFailureUtc
                            failureConfirmed = $failureConfirmed
                            dependencyQueryStatus = if ($null -ne $dependencyInfo) { $dependencyInfo.queryStatus } else { 'NotRequested' }
                            allowlistRestartUnchanged = $true
                        }
                    })
            }
        }
    }

    # --- Top processes by cumulative CPU time ---
    # System Idle Process (PID 0) is excluded: WMI attributes accumulated idle
    # time to it as KernelModeTime, which would both dominate the cumulative
    # total (skewing every real process's percentage toward zero) and, left in
    # the sort, falsely appear as the "top" CPU consumer.
    $processProperties = @('ProcessId', 'Name', 'WorkingSetSize', 'KernelModeTime', 'UserModeTime', 'CreationDate')
    if ($includeProcessPaths) {
        $processProperties += 'ExecutablePath'
    }
    $rawProcesses = @(Get-CimInstance -ClassName Win32_Process -Property $processProperties |
        Where-Object { $_.ProcessId -ne 0 })
    $processes = [System.Collections.Generic.List[object]]::new()
    foreach ($rawProcess in $rawProcesses) {
        $processStartTimeUtc = ConvertTo-LsdrProcessStartTimeUtc -CreationDate $rawProcess.CreationDate
        $executablePath = $null
        $pathDataQuality = 'NotRequested'
        if ($includeProcessPaths) {
            $pathDataQuality = 'Unavailable'
            if ($null -ne $rawProcess.PSObject.Properties['ExecutablePath'] -and
                -not [string]::IsNullOrWhiteSpace([string]$rawProcess.ExecutablePath)) {
                $executablePath = [string]$rawProcess.ExecutablePath
                $pathDataQuality = 'Complete'
            }
        }
        $identityKey = if ([string]::IsNullOrWhiteSpace($processStartTimeUtc)) {
            "$($rawProcess.ProcessId)|Unavailable"
        }
        else {
            "$($rawProcess.ProcessId)|$processStartTimeUtc"
        }
        $processes.Add([PSCustomObject]@{
                ProcessId           = [int]$rawProcess.ProcessId
                Name                = [string]$rawProcess.Name
                ApplicationName     = Get-LsdrProcessApplicationName -ProcessName ([string]$rawProcess.Name) -ExecutablePath $executablePath
                ExecutablePath      = $executablePath
                ProcessStartTimeUtc = $processStartTimeUtc
                IdentityKey         = $identityKey
                PathDataQuality     = $pathDataQuality
                WorkingSetSize      = [long]$rawProcess.WorkingSetSize
                KernelModeTime      = [double]$rawProcess.KernelModeTime
                UserModeTime        = [double]$rawProcess.UserModeTime
            })
    }
    $totalKernel = if ($processes.Count -gt 0) { [double](($processes | Measure-Object -Property KernelModeTime -Sum).Sum) } else { 0.0 }
    $totalUser = if ($processes.Count -gt 0) { [double](($processes | Measure-Object -Property UserModeTime -Sum).Sum) } else { 0.0 }
    $totalCpuTime = $totalKernel + $totalUser
    $totalCpuSeconds = if ($totalCpuTime -gt 0) { [math]::Round($totalCpuTime / 10000000, 2) } else { 0 }

    if ($totalCpuTime -gt 0) {
        $topProcs = $processes | Sort-Object { ($_.KernelModeTime + $_.UserModeTime) } -Descending | Select-Object -First $topConsumers
        $procList = [System.Collections.Generic.List[object]]::new()
        foreach ($p in $topProcs) {
            $cpuTime = $p.KernelModeTime + $p.UserModeTime
            $pct = [math]::Round(($cpuTime / $totalCpuTime) * 100, 1)
            $procList.Add([PSCustomObject]@{
                    processId = $p.ProcessId; name = $p.Name; applicationName = $p.ApplicationName
                    executablePath = $p.ExecutablePath; processStartTimeUtc = $p.ProcessStartTimeUtc
                    identityKey = $p.IdentityKey; pathDataQuality = $p.PathDataQuality
                    cumulativeCpuTimeSeconds = [math]::Round($cpuTime / 10000000, 2)
                    cumulativeCpuSharePercent = $pct
                    workingSetMB = [math]::Round($p.WorkingSetSize / 1MB, 1)
                })
        }
        $metrics.Add([PSCustomObject]@{
            metricId = 'process.topConsumers'; name = 'Top Processes by Cumulative CPU Time'
            value = ($procList | ConvertTo-Json -Depth 5 -Compress); unit = 'List'; aggregation = 'State'
            targetKey = 'Host'; dataQuality = 'Complete'; sampleStartUtc = $null; sampleEndUtc = $null
            referenceRange = $null; sensitivity = if ($includeProcessPaths) { 'Moderate' } else { 'Low' }
            extensions = [PSCustomObject]@{
                metricSemantics = 'CumulativeCpuShare'
                denominator = 'Sum of KernelModeTime and UserModeTime across all observed non-idle processes at snapshot'
                totalDenominatorCpuTimeSeconds = $totalCpuSeconds
                observationWindow = 'Process lifetime to snapshot'
                observedAtUtc = $startedAtStr
                currentUtilization = $false
            }
        })

        # Flag any single process accounting for > 50% of cumulative process CPU
        # time. This is a lifetime attribution observation, not current CPU
        # utilization and not by itself evidence of runaway behavior.
        foreach ($p in $topProcs) {
            $cpuTime = $p.KernelModeTime + $p.UserModeTime
            $pct = ($cpuTime / $totalCpuTime) * 100
            if ($pct -gt 50) {
                $pctRounded = [math]::Round($pct, 1)
                $cpuSecondsRounded = [math]::Round($cpuTime / 10000000, 2)
                $findings.Add([PSCustomObject]@{
                        findingId = [guid]::NewGuid().ToString(); ruleId = 'PROC.HighCpu'
                        moduleId = $moduleId; category = 'ProcessService'; targetKey = $p.IdentityKey
                        status = 'Finding'; severity = 'Low'; confidence = 'Low'
                        dataQuality = 'Complete'; title = "Process '$($p.Name)' (PID $($p.ProcessId)) accounts for $pctRounded% of cumulative CPU time"
                        summary = "Process '$($p.Name)' (PID $($p.ProcessId)) accounts for $pctRounded% of cumulative CPU time since its start, measured against total CPU time accumulated by all observed non-idle processes at $startedAtStr. This is a lifetime cumulative share, not current CPU utilization, and does not by itself indicate runaway behavior; compare sampled interval CPU utilization and host pressure before drawing conclusions."
                        evidence = @([PSCustomObject]@{
                                evidenceType = 'Performance'; source = $moduleId; label = 'Cumulative CPU Share'
                                value = $pctRounded; unit = 'Percent'; targetKey = $p.IdentityKey
                                observedAtUtc = $startedAtStr
                                summary = "Cumulative CPU share: $pctRounded% of $totalCpuSeconds s total process CPU time across non-idle processes; process cumulative time=$cpuSecondsRounded s; process start=$($p.ProcessStartTimeUtc)"
                                sensitivity = 'Low'
                            })
                        possibleCauses = @('Resource-intensive workload accumulated over process lifetime', 'Long-running application or virtual-machine workload', 'Shared compute workload')
                        likelyCause = $null
                        temporalContext = $null
                        recommendation = 'Review the process identity, application, executable path, and sampled interval CPU metrics. Save work and close or reconfigure the application through its own UI only when its role is understood; LSDR does not terminate processes or change priorities.'
                        suggestedRemediationIds = @(); references = @()
                        extensions = [PSCustomObject]@{
                            assertionType = 'Direct observation'
                            metricSemantics = 'CumulativeCpuShare'
                            currentUtilization = $false
                            denominator = 'Sum of KernelModeTime and UserModeTime across observed non-idle processes at snapshot'
                            totalDenominatorCpuTimeSeconds = $totalCpuSeconds
                            observationWindow = 'Process lifetime to snapshot'
                            observedAtUtc = $startedAtStr
                            processId = $p.ProcessId
                            processName = $p.Name
                            processStartTimeUtc = $p.ProcessStartTimeUtc
                            cumulativeCpuTimeSeconds = $cpuSecondsRounded
                            cumulativeCpuSharePercent = $pctRounded
                            sampledCpuMetricId = "cpu.process.$($p.ProcessId).percent"
                            sampledCpuUtilizationPercent = $null
                        }
                    })
            }
        }
    }

    # --- Top memory-consuming processes ---
    $totalWS = if ($processes.Count -gt 0) { [double](($processes | Measure-Object -Property WorkingSetSize -Sum).Sum) } else { 0.0 }
    if ($totalWS -gt 0) {
        $topMem = $processes | Sort-Object WorkingSetSize -Descending | Select-Object -First $topConsumers
        $memList = [System.Collections.Generic.List[object]]::new()
        foreach ($p in $topMem) {
            $memList.Add([PSCustomObject]@{
                    processId = $p.ProcessId; name = $p.Name; applicationName = $p.ApplicationName
                    executablePath = $p.ExecutablePath; processStartTimeUtc = $p.ProcessStartTimeUtc
                    identityKey = $p.IdentityKey; pathDataQuality = $p.PathDataQuality
                    workingSetMB = [math]::Round($p.WorkingSetSize / 1MB, 1)
                })
        }
        $metrics.Add([PSCustomObject]@{
            metricId = 'process.topMemory'; name = 'Top Memory Processes'
            value = ($memList | ConvertTo-Json -Depth 5 -Compress); unit = 'List'; aggregation = 'State'
            targetKey = 'Host'; dataQuality = 'Complete'; sampleStartUtc = $null; sampleEndUtc = $null
            referenceRange = $null; sensitivity = if ($includeProcessPaths) { 'Moderate' } else { 'Low' }
        })
    }

    # --- Service crash loop detection (event-based) ---
    if ($includeServiceCrashHistory -and $null -ne $failureHistory -and $failureHistory.status.dataQuality -in @('Complete', 'Partial') -and $null -ne $failureHistory.totalCount -and $failureHistory.totalCount -ge 3) {
        $serviceGroups = [System.Collections.Generic.List[object]]::new()
        foreach ($key in @($failureHistory.byService.Keys)) {
            $groupEvents = @($failureHistory.byService[$key] | Sort-Object observedAtUtc)
            if ($groupEvents.Count -gt 0) {
                $serviceGroups.Add([PSCustomObject]@{
                        serviceName = [string]$key
                        count = $groupEvents.Count
                        firstSeenUtc = $groupEvents[0].observedAtUtc
                        lastSeenUtc = $groupEvents[$groupEvents.Count - 1].observedAtUtc
                        eventIds = @($groupEvents | ForEach-Object { $_.eventId } | Select-Object -Unique)
                    })
            }
        }
        $orderedGroups = @($serviceGroups | Sort-Object count -Descending)
        $topSummary = @($orderedGroups | Select-Object -First 5 | ForEach-Object { "$($_.serviceName) x$($_.count)" }) -join '; '
        $latestFailure = @($failureHistory.events | ForEach-Object { $_.observedAtUtc } | Sort-Object)[-1]
        $evidence = [System.Collections.Generic.List[object]]::new()
        $evidence.Add([PSCustomObject]@{
                evidenceType = 'EventLog'; source = $moduleId; label = 'Service Failures'
                value = $failureHistory.totalCount; unit = 'Count'; targetKey = 'Host'
                observedAtUtc = $latestFailure; summary = $topSummary; sensitivity = 'Low'
            })
        foreach ($group in @($orderedGroups | Select-Object -First 5)) {
            $evidence.Add([PSCustomObject]@{
                    evidenceType = 'EventLog'; source = $moduleId; label = 'Service Failure Group'
                    value = $group.count; unit = 'Count'; targetKey = $group.serviceName
                    observedAtUtc = $group.lastSeenUtc
                    summary = "$($group.serviceName): $($group.count) failure event(s) between $($group.firstSeenUtc) and $($group.lastSeenUtc) (event IDs: $($group.eventIds -join ', '))"
                    sensitivity = 'Low'
                })
        }
        $findings.Add([PSCustomObject]@{
                findingId = [guid]::NewGuid().ToString(); ruleId = 'SVC.CrashLoop'
                moduleId = $moduleId; category = 'ProcessService'; targetKey = 'Host'
                status = 'Finding'; severity = 'High'; confidence = 'High'
                dataQuality = $failureHistory.status.dataQuality
                title = "Service failure events detected ($($failureHistory.totalCount) events in 7d)"
                summary = "Recorded service termination/failure events (7031/7034/7043) in the preceding 7 days: $topSummary. These are direct event-log observations of service failures; root cause requires reviewing the affected services and dependencies."
                evidence = $evidence.ToArray()
                possibleCauses = @('Service crash or unexpected termination', 'Dependency failure', 'Corrupt service binary', 'Resource exhaustion')
                likelyCause = $null
                temporalContext = [PSCustomObject]@{
                    observedAtUtc = $latestFailure
                    windowStartUtc = $failureHistory.windowStartUtc
                    windowEndUtc = $failureHistory.windowEndUtc
                }
                recommendation = 'Investigate the named services, their dependencies, and recent failure events. Restart only exact allowlisted services through the governed remediation path.'
                suggestedRemediationIds = @(); references = @()
                extensions = [PSCustomObject]@{
                    assertionType = 'Direct observation'
                    eventWindowDays = 7
                    truncated = $failureHistory.truncated
                    services = @($orderedGroups)
                }
            })
    }

    # --- Total process/service counts ---
    $metrics.Add([PSCustomObject]@{
        metricId = 'process.total.count'; name = 'Total Processes'
        value = $processes.Count; unit = 'Count'; aggregation = 'Count'; targetKey = 'Host'
        dataQuality = 'Complete'; sampleStartUtc = $null; sampleEndUtc = $null
        referenceRange = $null; sensitivity = 'Low'
    })
    if ($includeStoppedServiceHealth -and $serviceInventoryQuality -eq 'Complete') {
        $metrics.Add([PSCustomObject]@{
            metricId = 'service.automatic.count'; name = 'Automatic Services'
            value = $autoServices.Count; unit = 'Count'; aggregation = 'Count'; targetKey = 'Host'
            dataQuality = 'Complete'; sampleStartUtc = $null; sampleEndUtc = $null
            referenceRange = $null; sensitivity = 'Low'
        })
    }
}
catch {
    $dataQuality = 'Partial'
    $errors.Add([PSCustomObject]@{ code = 'ProcessServiceError'; message = $_.Exception.Message })
}

if ($dataQuality -ne 'Complete' -or $errors.Count -gt 0) { $dataQuality = 'Partial' }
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
