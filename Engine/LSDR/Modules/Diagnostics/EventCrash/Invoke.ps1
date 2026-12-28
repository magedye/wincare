#requires -Version 5.1
<#
.SYNOPSIS
    D08 - Event, Crash, and Hang Correlation diagnostic module.
.DESCRIPTION
    Reads Application Error/Hang, WER, BugCheck, Kernel-Power, and service
    failure events. Groups application crash signatures (application, faulting
    module, exception code, timestamps) and distinguishes observed-zero event
    queries from unavailable or failed queries. Does not parse memory dumps or
    modify system state.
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
$moduleId = 'LSDR.DIAG.EventCrash'
$moduleVersion = '1.0.0'

$metrics = [System.Collections.Generic.List[object]]::new()
$findings = [System.Collections.Generic.List[object]]::new()
$warnings = [System.Collections.Generic.List[object]]::new()
$errors = [System.Collections.Generic.List[object]]::new()
$dataQuality = 'Complete'

# Parameters (profile-driven: windowDays takes precedence; windowHours covers short/Quick scans)
$eventWindowDays = 7
$maxEvents = 100
if (($null -ne $inputData.PSObject.Properties['parameters']) -and $null -ne $inputData.parameters) {
    $moduleParams = $inputData.parameters
    if ($null -ne $moduleParams.PSObject.Properties['windowDays']) {
        $eventWindowDays = [double]$moduleParams.windowDays
    }
    elseif ($null -ne $moduleParams.PSObject.Properties['windowHours']) {
        $eventWindowDays = [double]$moduleParams.windowHours / 24.0
    }
    elseif ($null -ne $moduleParams.PSObject.Properties['eventWindowDays']) {
        $eventWindowDays = [double]$moduleParams.eventWindowDays
    }
    if ($null -ne $moduleParams.PSObject.Properties['maxEvents']) {
        $maxEvents = [int]$moduleParams.maxEvents
    }
}

$since = $startedAtUtc.AddDays(-$eventWindowDays)
$windowStartUtc = $since.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')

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

function Get-LsdrSafeLeaf {
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowNull()][string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    $text = $Value.Trim().Trim('"')
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    $leaf = $text
    if ($text -match '[\\/]') {
        try { $leaf = [System.IO.Path]::GetFileName($text) } catch { $leaf = $text }
    }
    if ([string]::IsNullOrWhiteSpace($leaf)) { return $null }
    if ($leaf.Length -gt 160) { $leaf = $leaf.Substring(0, 160) }
    return $leaf
}

function Get-LsdrSafeExceptionCode {
    param([AllowNull()][string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return 'Unavailable' }
    $text = $Value.Trim()
    if ($text.Length -gt 32) { $text = $text.Substring(0, 32) }
    return $text
}

function New-LsdrEventMetric {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Factory function returns an in-memory metric object; no system state is changed.')]
    param(
        [string]$MetricId,
        [string]$Name,
        [object]$Value,
        [string]$Unit,
        [string]$DataQuality,
        [object]$Extensions
    )
    return [PSCustomObject]@{
        metricId = $MetricId; name = $Name; value = $Value; unit = $Unit; aggregation = 'Count'
        targetKey = 'Host'; dataQuality = $DataQuality; sampleStartUtc = $null; sampleEndUtc = $null
        referenceRange = $null; sensitivity = 'Low'; extensions = $Extensions
    }
}

function Get-LsdrEventQueryExtension {
    param([object]$Status, [bool]$Truncated, [int]$MaxEvents)
    return [PSCustomObject]@{
        queryStatus = $Status.queryStatus
        observedZero = $Status.observedZero
        dataQualityCategory = $Status.category
        truncated = $Truncated
        maxEvents = $MaxEvents
        windowStartUtc = $windowStartUtc
        windowEndUtc = $startedAtStr
        timeRangeFilterApplied = $true
    }
}

try {
    # --- Application crashes and hangs (Event ID 1000, 1001, 1002) ---
    $appCrashCount = 0
    $appHangCount = 0
    $lastAppCrashUtc = $null
    $lastAppHangUtc = $null
    $crashRecords = [System.Collections.Generic.List[object]]::new()
    $hangRecords = [System.Collections.Generic.List[object]]::new()
    $appQueryStatus = $null
    $appTruncated = $false
    try {
        $appEvents = @(Get-WinEvent -FilterHashtable @{
                LogName = 'Application'; Id = 1000, 1001, 1002; StartTime = $since
            } -MaxEvents $maxEvents -ErrorAction Stop)
        $appQueryStatus = [PSCustomObject]@{
            queryStatus = if ($appEvents.Count -eq 0) { 'NoMatchingEvents' } else { 'Observed' }
            observedZero = ($appEvents.Count -eq 0); dataQuality = 'Complete'
            category = if ($appEvents.Count -eq 0) { 'ObservedZero' } else { 'Observed' }; message = $null
        }
        $appTruncated = ($appEvents.Count -ge $maxEvents)
        if ($appTruncated) { $appQueryStatus.dataQuality = 'Partial' }

        foreach ($evt in $appEvents) {
            $evtUtc = $evt.TimeCreated.ToUniversalTime()
            $data = @(Get-LsdrEventDataValues -EventRecord $evt)
            if ($evt.Id -eq 1000) {
                $appCrashCount++
                if ($null -eq $lastAppCrashUtc -or $evtUtc -gt $lastAppCrashUtc) { $lastAppCrashUtc = $evtUtc }
                $application = if ($data.Count -gt 0) { Get-LsdrSafeLeaf -Value $data[0] } else { $null }
                if ([string]::IsNullOrWhiteSpace($application)) { $application = 'UnknownApplication' }
                $faultingModule = if ($data.Count -gt 3) { Get-LsdrSafeLeaf -Value $data[3] } else { $null }
                if ([string]::IsNullOrWhiteSpace($faultingModule)) { $faultingModule = 'Unavailable' }
                $exceptionCode = if ($data.Count -gt 6) { Get-LsdrSafeExceptionCode -Value $data[6] } else { 'Unavailable' }
                $crashRecords.Add([PSCustomObject]@{
                        observedAtUtc = $evtUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                        eventId = [int]$evt.Id
                        application = $application
                        faultingModule = $faultingModule
                        exceptionCode = $exceptionCode
                    })
            }
            elseif ($evt.Id -eq 1002) {
                $appHangCount++
                if ($null -eq $lastAppHangUtc -or $evtUtc -gt $lastAppHangUtc) { $lastAppHangUtc = $evtUtc }
                $application = if ($data.Count -gt 0) { Get-LsdrSafeLeaf -Value $data[0] } else { $null }
                if ([string]::IsNullOrWhiteSpace($application)) { $application = 'UnknownApplication' }
                $hangRecords.Add([PSCustomObject]@{
                        observedAtUtc = $evtUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                        eventId = [int]$evt.Id
                        application = $application
                    })
            }
        }
    }
    catch {
        $appQueryStatus = Get-LsdrEventQueryStatus -ErrorRecord $_
        if ($appQueryStatus.queryStatus -ne 'NoMatchingEvents') {
            $dataQuality = 'Partial'
            $warnings.Add([PSCustomObject]@{ code = 'AppLogUnavailable'; message = "Application log query $($appQueryStatus.queryStatus): $($appQueryStatus.message)" })
        }
    }

    if ($appQueryStatus.dataQuality -eq 'Partial') { $dataQuality = 'Partial' }
    if ($appQueryStatus.dataQuality -eq 'Complete' -and $appTruncated) {
        $dataQuality = 'Partial'
        $warnings.Add([PSCustomObject]@{ code = 'AppLogTruncated'; message = "Application log reached the $maxEvents event bound; counts may be incomplete." })
    }

    $crashGroups = [System.Collections.Generic.List[object]]::new()
    if ($crashRecords.Count -gt 0) {
        $groupMap = @{}
        foreach ($record in $crashRecords) {
            $key = "$($record.application)|$($record.faultingModule)|$($record.exceptionCode)"
            if (-not $groupMap.ContainsKey($key)) {
                $groupMap[$key] = [System.Collections.Generic.List[object]]::new()
            }
            $groupMap[$key].Add($record)
        }
        foreach ($key in @($groupMap.Keys)) {
            $items = @($groupMap[$key] | Sort-Object observedAtUtc)
            $crashGroups.Add([PSCustomObject]@{
                    application = $items[0].application
                    faultingModule = $items[0].faultingModule
                    exceptionCode = $items[0].exceptionCode
                    count = $items.Count
                    firstSeenUtc = $items[0].observedAtUtc
                    lastSeenUtc = $items[$items.Count - 1].observedAtUtc
                    eventIds = @($items | ForEach-Object { $_.eventId } | Select-Object -Unique)
                })
        }
    }
    $orderedCrashGroups = @($crashGroups | Sort-Object @{ Expression = { $_.count }; Descending = $true }, @{ Expression = { $_.lastSeenUtc }; Descending = $true })
    $recentCrashSample = @($crashRecords | Sort-Object observedAtUtc -Descending | Select-Object -First 10)

    $crashMetricDataQuality = $appQueryStatus.dataQuality
    $crashMetricValue = if ($appQueryStatus.dataQuality -in @('Unavailable', 'Unsupported')) { 'Unknown' } else { $appCrashCount }
    $metrics.Add((New-LsdrEventMetric -MetricId 'event.appCrash.count' -Name 'Application Crashes' -Value $crashMetricValue -Unit 'Count' -DataQuality $crashMetricDataQuality `
                -Extensions ([PSCustomObject]@{
                    queryStatus = $appQueryStatus.queryStatus; observedZero = $appQueryStatus.observedZero
                    truncated = $appTruncated; maxEvents = $maxEvents; windowStartUtc = $windowStartUtc; windowEndUtc = $startedAtStr
                    timeRangeFilterApplied = $true; eventId = 1000
                    groups = @($orderedCrashGroups | Select-Object -First 5)
                    recentEvents = $recentCrashSample
                })))
    $appHangMetricValue = $appHangCount
    if ($appQueryStatus.dataQuality -in @('Unavailable', 'Unsupported')) { $appHangMetricValue = 'Unknown' }
    $metrics.Add((New-LsdrEventMetric -MetricId 'event.appHang.count' -Name 'Application Hangs' `
                -Value $appHangMetricValue `
                -Unit 'Count' -DataQuality $crashMetricDataQuality `
                -Extensions ([PSCustomObject]@{
                    queryStatus = $appQueryStatus.queryStatus; observedZero = $appQueryStatus.observedZero
                    truncated = $appTruncated; maxEvents = $maxEvents; windowStartUtc = $windowStartUtc; windowEndUtc = $startedAtStr
                    eventId = 1002; recentEvents = @($hangRecords | Sort-Object observedAtUtc -Descending | Select-Object -First 10)
                })))

    if ($appQueryStatus.dataQuality -eq 'Complete' -and $appCrashCount -ge 3) {
        $lastAppCrashStr = $lastAppCrashUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        $topGroup = $orderedCrashGroups[0]
        $groupSummary = @($orderedCrashGroups | Select-Object -First 5 | ForEach-Object { "$($_.application) [$($_.faultingModule), $($_.exceptionCode)] x$($_.count) (last $($_.lastSeenUtc))" }) -join '; '
        $evidence = [System.Collections.Generic.List[object]]::new()
        $evidence.Add([PSCustomObject]@{
                evidenceType = 'EventLog'; source = $moduleId; label = 'App Crashes'
                value = $appCrashCount; unit = 'Count'; targetKey = 'Host'
                observedAtUtc = $lastAppCrashStr
                summary = "$appCrashCount crashes in $eventWindowDays d window; latest $lastAppCrashStr; observed zero=$($appQueryStatus.observedZero); query=$($appQueryStatus.queryStatus)"
                sensitivity = 'Low'
            })
        foreach ($group in @($orderedCrashGroups | Select-Object -First 5)) {
            $evidence.Add([PSCustomObject]@{
                    evidenceType = 'EventLog'; source = $moduleId; label = 'Crash Signature'
                    value = $group.count; unit = 'Count'; targetKey = $group.application
                    observedAtUtc = $group.lastSeenUtc
                    summary = "$($group.application): $($group.count) crash(es); faulting module=$($group.faultingModule); exception=$($group.exceptionCode); first=$($group.firstSeenUtc); last=$($group.lastSeenUtc)"
                    sensitivity = 'Low'
                })
        }
        $findings.Add([PSCustomObject]@{
                findingId = [guid]::NewGuid().ToString(); ruleId = 'EVT.AppCrashCluster'
                moduleId = $moduleId; category = 'EventCrash'; targetKey = 'Host'
                status = 'Finding'; severity = 'Medium'; confidence = 'Medium'
                dataQuality = $appQueryStatus.dataQuality
                title = "Application crash cluster: $appCrashCount crashes in $($eventWindowDays)d"
                summary = "Multiple application crashes were observed in the last $eventWindowDays days (latest $lastAppCrashStr). Repeated signatures: $groupSummary. These are direct event-log observations; possible explanations include a faulty application, faulting module, driver conflict, or resource conditions, but crash signatures alone do not establish cause."
                evidence = $evidence.ToArray()
                possibleCauses = @('Faulty application or faulting module', 'Driver conflict', 'Memory corruption', 'Resource exhaustion')
                likelyCause = $null
                temporalContext = [PSCustomObject]@{
                    observedAtUtc = $lastAppCrashStr
                    windowStartUtc = $windowStartUtc
                    windowEndUtc = $startedAtStr
                    eventWindowDays = $eventWindowDays
                    maxEvents = $maxEvents
                    truncated = $appTruncated
                }
                recommendation = "Review the grouped crash signatures (top application: $($topGroup.application); faulting module: $($topGroup.faultingModule); exception: $($topGroup.exceptionCode)) and check for application or module updates and related resource/service evidence."
                suggestedRemediationIds = @(); references = @()
                extensions = [PSCustomObject]@{
                    assertionType = 'Direct observation'
                    affectedApplications = @($orderedCrashGroups | ForEach-Object { $_.application } | Select-Object -Unique)
                    topApplication = $topGroup.application
                    topFaultingModule = $topGroup.faultingModule
                    topExceptionCode = $topGroup.exceptionCode
                    crashGroups = $orderedCrashGroups
                    recentCrashes = $recentCrashSample
                    queryStatus = $appQueryStatus.queryStatus
                    truncated = $appTruncated
                }
            })
    }

    if ($appQueryStatus.dataQuality -eq 'Complete' -and $appHangCount -ge 3) {
        $lastAppHangStr = $lastAppHangUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        $hangGroups = @($hangRecords | Group-Object application | ForEach-Object {
                $items = @($_.Group | Sort-Object observedAtUtc)
                [PSCustomObject]@{ application = $_.Name; count = $_.Count; firstSeenUtc = $items[0].observedAtUtc; lastSeenUtc = $items[$items.Count - 1].observedAtUtc }
            } | Sort-Object @{ Expression = { $_.count }; Descending = $true })
        $findings.Add([PSCustomObject]@{
                findingId = [guid]::NewGuid().ToString(); ruleId = 'EVT.AppHangCluster'
                moduleId = $moduleId; category = 'EventCrash'; targetKey = 'Host'
                status = 'Finding'; severity = 'Medium'; confidence = 'Medium'
                dataQuality = $appQueryStatus.dataQuality; title = "Application hang cluster: $appHangCount hangs in $($eventWindowDays)d"
                summary = "Multiple application hangs were observed in the last $eventWindowDays days (latest $lastAppHangStr). Affected applications: $(@($hangGroups | Select-Object -First 5 | ForEach-Object { "$($_.application) x$($_.count)" }) -join '; '). Possible explanations include UI thread blocking, deadlock, or resource starvation; hang events do not establish cause."
                evidence = @([PSCustomObject]@{
                        evidenceType = 'EventLog'; source = $moduleId; label = 'App Hangs'
                        value = $appHangCount; unit = 'Count'; targetKey = 'Host'
                        observedAtUtc = $lastAppHangStr; summary = "$appHangCount hangs in $eventWindowDays d window; latest $lastAppHangStr"; sensitivity = 'Low'
                    })
                possibleCauses = @('UI thread blocking', 'Deadlock', 'Disk I/O stall', 'Network timeout'); likelyCause = $null
                temporalContext = [PSCustomObject]@{ observedAtUtc = $lastAppHangStr; windowStartUtc = $windowStartUtc; windowEndUtc = $startedAtStr; eventWindowDays = $eventWindowDays; truncated = $appTruncated }
                recommendation = 'Review the grouped hang applications and check if hangs align with disk, CPU, memory, or service evidence.'
                suggestedRemediationIds = @(); references = @()
                extensions = [PSCustomObject]@{ assertionType = 'Direct observation'; affectedApplications = @($hangGroups | ForEach-Object { $_.application }); hangGroups = $hangGroups; queryStatus = $appQueryStatus.queryStatus; truncated = $appTruncated }
            })
    }

    # --- BugCheck / BSOD (System Event ID 41 Kernel-Power, 1001 BugCheck) ---
    $bugCheckCount = 0
    $unexpectedShutdownCount = 0
    $lastBugCheckUtc = $null
    $sysQueryStatus = $null
    $sysTruncated = $false
    try {
        $sysEvents = @(Get-WinEvent -FilterHashtable @{
                LogName = 'System'; Id = 41, 1001; StartTime = $since
            } -MaxEvents $maxEvents -ErrorAction Stop)
        $sysQueryStatus = [PSCustomObject]@{
            queryStatus = if ($sysEvents.Count -eq 0) { 'NoMatchingEvents' } else { 'Observed' }
            observedZero = ($sysEvents.Count -eq 0); dataQuality = 'Complete'
            category = if ($sysEvents.Count -eq 0) { 'ObservedZero' } else { 'Observed' }; message = $null
        }
        $sysTruncated = ($sysEvents.Count -ge $maxEvents)
        if ($sysTruncated) { $sysQueryStatus.dataQuality = 'Partial' }
        foreach ($evt in $sysEvents) {
            if ($evt.Id -eq 41 -and $evt.ProviderName -eq 'Microsoft-Windows-Kernel-Power') {
                $unexpectedShutdownCount++
                $evtUtc = $evt.TimeCreated.ToUniversalTime()
                if ($null -eq $lastBugCheckUtc -or $evtUtc -gt $lastBugCheckUtc) { $lastBugCheckUtc = $evtUtc }
            }
            elseif ($evt.Id -eq 1001 -and $evt.ProviderName -eq 'Microsoft-Windows-WER-SystemErrorReporting') {
                $bugCheckCount++
                $evtUtc = $evt.TimeCreated.ToUniversalTime()
                if ($null -eq $lastBugCheckUtc -or $evtUtc -gt $lastBugCheckUtc) { $lastBugCheckUtc = $evtUtc }
            }
        }
    }
    catch {
        $sysQueryStatus = Get-LsdrEventQueryStatus -ErrorRecord $_
        if ($sysQueryStatus.queryStatus -ne 'NoMatchingEvents') {
            $dataQuality = 'Partial'
            $warnings.Add([PSCustomObject]@{ code = 'SysLogUnavailable'; message = "System log query $($sysQueryStatus.queryStatus): $($sysQueryStatus.message)" })
        }
    }
    if ($sysQueryStatus.dataQuality -eq 'Partial') { $dataQuality = 'Partial' }
    if ($sysQueryStatus.dataQuality -eq 'Complete' -and $sysTruncated) {
        $dataQuality = 'Partial'
        $warnings.Add([PSCustomObject]@{ code = 'SysLogTruncated'; message = "System crash-event query reached the $maxEvents event bound; counts may be incomplete." })
    }
    $bugCheckMetricValue = $bugCheckCount
    $unexpectedMetricValue = $unexpectedShutdownCount
    if ($sysQueryStatus.dataQuality -in @('Unavailable', 'Unsupported')) { $bugCheckMetricValue = 'Unknown'; $unexpectedMetricValue = 'Unknown' }
    $metrics.Add((New-LsdrEventMetric -MetricId 'event.bugcheck.count' -Name 'BugCheck (BSOD) Events' `
                -Value $bugCheckMetricValue -Unit 'Count' -DataQuality $sysQueryStatus.dataQuality `
                -Extensions (Get-LsdrEventQueryExtension -Status $sysQueryStatus -Truncated $sysTruncated -MaxEvents $maxEvents)))
    $metrics.Add((New-LsdrEventMetric -MetricId 'event.unexpectedShutdown.count' -Name 'Unexpected Shutdowns' `
                -Value $unexpectedMetricValue -Unit 'Count' -DataQuality $sysQueryStatus.dataQuality `
                -Extensions (Get-LsdrEventQueryExtension -Status $sysQueryStatus -Truncated $sysTruncated -MaxEvents $maxEvents)))

    if ($sysQueryStatus.dataQuality -eq 'Complete' -and ($bugCheckCount -gt 0 -or $unexpectedShutdownCount -gt 0)) {
        $totalBsod = $bugCheckCount + $unexpectedShutdownCount
        $sev = if ($totalBsod -ge 2) { 'High' } else { 'Medium' }
        $lastBugCheckStr = $lastBugCheckUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        $findings.Add([PSCustomObject]@{
                findingId = [guid]::NewGuid().ToString(); ruleId = 'EVT.BugCheck'
                moduleId = $moduleId; category = 'EventCrash'; targetKey = 'Host'
                status = 'Finding'; severity = $sev; confidence = 'High'
                dataQuality = $sysQueryStatus.dataQuality; title = "System crash/restart events: $totalBsod in $($eventWindowDays)d"
                summary = "Detected $bugCheckCount BugCheck and $unexpectedShutdownCount unexpected shutdown events in the last $eventWindowDays days. These are direct event-log observations; possible explanations include driver, hardware, or power issues."
                evidence = @([PSCustomObject]@{
                        evidenceType = 'EventLog'; source = $moduleId; label = 'BugCheck/Power'
                        value = $totalBsod; unit = 'Count'; targetKey = 'Host'
                        observedAtUtc = $lastBugCheckStr; summary = "BugCheck: $bugCheckCount, Unexpected: $unexpectedShutdownCount; latest $lastBugCheckStr"; sensitivity = 'Low'
                    })
                possibleCauses = @('Driver fault', 'Hardware failure', 'Overheating', 'Power supply issue', 'Overclocking instability'); likelyCause = $null
                temporalContext = [PSCustomObject]@{ observedAtUtc = $lastBugCheckStr; windowStartUtc = $windowStartUtc; windowEndUtc = $startedAtStr; eventWindowDays = $eventWindowDays; truncated = $sysTruncated }
                recommendation = 'Check driver/PnP events (D09) and disk health (D04) for correlation. Review minidump if available.'
                suggestedRemediationIds = @(); references = @()
                extensions = [PSCustomObject]@{ assertionType = 'Direct observation'; queryStatus = $sysQueryStatus.queryStatus; truncated = $sysTruncated }
            })
    }

    # --- Service failures (7031, 7034, 7043) ---
    $svcFailCount = 0
    $lastSvcFailUtc = $null
    $svcFailRecords = [System.Collections.Generic.List[object]]::new()
    $svcQueryStatus = $null
    $svcTruncated = $false
    try {
        $svcEvents = @(Get-WinEvent -FilterHashtable @{
                LogName = 'System'; Id = 7031, 7034, 7043; StartTime = $since
            } -MaxEvents $maxEvents -ErrorAction Stop)
        $svcQueryStatus = [PSCustomObject]@{
            queryStatus = if ($svcEvents.Count -eq 0) { 'NoMatchingEvents' } else { 'Observed' }
            observedZero = ($svcEvents.Count -eq 0); dataQuality = 'Complete'
            category = if ($svcEvents.Count -eq 0) { 'ObservedZero' } else { 'Observed' }; message = $null
        }
        $svcTruncated = ($svcEvents.Count -ge $maxEvents)
        if ($svcTruncated) { $svcQueryStatus.dataQuality = 'Partial' }
        $svcFailCount = $svcEvents.Count
        foreach ($evt in $svcEvents) {
            $evtUtc = $evt.TimeCreated.ToUniversalTime()
            if ($null -eq $lastSvcFailUtc -or $evtUtc -gt $lastSvcFailUtc) { $lastSvcFailUtc = $evtUtc }
            $data = @(Get-LsdrEventDataValues -EventRecord $evt)
            $serviceName = if ($data.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($data[0])) { Get-LsdrSafeLeaf -Value $data[0] } else { 'UnknownService' }
            $svcFailRecords.Add([PSCustomObject]@{ observedAtUtc = $evtUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ'); eventId = [int]$evt.Id; serviceName = $serviceName })
        }
    }
    catch {
        $svcQueryStatus = Get-LsdrEventQueryStatus -ErrorRecord $_
        if ($svcQueryStatus.queryStatus -ne 'NoMatchingEvents') {
            $dataQuality = 'Partial'
            $warnings.Add([PSCustomObject]@{ code = 'SvcLogUnavailable'; message = "Service failure log query $($svcQueryStatus.queryStatus): $($svcQueryStatus.message)" })
        }
    }
    if ($svcQueryStatus.dataQuality -eq 'Partial') { $dataQuality = 'Partial' }
    if ($svcQueryStatus.dataQuality -eq 'Complete' -and $svcTruncated) {
        $dataQuality = 'Partial'
        $warnings.Add([PSCustomObject]@{ code = 'SvcLogTruncated'; message = "Service failure query reached the $maxEvents event bound; counts may be incomplete." })
    }
    $svcFailMetricValue = $svcFailCount
    if ($svcQueryStatus.dataQuality -in @('Unavailable', 'Unsupported')) { $svcFailMetricValue = 'Unknown' }
    $metrics.Add((New-LsdrEventMetric -MetricId 'event.serviceFailure.count' -Name 'Service Failure Events' `
                -Value $svcFailMetricValue -Unit 'Count' -DataQuality $svcQueryStatus.dataQuality `
                -Extensions (Get-LsdrEventQueryExtension -Status $svcQueryStatus -Truncated $svcTruncated -MaxEvents $maxEvents)))

    if ($svcQueryStatus.dataQuality -eq 'Complete' -and $svcFailCount -ge 5) {
        $lastSvcFailStr = $lastSvcFailUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        $svcGroups = @($svcFailRecords | Group-Object serviceName | ForEach-Object {
                $items = @($_.Group | Sort-Object observedAtUtc)
                [PSCustomObject]@{
                    serviceName = $_.Name; count = $_.Count
                    firstSeenUtc = $items[0].observedAtUtc; lastSeenUtc = $items[$items.Count - 1].observedAtUtc
                    eventIds = @($items | ForEach-Object { $_.eventId } | Select-Object -Unique)
                }
            } | Sort-Object @{ Expression = { $_.count }; Descending = $true })
        $svcEvidence = [System.Collections.Generic.List[object]]::new()
        $svcEvidence.Add([PSCustomObject]@{
                evidenceType = 'EventLog'; source = $moduleId; label = 'Service Failures'
                value = $svcFailCount; unit = 'Count'; targetKey = 'Host'
                observedAtUtc = $lastSvcFailStr; summary = "$svcFailCount service failures in $eventWindowDays d; latest $lastSvcFailStr"; sensitivity = 'Low'
            })
        foreach ($group in @($svcGroups | Select-Object -First 5)) {
            $svcEvidence.Add([PSCustomObject]@{
                    evidenceType = 'EventLog'; source = $moduleId; label = 'Service Failure Group'
                    value = $group.count; unit = 'Count'; targetKey = $group.serviceName
                    observedAtUtc = $group.lastSeenUtc
                    summary = "$($group.serviceName): $($group.count) event(s), first $($group.firstSeenUtc), last $($group.lastSeenUtc), IDs $($group.eventIds -join ', ')"
                    sensitivity = 'Low'
                })
        }
        $findings.Add([PSCustomObject]@{
                findingId = [guid]::NewGuid().ToString(); ruleId = 'EVT.ServiceFailureCluster'
                moduleId = $moduleId; category = 'EventCrash'; targetKey = 'Host'
                status = 'Finding'; severity = 'Medium'; confidence = 'High'
                dataQuality = $svcQueryStatus.dataQuality; title = "Service failure cluster: $svcFailCount events in $($eventWindowDays)d"
                summary = "Elevated service failure events (7031/7034/7043) were observed in the last $eventWindowDays days: $(@($svcGroups | Select-Object -First 5 | ForEach-Object { "$($_.serviceName) x$($_.count)" }) -join '; '). These are direct failure-event observations; root cause requires reviewing affected services and dependencies."
                evidence = $svcEvidence.ToArray()
                possibleCauses = @('Resource exhaustion', 'Dependency chain failure', 'Corrupt service binaries', 'Update regression'); likelyCause = $null
                temporalContext = [PSCustomObject]@{ observedAtUtc = $lastSvcFailStr; windowStartUtc = $windowStartUtc; windowEndUtc = $startedAtStr; eventWindowDays = $eventWindowDays; truncated = $svcTruncated }
                recommendation = 'Correlate affected service names with service dependency state, Process and Service Health, and Windows Update findings.'
                suggestedRemediationIds = @(); references = @()
                extensions = [PSCustomObject]@{ assertionType = 'Direct observation'; services = $svcGroups; queryStatus = $svcQueryStatus.queryStatus; truncated = $svcTruncated }
            })
    }

    # --- WER report count ---
    $werCount = $null
    $werQueryStatus = $null
    $werTruncated = $false
    try {
        $werEvents = @(Get-WinEvent -FilterHashtable @{
                LogName = 'Application'; ProviderName = 'Windows Error Reporting'; StartTime = $since
            } -MaxEvents $maxEvents -ErrorAction Stop)
        $werQueryStatus = [PSCustomObject]@{
            queryStatus = if ($werEvents.Count -eq 0) { 'NoMatchingEvents' } else { 'Observed' }
            observedZero = ($werEvents.Count -eq 0); dataQuality = 'Complete'
            category = if ($werEvents.Count -eq 0) { 'ObservedZero' } else { 'Observed' }; message = $null
        }
        $werCount = $werEvents.Count
        $werTruncated = ($werEvents.Count -ge $maxEvents)
        if ($werTruncated) { $werQueryStatus.dataQuality = 'Partial' }
    }
    catch {
        $werQueryStatus = Get-LsdrEventQueryStatus -ErrorRecord $_
        if ($werQueryStatus.queryStatus -eq 'NoMatchingEvents') {
            $werCount = 0
        }
        else {
            $dataQuality = 'Partial'
            $warnings.Add([PSCustomObject]@{ code = 'WerLogUnavailable'; message = "WER log query $($werQueryStatus.queryStatus): $($werQueryStatus.message)" })
        }
    }
    if ($werQueryStatus.dataQuality -eq 'Partial') { $dataQuality = 'Partial' }
    if ($werQueryStatus.dataQuality -eq 'Complete' -and $werTruncated) {
        $dataQuality = 'Partial'
        $warnings.Add([PSCustomObject]@{ code = 'WerLogTruncated'; message = "WER query reached the $maxEvents event bound; counts may be incomplete." })
    }
    $werMetricValue = $werCount
    if ($werQueryStatus.dataQuality -in @('Unavailable', 'Unsupported')) { $werMetricValue = 'Unknown' }
    $metrics.Add((New-LsdrEventMetric -MetricId 'event.wer.count' -Name 'WER Reports' `
                -Value $werMetricValue -Unit 'Count' -DataQuality $werQueryStatus.dataQuality `
                -Extensions (Get-LsdrEventQueryExtension -Status $werQueryStatus -Truncated $werTruncated -MaxEvents $maxEvents)))
}
catch {
    $dataQuality = 'Partial'
    $errors.Add([PSCustomObject]@{ code = 'EventCrashError'; message = $_.Exception.Message })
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
