#requires -Version 5.1
<#
.SYNOPSIS
    D11 - Windows Update Health diagnostic module.
.DESCRIPTION
    Checks update service state, pending reboot, recent success/failure, cache
    indicators, and update age. Distinguishes successful zero-event queries
    from unavailable event history. Does not repair updates during a scan.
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
$moduleId = 'LSDR.DIAG.WindowsUpdate'
$moduleVersion = '1.0.0'

$metrics = [System.Collections.Generic.List[object]]::new()
$findings = [System.Collections.Generic.List[object]]::new()
$warnings = [System.Collections.Generic.List[object]]::new()
$errors = [System.Collections.Generic.List[object]]::new()
$dataQuality = 'Complete'

$historyDays = 30
$summaryOnly = $false
if (($null -ne $inputData.PSObject.Properties['parameters']) -and $null -ne $inputData.parameters) {
    if ($null -ne $inputData.parameters.PSObject.Properties['historyDays']) {
        $historyDays = [int]$inputData.parameters.historyDays
    }
    if ($null -ne $inputData.parameters.PSObject.Properties['summaryOnly']) {
        $summaryOnly = [bool]$inputData.parameters.summaryOnly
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
        return [PSCustomObject]@{ queryStatus = 'AccessDenied'; observedZero = $false; dataQuality = 'Unavailable'; category = 'AccessDenied'; message = 'Access is denied while querying the Windows Update event log.' }
    }
    if ($fqid -like 'NoMatchingLogFile*' -or $message -match 'does not exist|not found|cannot find the file|log.*not.*available') {
        return [PSCustomObject]@{ queryStatus = 'Unsupported'; observedZero = $false; dataQuality = 'Unsupported'; category = 'Unsupported'; message = 'The Windows Update event log is unavailable on this system.' }
    }
    return [PSCustomObject]@{ queryStatus = 'QueryFailed'; observedZero = $false; dataQuality = 'Unavailable'; category = 'QueryFailed'; message = 'The Windows Update event log query failed.' }
}

try {
    # --- Windows Update service state ---
    $wuService = $null
    $serviceQueryQuality = 'Complete'
    try {
        $wuService = Get-CimInstance -ClassName Win32_Service -Filter "Name='wuauserv'" -ErrorAction Stop
    }
    catch {
        $serviceQueryQuality = 'Unavailable'
        $dataQuality = 'Partial'
        $warnings.Add([PSCustomObject]@{ code = 'UpdateServiceQueryUnavailable'; message = 'Could not query the Windows Update service state.' })
    }
    $metrics.Add([PSCustomObject]@{
            metricId = 'update.service.state'; name = 'Windows Update Service'
            value = if ($null -ne $wuService) { $wuService.State } else { 'Unknown' }
            unit = 'State'; aggregation = 'State'; targetKey = 'wuauserv'
            dataQuality = if ($null -eq $wuService -or $serviceQueryQuality -ne 'Complete') { 'Unavailable' } else { 'Complete' }
            sampleStartUtc = $null; sampleEndUtc = $null; referenceRange = $null; sensitivity = 'Low'
            extensions = [PSCustomObject]@{ queryStatus = if ($serviceQueryQuality -eq 'Complete' -and $null -ne $wuService) { 'Observed' } else { 'Unavailable' } }
        })

    if ($null -ne $wuService -and $wuService.State -eq 'Stopped' -and $wuService.StartMode -eq 'Manual') {
        # Manual start mode is normal for wuauserv - it starts on demand
        $metrics.Add([PSCustomObject]@{
                metricId = 'update.service.startMode'; name = 'WU Service Start Mode'
                value = $wuService.StartMode; unit = 'State'; aggregation = 'State'; targetKey = 'wuauserv'
                dataQuality = 'Complete'; sampleStartUtc = $null; sampleEndUtc = $null
                referenceRange = $null; sensitivity = 'Low'
            })
    }
    elseif ($null -ne $wuService -and $wuService.StartMode -eq 'Disabled') {
        $findings.Add([PSCustomObject]@{
                findingId = [guid]::NewGuid().ToString(); ruleId = 'UPD.ServiceDisabled'
                moduleId = $moduleId; category = 'Update'; targetKey = 'wuauserv'
                status = 'Finding'; severity = 'High'; confidence = 'High'
                dataQuality = 'Complete'; title = 'Windows Update service is disabled'
                summary = 'The Windows Update service (wuauserv) is disabled. The system cannot receive security or quality updates.'
                evidence = @([PSCustomObject]@{
                        evidenceType = 'Service'; source = $moduleId; label = 'Service State'
                        value = 'Disabled'; unit = 'State'; targetKey = 'wuauserv'
                        observedAtUtc = $startedAtStr; summary = 'wuauserv StartMode: Disabled'; sensitivity = 'Low'
                    })
                possibleCauses = @('User disabled', 'Group Policy', 'Optimization tool', 'Third-party update manager'); likelyCause = $null
                temporalContext = $null; recommendation = 'Re-enable the Windows Update service to receive security patches. LSDR does not modify service configuration.'
                suggestedRemediationIds = @(); references = @()
                extensions = [PSCustomObject]@{ assertionType = 'Direct observation' }
            })
    }

    # --- Pending reboot detection ---
    $pendingReboot = $false
    $rebootReasons = [System.Collections.Generic.List[string]]::new()

    # Check Component Based Servicing
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') {
        $pendingReboot = $true
        $rebootReasons.Add('Component Based Servicing')
    }

    # Check Windows Update reboot pending
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') {
        $pendingReboot = $true
        $rebootReasons.Add('Windows Update Auto Update')
    }

    # Check PendingFileRenameOperations
    $sessionKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager'
    try {
        $pendingRenames = (Get-ItemProperty -LiteralPath $sessionKey -Name 'PendingFileRenameOperations' -ErrorAction Stop).PendingFileRenameOperations
        if ($null -ne $pendingRenames -and $pendingRenames.Count -gt 0) {
            $pendingReboot = $true
            $rebootReasons.Add('Pending File Rename Operations')
        }
    }
    catch {
        Write-Verbose "PendingFileRenameOperations not present: $($_.Exception.Message)"
    }

    $metrics.Add([PSCustomObject]@{
            metricId = 'update.pendingReboot'; name = 'Pending Reboot'
            value = if ($pendingReboot) { 'Yes' } else { 'No' }; unit = 'State'; aggregation = 'State'
            targetKey = 'Host'; dataQuality = 'Complete'; sampleStartUtc = $null; sampleEndUtc = $null
            referenceRange = $null; sensitivity = 'Low'
        })

    if ($pendingReboot) {
        $reasons = $rebootReasons -join ', '
        $findings.Add([PSCustomObject]@{
                findingId = [guid]::NewGuid().ToString(); ruleId = 'UPD.PendingReboot'
                moduleId = $moduleId; category = 'Update'; targetKey = 'Host'
                status = 'Finding'; severity = 'Informational'; confidence = 'High'
                dataQuality = 'Complete'; title = 'System reboot is pending'
                summary = "A system reboot is pending ($reasons). Some updates or changes will not take effect until the system restarts. A pending reboot is not evidence of an update failure."
                evidence = @([PSCustomObject]@{
                        evidenceType = 'Configuration'; source = $moduleId; label = 'Reboot Pending'
                        value = $reasons; unit = $null; targetKey = 'Host'
                        observedAtUtc = $startedAtStr; summary = "Pending reboot: $reasons"; sensitivity = 'Low'
                    })
                possibleCauses = @('Windows Update installed', 'Component servicing', 'File rename pending'); likelyCause = $null
                temporalContext = $null; recommendation = 'Schedule a convenient time to restart the system.'
                suggestedRemediationIds = @(); references = @()
                extensions = [PSCustomObject]@{ assertionType = 'Direct observation' }
            })
    }

    # --- Update history via event log ---
    # Skipped entirely under summaryOnly (Quick scan): querying up to 200
    # events from the WindowsUpdateClient operational log is one of this
    # module's slower operations and Quick only needs service/reboot state.
    $since = $startedAtUtc.AddDays(-$historyDays)
    $windowStartUtc = $since.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    $updateSuccessCount = $null
    $updateFailCount = $null
    $lastSuccessDate = $null
    $failureTimes = [System.Collections.Generic.List[string]]::new()
    $historyQueryStatus = $null

    if (-not $summaryOnly) {
        $updateEvents = @()
        try {
            $updateEvents = @(Get-WinEvent -LogName 'Microsoft-Windows-WindowsUpdateClient/Operational' -MaxEvents 200 -ErrorAction Stop |
                Where-Object { $_.TimeCreated -ge $since })
            $historyQueryStatus = [PSCustomObject]@{
                queryStatus = if ($updateEvents.Count -eq 0) { 'NoMatchingEvents' } else { 'Observed' }
                observedZero = ($updateEvents.Count -eq 0); dataQuality = 'Complete'
                category = if ($updateEvents.Count -eq 0) { 'ObservedZero' } else { 'Observed' }; message = $null
            }
            $updateSuccessCount = 0
            $updateFailCount = 0
            foreach ($evt in $updateEvents) {
                # Event 19 = Installation Successful, 20 = Installation Failure
                if ($evt.Id -eq 19) {
                    $updateSuccessCount++
                    if ($null -eq $lastSuccessDate -or $evt.TimeCreated -gt $lastSuccessDate) {
                        $lastSuccessDate = $evt.TimeCreated
                    }
                }
                elseif ($evt.Id -eq 20) {
                    $updateFailCount++
                    $failureTimes.Add($evt.TimeCreated.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ'))
                }
            }
            if ($updateEvents.Count -ge 200) { $historyQueryStatus.dataQuality = 'Partial' }
        }
        catch {
            $historyQueryStatus = Get-LsdrEventQueryStatus -ErrorRecord $_
            if ($historyQueryStatus.queryStatus -eq 'NoMatchingEvents') {
                $updateEvents = @()
                $updateSuccessCount = 0
                $updateFailCount = 0
            }
            else {
                $dataQuality = 'Partial'
                $warnings.Add([PSCustomObject]@{ code = 'UpdateLogUnavailable'; message = "Windows Update history query $($historyQueryStatus.queryStatus): $($historyQueryStatus.message)" })
            }
        }

        $historyQuality = $historyQueryStatus.dataQuality
        $successMetricValue = $updateSuccessCount
        $failMetricValue = $updateFailCount
        if ($historyQuality -in @('Unavailable', 'Unsupported')) {
            $successMetricValue = 'Unknown'
            $failMetricValue = 'Unknown'
        }
        $metrics.Add([PSCustomObject]@{
                metricId = 'update.success.count'; name = 'Successful Updates'
                value = $successMetricValue; unit = 'Count'; aggregation = 'Count'; targetKey = 'Host'
                dataQuality = $historyQuality; sampleStartUtc = $windowStartUtc; sampleEndUtc = $startedAtStr
                referenceRange = $null; sensitivity = 'Low'
                extensions = [PSCustomObject]@{
                    queryStatus = $historyQueryStatus.queryStatus; observedZero = $historyQueryStatus.observedZero
                    windowStartUtc = $windowStartUtc; windowEndUtc = $startedAtStr; historyDays = $historyDays
                    truncated = ($updateEvents.Count -ge 200); timeRangeFilterApplied = $true
                }
            })
        $metrics.Add([PSCustomObject]@{
                metricId = 'update.failure.count'; name = 'Failed Updates'
                value = $failMetricValue; unit = 'Count'; aggregation = 'Count'; targetKey = 'Host'
                dataQuality = $historyQuality; sampleStartUtc = $windowStartUtc; sampleEndUtc = $startedAtStr
                referenceRange = $null; sensitivity = 'Low'
                extensions = [PSCustomObject]@{
                    queryStatus = $historyQueryStatus.queryStatus; observedZero = $historyQueryStatus.observedZero
                    windowStartUtc = $windowStartUtc; windowEndUtc = $startedAtStr; historyDays = $historyDays
                    truncated = ($updateEvents.Count -ge 200); timeRangeFilterApplied = $true
                    observedFailureCount = $updateFailCount; observedSuccessCount = $updateSuccessCount
                }
            })

        if ($historyQuality -eq 'Complete' -and $updateFailCount -ge 3) {
            $recentFailures = @($failureTimes | Sort-Object -Descending | Select-Object -First 10)
            $lastFailure = $recentFailures[0]
            $failEvidence = [System.Collections.Generic.List[object]]::new()
            $failEvidence.Add([PSCustomObject]@{
                    evidenceType = 'EventLog'; source = $moduleId; label = 'Update Failures'
                    value = $updateFailCount; unit = 'Count'; targetKey = 'Host'
                    observedAtUtc = $lastFailure; summary = "$updateFailCount failures in ${historyDays}d window; latest $lastFailure; query=$($historyQueryStatus.queryStatus)"; sensitivity = 'Low'
                })
            $failEvidence.Add([PSCustomObject]@{
                    evidenceType = 'EventLog'; source = $moduleId; label = 'Recent Failure Timestamps'
                    value = $recentFailures.Count; unit = 'Count'; targetKey = 'Host'
                    observedAtUtc = $lastFailure; summary = ($recentFailures -join ', '); sensitivity = 'Low'
                })
            $findings.Add([PSCustomObject]@{
                    findingId = [guid]::NewGuid().ToString(); ruleId = 'UPD.FailureCluster'
                    moduleId = $moduleId; category = 'Update'; targetKey = 'Host'
                    status = 'Finding'; severity = 'Medium'; confidence = 'High'
                    dataQuality = $historyQuality; title = "Windows Update failures: $updateFailCount in ${historyDays}d"
                    summary = "$updateFailCount Windows Update installation failure events (Event ID 20) were observed in the last $historyDays days (latest $lastFailure). These are recorded failures; possible explanations include update cache corruption, insufficient disk space, or service issues."
                    evidence = $failEvidence.ToArray()
                    possibleCauses = @('Update cache corruption', 'Insufficient disk space', 'Service issue', 'Component store damage'); likelyCause = $null
                    temporalContext = [PSCustomObject]@{ observedAtUtc = $lastFailure; windowStartUtc = $windowStartUtc; windowEndUtc = $startedAtStr; historyDays = $historyDays }
                    recommendation = 'Check disk space (D04), service state (D06), and consider running Windows Update troubleshooter.'
                    suggestedRemediationIds = @('LSDR.REM.RepairWindowsUpdateServices', 'LSDR.REM.ClearWindowsUpdateDownloadCache'); references = @()
                    extensions = [PSCustomObject]@{ assertionType = 'Direct observation'; failureCount = $updateFailCount; updateSuccessCount = $updateSuccessCount; failureTimestampsUtc = $recentFailures; queryStatus = $historyQueryStatus.queryStatus }
                })
        }

        # --- Update age ---
        if ($null -ne $lastSuccessDate) {
            $daysSinceUpdate = [int]($startedAtUtc - $lastSuccessDate.ToUniversalTime()).TotalDays
            $metrics.Add([PSCustomObject]@{
                    metricId = 'update.lastSuccess.age'; name = 'Days Since Last Update'
                    value = $daysSinceUpdate; unit = 'Days'; aggregation = 'Instant'; targetKey = 'Host'
                    dataQuality = 'Complete'; sampleStartUtc = $null; sampleEndUtc = $null
                    referenceRange = $null; sensitivity = 'Low'
                    extensions = [PSCustomObject]@{ queryStatus = $historyQueryStatus.queryStatus; lastSuccessUtc = $lastSuccessDate.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ') }
                })

            if ($daysSinceUpdate -gt 90) {
                $findings.Add([PSCustomObject]@{
                        findingId = [guid]::NewGuid().ToString(); ruleId = 'UPD.VeryOutdated'
                        moduleId = $moduleId; category = 'Update'; targetKey = 'Host'
                        status = 'Finding'; severity = 'High'; confidence = 'High'
                        dataQuality = 'Complete'; title = "No successful update in $daysSinceUpdate days"
                        summary = "The system has not successfully installed a Windows Update in $daysSinceUpdate days. The system may be missing critical security patches."
                        evidence = @([PSCustomObject]@{
                                evidenceType = 'EventLog'; source = $moduleId; label = 'Update Age'
                                value = $daysSinceUpdate; unit = 'Days'; targetKey = 'Host'
                                observedAtUtc = $startedAtStr; summary = "Last success: $($lastSuccessDate.ToString('yyyy-MM-dd'))"; sensitivity = 'Low'
                            })
                        possibleCauses = @('Update service disabled', 'Network isolation', 'Persistent failure', 'Metered connection'); likelyCause = $null
                        temporalContext = $null; recommendation = 'Investigate update failures and restore update capability.'
                        suggestedRemediationIds = @(); references = @()
                        extensions = [PSCustomObject]@{ assertionType = 'Direct observation'; queryStatus = $historyQueryStatus.queryStatus }
                    })
            }
            elseif ($daysSinceUpdate -gt 45) {
                $findings.Add([PSCustomObject]@{
                        findingId = [guid]::NewGuid().ToString(); ruleId = 'UPD.Outdated'
                        moduleId = $moduleId; category = 'Update'; targetKey = 'Host'
                        status = 'Finding'; severity = 'Medium'; confidence = 'High'
                        dataQuality = 'Complete'; title = "No successful update in $daysSinceUpdate days"
                        summary = "The system has not installed a Windows Update in $daysSinceUpdate days. Consider checking for pending updates."
                        evidence = @([PSCustomObject]@{
                                evidenceType = 'EventLog'; source = $moduleId; label = 'Update Age'
                                value = $daysSinceUpdate; unit = 'Days'; targetKey = 'Host'
                                observedAtUtc = $startedAtStr; summary = "Last success: $($lastSuccessDate.ToString('yyyy-MM-dd'))"; sensitivity = 'Low'
                            })
                        possibleCauses = @('Update pending reboot', 'Metered connection', 'Temporary failure'); likelyCause = $null
                        temporalContext = $null; recommendation = 'Check Windows Update settings and pending restarts.'
                        suggestedRemediationIds = @(); references = @()
                        extensions = [PSCustomObject]@{ assertionType = 'Direct observation'; queryStatus = $historyQueryStatus.queryStatus }
                    })
            }
        }
        else {
            $ageReason = if ($historyQuality -in @('Unavailable', 'Unsupported')) {
                "Windows Update history query $($historyQueryStatus.queryStatus); no update age can be calculated."
            }
            else {
                "No successful update event (Event ID 19) was observed in the queried ${historyDays}-day window; update age is unknown."
            }
            $metrics.Add([PSCustomObject]@{
                    metricId = 'update.lastSuccess.age'; name = 'Days Since Last Update'
                    value = 'Unknown'; unit = 'Days'; aggregation = 'Instant'; targetKey = 'Host'
                    dataQuality = 'Unavailable'; sampleStartUtc = $windowStartUtc; sampleEndUtc = $startedAtStr
                    referenceRange = $null; sensitivity = 'Low'
                    extensions = [PSCustomObject]@{ queryStatus = $historyQueryStatus.queryStatus; reason = $ageReason; historyDays = $historyDays }
                })
        }

        # --- Update cache size indicator ---
        $cachePath = "$env:SystemRoot\SoftwareDistribution\Download"
        if (Test-Path -LiteralPath $cachePath) {
            try {
                $cacheSize = (Get-ChildItem -LiteralPath $cachePath -Recurse -File -ErrorAction Stop |
                    Measure-Object -Property Length -Sum).Sum
                $cacheSizeMB = [math]::Round($cacheSize / 1MB, 1)
                $metrics.Add([PSCustomObject]@{
                        metricId = 'update.cache.size'; name = 'Update Cache Size'
                        value = $cacheSizeMB; unit = 'MB'; aggregation = 'Instant'; targetKey = 'Host'
                        dataQuality = 'Complete'; sampleStartUtc = $null; sampleEndUtc = $null
                        referenceRange = $null; sensitivity = 'Low'
                    })
            }
            catch {
                $dataQuality = 'Partial'
                $warnings.Add([PSCustomObject]@{ code = 'CacheSizeUnavailable'; message = 'Could not measure update cache.' })
                $metrics.Add([PSCustomObject]@{
                        metricId = 'update.cache.size'; name = 'Update Cache Size'
                        value = 'Unknown'; unit = 'MB'; aggregation = 'Instant'; targetKey = 'Host'
                        dataQuality = 'Unavailable'; sampleStartUtc = $null; sampleEndUtc = $null
                        referenceRange = $null; sensitivity = 'Low'
                    })
            }
        }
    }
    else {
        $metrics.Add([PSCustomObject]@{
                metricId = 'update.summaryOnly'; name = 'Update History Check'
                value = 'Skipped (summaryOnly)'; unit = 'State'; aggregation = 'State'; targetKey = 'Host'
                dataQuality = 'Unavailable'; sampleStartUtc = $null; sampleEndUtc = $null
                referenceRange = $null; sensitivity = 'Low'
                extensions = [PSCustomObject]@{ queryStatus = 'NotRequested'; reason = 'summaryOnly profile requested service and reboot state only' }
            })
    }
}
catch {
    $dataQuality = 'Partial'
    $errors.Add([PSCustomObject]@{ code = 'WindowsUpdateError'; message = $_.Exception.Message })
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
