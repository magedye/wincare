#requires -Version 5.1
<#
.SYNOPSIS
    LSDR DiagnosticsEngine - Scan orchestration and correlation.
.DESCRIPTION
    Orchestrates diagnostic scans, normalizes findings, applies the fixed
    correlation rules C001-C010, and computes run status.
#>
Set-StrictMode -Version Latest

function Invoke-LsdrScan {
    <#
    .SYNOPSIS
        Executes a full diagnostic scan with the given profile.
    .PARAMETER RuntimeContext
        The runtime context.
    .PARAMETER Config
        The effective configuration.
    .PARAMETER Profile
        Scan profile: Quick, Standard, Full, or Custom.
    .PARAMETER CustomModuleIds
        Module IDs for Custom profile.
    .PARAMETER Scenario
        Optional scenario ID.
    .PARAMETER ModuleParameterOverrides
        Trusted caller-supplied per-module parameter overrides. The CLI uses
        this only for bounded resource-investigation options such as sample
        duration and optional executable-path collection.
    .OUTPUTS
        PSCustomObject with RunManifest, Findings, Metrics, and ModuleResults.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [PSCustomObject]$RuntimeContext,

        [Parameter(Mandatory)]
        [PSCustomObject]$Config,

        [Parameter(Mandatory)]
        [ValidateSet('Quick', 'Standard', 'Full', 'Custom')]
        [string]$Profile,

        [string[]]$CustomModuleIds = @(),

        [string]$Scenario = $null,

        [hashtable]$ModuleParameterOverrides = @{},

        [scriptblock]$ProgressCallback = $null
    )

    # Resolve module list from profile
    $moduleIds = Get-LsdrProfileModules -Profile $Profile -CustomModuleIds $CustomModuleIds -Scenario $Scenario
    $moduleParameters = Get-LsdrProfileModuleParameters -Profile $Profile -Scenario $Scenario `
        -ModuleParameterOverrides $ModuleParameterOverrides

    # Hash the effective configuration and the trusted module registry for tamper evidence
    $configurationHash = Get-LsdrConfigHash -Config $Config
    $trustedRegistryHash = Get-LsdrTrustedRegistryHash

    # Create run manifest
    $runManifest = [PSCustomObject]@{
        contractVersion     = '1.0'
        runId               = $RuntimeContext.RunId
        parentRunId         = $null
        productVersion      = $RuntimeContext.ProductVersion
        hostId              = $RuntimeContext.MachineName
        startedAtUtc        = $RuntimeContext.StartedAtUtc
        completedAtUtc      = $null
        mode                = $RuntimeContext.Mode
        isElevated          = $RuntimeContext.IsElevated
        action              = 'Scan'
        profile             = $Profile
        scenario            = $Scenario
        status              = 'Running'
        selectedModules     = $moduleIds
        skippedModules      = @()
        configurationHash   = $configurationHash
        trustedRegistryHash = $trustedRegistryHash
        moduleResultReferences = @()
        summary             = $null
        reportReferences    = @()
    }

    # Execute modules serially with failure containment. @()-wrapped because a
    # single-element array returned through the pipeline unwraps to a bare
    # scalar (e.g. a one-module Custom scan) - and a scalar has no .Count.
    $moduleResults = @(Invoke-LsdrModuleSet -RuntimeContext $RuntimeContext -ModuleIds $moduleIds -Config $Config -ModuleParameters $moduleParameters -ProgressCallback $ProgressCallback)

    # Collect all findings and metrics
    $allFindings = [System.Collections.Generic.List[object]]::new()
    $allMetrics = [System.Collections.Generic.List[object]]::new()

    foreach ($result in $moduleResults) {
        if ($result.findings -and $result.findings.Count -gt 0) {
            foreach ($f in $result.findings) {
                $allFindings.Add($f)
            }
        }
        if ($result.metrics -and $result.metrics.Count -gt 0) {
            foreach ($m in $result.metrics) {
                $allMetrics.Add($m)
            }
        }
    }

    # Apply correlation rules
    $correlationFindings = @(Invoke-LsdrCorrelation -Findings $allFindings.ToArray() -Metrics $allMetrics.ToArray())
    foreach ($cf in $correlationFindings) {
        $allFindings.Add($cf)
    }

    # Compute summary
    $severityCounts = @{ Informational = 0; Low = 0; Medium = 0; High = 0; Critical = 0 }
    foreach ($f in $allFindings) {
        if ($f.status -eq 'Finding') {
            $severityCounts[$f.severity]++
        }
    }

    $highestSeverity = 'Informational'
    $severityOrder = @('Informational', 'Low', 'Medium', 'High', 'Critical')
    foreach ($sev in $severityOrder) {
        if ($severityCounts[$sev] -gt 0) { $highestSeverity = $sev }
    }

    $modulesRun = $moduleResults.Count
    $modulesFailed = @($moduleResults | Where-Object { $_.executionStatus -in @('Failed', 'TimedOut') }).Count

    $completedAtUtc = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    $runManifest.completedAtUtc = $completedAtUtc
    $runManifest.status = Get-LsdrRunStatus -ModuleResults $moduleResults

    $runManifest.summary = [PSCustomObject]@{
        totalFindings   = @($allFindings | Where-Object { $_.status -eq 'Finding' }).Count
        severityCounts  = $severityCounts
        highestSeverity = $highestSeverity
        modulesRun      = $modulesRun
        modulesFailed   = $modulesFailed
    }

    $recommendedActions = @(Get-LsdrRecommendedActions -Findings $allFindings.ToArray() -RuntimeContext $RuntimeContext -Config $Config)

    return [PSCustomObject]@{
        RunManifest       = $runManifest
        Findings          = $allFindings.ToArray()
        Metrics           = $allMetrics.ToArray()
        ModuleResults     = $moduleResults
        RecommendedActions = $recommendedActions
    }
}

function Get-LsdrRunStatus {
    <#
    .SYNOPSIS
        Computes a run's overall status from its module execution results.
    .DESCRIPTION
        A run must never be reported Completed while it contains errors: zero
        executed modules (e.g. an empty Custom module list) or every module
        failing/timing out makes the run Failed; any failure, timeout, or
        degraded (Partial) module short of that makes the run Partial. Only a
        run where every module completed cleanly is Completed. Matches the
        status enum in Schemas/run-manifest.schema.json.
    .PARAMETER ModuleResults
        Array of module execution result objects (each with an executionStatus).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [object[]]$ModuleResults = @()
    )

    $modulesRun = $ModuleResults.Count
    $modulesFailed = @($ModuleResults | Where-Object { $_.executionStatus -in @('Failed', 'TimedOut') }).Count
    $modulesDegraded = @($ModuleResults | Where-Object { $_.executionStatus -eq 'Partial' }).Count

    if ($modulesRun -eq 0 -or $modulesFailed -ge $modulesRun) {
        return 'Failed'
    }
    if ($modulesFailed -gt 0 -or $modulesDegraded -gt 0) {
        return 'Partial'
    }
    return 'Completed'
}

function Get-LsdrProfileDefinitionPath {
    <#
    .SYNOPSIS
        Returns the path to a profile definition file under Profiles/.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Quick', 'Standard', 'Full')]
        [string]$Profile
    )

    $root = Split-Path $PSScriptRoot -Parent
    return Join-Path $root "Profiles\$($Profile.ToLowerInvariant()).json"
}

function Get-LsdrProfileDefinition {
    <#
    .SYNOPSIS
        Loads and parses a profile definition from Profiles/<profile>.json.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Quick', 'Standard', 'Full')]
        [string]$Profile
    )

    $path = Get-LsdrProfileDefinitionPath -Profile $Profile
    $content = Get-Content -LiteralPath $path -Raw -Encoding UTF8
    return $content | ConvertFrom-Json
}

function Get-LsdrScenarioDefinitionPath {
    <#
    .SYNOPSIS
        Returns the path to the scenario catalog file.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $root = Split-Path $PSScriptRoot -Parent
    return Join-Path $root 'Scenarios\scenarios.json'
}

function Get-LsdrScenarioDefinitions {
    <#
    .SYNOPSIS
        Loads and parses the scenario catalog from Scenarios/scenarios.json.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param()

    $path = Get-LsdrScenarioDefinitionPath
    $content = Get-Content -LiteralPath $path -Raw -Encoding UTF8
    $data = $content | ConvertFrom-Json
    return @($data.scenarios)
}

function ConvertTo-LsdrParameterHashtable {
    <#
    .SYNOPSIS
        Converts a deserialized JSON parameters object into a hashtable.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowNull()]
        [object]$InputObject
    )

    $result = @{}
    if ($null -eq $InputObject) {
        return $result
    }

    foreach ($prop in $InputObject.PSObject.Properties) {
        $result[$prop.Name] = $prop.Value
    }

    return $result
}

function Get-LsdrProfileModules {
    <#
    .SYNOPSIS
        Resolves the module list for a given profile and optional scenario.
    .DESCRIPTION
        Scenario module lists take precedence when a scenario is specified;
        otherwise the module list is read from Profiles/<profile>.json, the
        single source of truth (never hardcoded here).
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Quick', 'Standard', 'Full', 'Custom')]
        [string]$Profile,

        [string[]]$CustomModuleIds = @(),

        [string]$Scenario = $null
    )

    # If scenario is specified, use scenario module list
    if ($Scenario) {
        $scenarioModules = @(Get-LsdrScenarioModules -ScenarioId $Scenario)
        if ($scenarioModules.Count -eq 0) {
            throw "Unknown scenario ID: '$Scenario'."
        }
        return $scenarioModules
    }

    if ($Profile -eq 'Custom') {
        return @($CustomModuleIds | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
    }

    $definition = Get-LsdrProfileDefinition -Profile $Profile
    return @($definition.modules | ForEach-Object { $_.moduleId })
}

function Get-LsdrProfileModuleParameters {
    <#
    .SYNOPSIS
        Resolves the per-module parameter overrides declared by a profile.
    .DESCRIPTION
        A scenario-driven scan borrows Standard's per-module parameters to
        keep sampling windows sensible, then applies any scenario-specific
        module parameters that narrow collection to the selected symptom.
        Trusted caller overrides are merged last. Returns a hashtable keyed
        by moduleId, each value itself a hashtable suitable for
        Invoke-LsdrModule -Parameters.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Quick', 'Standard', 'Full', 'Custom')]
        [string]$Profile,

        [string]$Scenario = $null,

        [hashtable]$ModuleParameterOverrides = @{}
    )

    $paramsByModule = @{}
    $sourceProfile = if ($Scenario) { 'Standard' } else { $Profile }

    if ($sourceProfile -ne 'Custom') {
        $definition = Get-LsdrProfileDefinition -Profile $sourceProfile
        foreach ($entry in $definition.modules) {
            $paramsByModule[$entry.moduleId] = ConvertTo-LsdrParameterHashtable -InputObject $entry.parameters
        }
    }

    if ($Scenario) {
        $scenarioDefinition = Get-LsdrScenarioDefinitions |
            Where-Object { $_.scenarioId -eq $Scenario } |
            Select-Object -First 1
        if ($null -ne $scenarioDefinition -and
            $null -ne $scenarioDefinition.PSObject.Properties['moduleParameters'] -and
            $null -ne $scenarioDefinition.moduleParameters) {
            foreach ($moduleProperty in $scenarioDefinition.moduleParameters.PSObject.Properties) {
                $moduleId = [string]$moduleProperty.Name
                if (-not $paramsByModule.ContainsKey($moduleId)) {
                    $paramsByModule[$moduleId] = @{}
                }
                $scenarioParameters = ConvertTo-LsdrParameterHashtable -InputObject $moduleProperty.Value
                foreach ($parameterName in $scenarioParameters.Keys) {
                    $paramsByModule[$moduleId][$parameterName] = $scenarioParameters[$parameterName]
                }
            }
        }
    }

    foreach ($moduleId in $ModuleParameterOverrides.Keys) {
        if (-not $paramsByModule.ContainsKey($moduleId)) {
            $paramsByModule[$moduleId] = @{}
        }
        foreach ($parameterName in $ModuleParameterOverrides[$moduleId].Keys) {
            $paramsByModule[$moduleId][$parameterName] = $ModuleParameterOverrides[$moduleId][$parameterName]
        }
    }

    return $paramsByModule
}

function Get-LsdrScenarioModules {
    <#
    .SYNOPSIS
        Returns the module list for a symptom scenario, read from Scenarios/scenarios.json.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [string]$ScenarioId
    )

    $scenarios = Get-LsdrScenarioDefinitions
    $match = $scenarios | Where-Object { $_.scenarioId -eq $ScenarioId } | Select-Object -First 1

    if ($null -eq $match) {
        return @()
    }

    return @($match.modules)
}

function Get-LsdrFindingObservedUtc {
    <#
    .SYNOPSIS
        Resolves the timestamp a finding's evidence actually happened at.
    .DESCRIPTION
        Prefers temporalContext.observedAtUtc, then falls back to the most
        recent evidence[].observedAtUtc. Returns $null when neither is
        present/parseable so callers can fail open instead of silently
        excluding findings from modules that only report live/instantaneous
        state (which is most of them).
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param(
        [Parameter(Mandatory)]
        [object]$Finding
    )

    $styles = [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal
    $candidates = [System.Collections.Generic.List[datetime]]::new()

    # Indexer access (.Properties[x]), not `.PSObject.Properties.Name
    # -contains` - the latter throws under Set-StrictMode when the object
    # has zero properties (e.g. a bare temporalContext = {}), which the
    # schema permits since temporalContext is unconstrained object|null.
    if (($null -ne $Finding.PSObject.Properties['temporalContext']) -and $null -ne $Finding.temporalContext) {
        $tc = $Finding.temporalContext
        if (($null -ne $tc.PSObject.Properties['observedAtUtc']) -and $tc.observedAtUtc) {
            $parsed = [datetime]::MinValue
            if ([datetime]::TryParse($tc.observedAtUtc, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$parsed)) {
                $candidates.Add($parsed)
            }
        }
    }

    if ($candidates.Count -eq 0 -and ($null -ne $Finding.PSObject.Properties['evidence']) -and $Finding.evidence) {
        foreach ($ev in $Finding.evidence) {
            if (($null -ne $ev.PSObject.Properties['observedAtUtc']) -and $ev.observedAtUtc) {
                $parsed = [datetime]::MinValue
                if ([datetime]::TryParse($ev.observedAtUtc, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$parsed)) {
                    $candidates.Add($parsed)
                }
            }
        }
    }

    if ($candidates.Count -eq 0) {
        return $null
    }

    return ($candidates | Measure-Object -Maximum).Maximum
}

function Test-LsdrFindingIsRecent {
    <#
    .SYNOPSIS
        Determines whether a finding's evidence is recent enough to be
        meaningfully correlated with live, in-this-scan evidence.
    .DESCRIPTION
        Findings with no resolvable timestamp fail closed (return false).
        Temporal correlation requires an explicit observation timestamp; a
        missing timestamp is not evidence of recency.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [object]$Finding,

        [Parameter(Mandatory)]
        [datetime]$ReferenceUtc,

        [Parameter(Mandatory)]
        [double]$WindowHours
    )

    $observed = Get-LsdrFindingObservedUtc -Finding $Finding
    if ($null -eq $observed) {
        return $false
    }

    return ([Math]::Abs(($ReferenceUtc - $observed).TotalHours) -le $WindowHours)
}

function Get-LsdrDataQualityRank {
    [CmdletBinding()]
    [OutputType([int])]
    param([AllowNull()][string]$DataQuality)

    switch ($DataQuality) {
        'Complete' { return 0 }
        'Partial' { return 1 }
        'Unavailable' { return 2 }
        'Unsupported' { return 3 }
        default { return 2 }
    }
}

function Get-LsdrWorstDataQuality {
    [CmdletBinding()]
    [OutputType([string])]
    param([string[]]$Values = @())

    $worst = 'Complete'
    $worstRank = 0
    foreach ($value in $Values) {
        if ([string]::IsNullOrWhiteSpace($value)) { continue }
        $rank = Get-LsdrDataQualityRank -DataQuality $value
        if ($rank -gt $worstRank) {
            $worstRank = $rank
            $worst = $value
        }
    }
    return $worst
}

function Test-LsdrCrashWindowAlignment {
    <#
    .SYNOPSIS
        Validates that a crash/hang finding's query window is explicitly
        bounded within the correlation recency window and has a timestamped
        observation inside that window.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][object]$Finding,
        [Parameter(Mandatory)][datetime]$ReferenceUtc,
        [Parameter(Mandatory)][double]$WindowHours
    )

    $styles = [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal
    $invalid = [PSCustomObject]@{ IsAligned = $false; WindowStartUtc = $null; WindowEndUtc = $null; ObservedAtUtc = $null; Reason = 'Missing or invalid temporal window.' }
    $tc = $null
    if ($null -ne $Finding.PSObject.Properties['temporalContext']) { $tc = $Finding.temporalContext }
    if ($null -eq $tc -or $null -eq $tc.PSObject.Properties['windowStartUtc'] -or $null -eq $tc.PSObject.Properties['windowEndUtc']) { return $invalid }
    if ([string]::IsNullOrWhiteSpace([string]$tc.windowStartUtc) -or [string]::IsNullOrWhiteSpace([string]$tc.windowEndUtc)) { return $invalid }

    $start = [datetime]::MinValue
    $end = [datetime]::MinValue
    if (-not [datetime]::TryParse([string]$tc.windowStartUtc, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$start)) { return $invalid }
    if (-not [datetime]::TryParse([string]$tc.windowEndUtc, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$end)) { return $invalid }
    if ($start -gt $end) { return $invalid }
    if (($end - $start).TotalHours -gt ($WindowHours + 0.05)) {
        $invalid.Reason = "Query window spans $([math]::Round(($end - $start).TotalHours, 1)) hours, exceeding the ${WindowHours}-hour correlation window."
        return $invalid
    }
    if ($end -lt $ReferenceUtc.AddHours(-$WindowHours) -or $end -gt $ReferenceUtc.AddHours(1)) {
        $invalid.Reason = 'Query window end is outside the recency window relative to the correlation reference time.'
        return $invalid
    }
    $observed = Get-LsdrFindingObservedUtc -Finding $Finding
    if ($null -eq $observed) {
        $invalid.Reason = 'Finding has no resolvable observation timestamp.'
        return $invalid
    }
    if ($observed -lt $start.AddMinutes(-1) -or $observed -gt $end.AddMinutes(1)) {
        $invalid.Reason = 'Finding observation timestamp falls outside its declared query window.'
        return $invalid
    }
    return [PSCustomObject]@{ IsAligned = $true; WindowStartUtc = $start; WindowEndUtc = $end; ObservedAtUtc = $observed; Reason = '' }
}

function Test-LsdrFindingObservedWithinWindow {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][object]$Finding,
        [Parameter(Mandatory)][datetime]$WindowStartUtc,
        [Parameter(Mandatory)][datetime]$UpperBoundUtc
    )
    $observed = Get-LsdrFindingObservedUtc -Finding $Finding
    if ($null -eq $observed) { return $false }
    return ($observed -ge $WindowStartUtc.AddMinutes(-5) -and $observed -le $UpperBoundUtc.AddMinutes(5))
}

function Get-LsdrFindingIdentityKey {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][object]$Finding)
    if (($null -ne $Finding.PSObject.Properties['findingId']) -and -not [string]::IsNullOrWhiteSpace([string]$Finding.findingId)) {
        return [string]$Finding.findingId
    }
    $rule = if ($null -ne $Finding.PSObject.Properties['ruleId']) { [string]$Finding.ruleId } else { '' }
    $target = if ($null -ne $Finding.PSObject.Properties['targetKey']) { [string]$Finding.targetKey } else { '' }
    $title = if ($null -ne $Finding.PSObject.Properties['title']) { [string]$Finding.title } else { '' }
    return "$rule|$target|$title"
}

function Test-LsdrUpdateServiceFailureFinding {
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][object]$Finding)

    if ($Finding.ruleId -eq 'SVC.CrashLoop') {
        if (($null -ne $Finding.PSObject.Properties['extensions']) -and $null -ne $Finding.extensions -and ($null -ne $Finding.extensions.PSObject.Properties['services'])) {
            foreach ($svc in @($Finding.extensions.services)) {
                if ($svc.serviceName -iin @('wuauserv', 'BITS', 'CryptSvc', 'TrustedInstaller', 'UsoSvc', 'WaaSMedicSvc')) { return $true }
            }
        }
        return ($Finding.targetKey -iin @('wuauserv', 'BITS', 'CryptSvc', 'TrustedInstaller', 'UsoSvc', 'WaaSMedicSvc'))
    }
    if ($Finding.ruleId -eq 'SVC.AutoStopped') {
        $confirmed = (($null -ne $Finding.PSObject.Properties['extensions']) -and $null -ne $Finding.extensions -and
            ($null -ne $Finding.extensions.PSObject.Properties['failureConfirmed']) -and $Finding.extensions.failureConfirmed -eq $true)
        if (-not $confirmed) { return $false }
        return ($Finding.targetKey -iin @('wuauserv', 'BITS', 'CryptSvc', 'TrustedInstaller', 'UsoSvc', 'WaaSMedicSvc'))
    }
    if ($Finding.ruleId -eq 'EVT.ServiceFailureCluster') {
        if (($null -ne $Finding.PSObject.Properties['extensions']) -and $null -ne $Finding.extensions -and ($null -ne $Finding.extensions.PSObject.Properties['services'])) {
            foreach ($svc in @($Finding.extensions.services)) {
                if ($svc.serviceName -iin @('wuauserv', 'BITS', 'CryptSvc', 'TrustedInstaller', 'UsoSvc', 'WaaSMedicSvc')) { return $true }
            }
        }
    }
    return $false
}

function Invoke-LsdrCorrelation {
    <#
    .SYNOPSIS
        Applies fixed correlation rules C001-C010 to findings and metrics.
    .DESCRIPTION
        Correlation describes co-occurrence or risk context, never confirmed
        causation. Rules require target-aware and time-aware evidence. Event
        aggregates are only treated as temporally aligned when the event query
        window itself fits within the correlation window and observation
        timestamps are present. Missing data quality is preserved into the
        resulting correlation finding, and source finding identifiers and
        timestamps are retained on evidence entries.
    .PARAMETER Findings
        Array of findings from all modules.
    .PARAMETER Metrics
        Array of metrics from all modules.
    .PARAMETER ReferenceUtc
        The "now" instant correlation is evaluated against. Defaults to the
        current UTC time; exposed as a parameter for deterministic testing.
    .PARAMETER RecentEvidenceWindowHours
        Maximum event query window eligible for time-aware crash/driver
        correlation (C007, C008). Default 72h.
    .OUTPUTS
        Array of correlation findings.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [object[]]$Findings = @(),
        [object[]]$Metrics = @(),
        [datetime]$ReferenceUtc = [System.DateTime]::MinValue,
        [double]$RecentEvidenceWindowHours = 72
    )

    if ($ReferenceUtc -eq [System.DateTime]::MinValue) {
        $ReferenceUtc = [System.DateTime]::UtcNow
    }

    $correlationFindings = [System.Collections.Generic.List[object]]::new()
    $activeFindings = @($Findings | Where-Object { $_.status -eq 'Finding' })

    $cpuFindings = @($activeFindings | Where-Object { $_.category -eq 'CPU' })
    $memoryFindings = @($activeFindings | Where-Object { $_.category -eq 'Memory' })
    $diskFindings = @($activeFindings | Where-Object { $_.category -eq 'Disk' })
    $networkFindings = @($activeFindings | Where-Object { $_.category -eq 'Network' })
    $driverFindings = @($activeFindings | Where-Object { $_.category -eq 'Driver' })
    $updateFindings = @($activeFindings | Where-Object { $_.category -eq 'Update' })
    $securityFindings = @($activeFindings | Where-Object { $_.category -eq 'Security' })
    $crashFindings = @($activeFindings | Where-Object { $_.category -eq 'EventCrash' })

    # Target-aware ProcessService slices: category alone does not imply a
    # causal link (a stopped Sporler service says nothing about a CPU spike).
    $cpuDominantProcessFindings = @($activeFindings | Where-Object { $_.category -eq 'ProcessService' -and $_.ruleId -eq 'PROC.HighCpu' })
    $confirmedServiceFailureFindings = @($activeFindings | Where-Object {
            if ($_.ruleId -eq 'SVC.CrashLoop') { return $true }
            if ($_.ruleId -eq 'EVT.ServiceFailureCluster') { return $true }
            if ($_.ruleId -eq 'SVC.AutoStopped') {
                return (($null -ne $_.PSObject.Properties['extensions']) -and $null -ne $_.extensions -and
                    ($null -ne $_.extensions.PSObject.Properties['failureConfirmed']) -and $_.extensions.failureConfirmed -eq $true)
            }
            return $false
        })

    $osDrive = if ($env:SystemDrive) { $env:SystemDrive.TrimEnd('\') } else { 'C:' }
    $diskCapacity = @($diskFindings | Where-Object { $_.ruleId -match 'Capacity|FreeSpace' })
    $osDiskCapacity = @($diskCapacity | Where-Object { [string]$_.targetKey -ieq $osDrive })
    $updateFailureFindings = @($updateFindings | Where-Object { $_.ruleId -eq 'UPD.FailureCluster' })

    # C001: CPU.ProcessSaturation - requires sampled per-process CPU utilization
    # matching the same process identity; cumulative lifetime CPU share alone is
    # not current utilization and cannot support a saturation attribution.
    if ($cpuFindings.Count -gt 0 -and $cpuDominantProcessFindings.Count -gt 0) {
        $hasKernel = @($cpuFindings | Where-Object { $_.ruleId -match 'Kernel|DPC|Interrupt' }).Count -gt 0
        if (-not $hasKernel) {
            $sampledEvidence = [System.Collections.Generic.List[object]]::new()
            $sampledExtensions = [System.Collections.Generic.List[object]]::new()
            foreach ($pf in $cpuDominantProcessFindings) {
                $processId = $null
                if (($null -ne $pf.PSObject.Properties['extensions']) -and $null -ne $pf.extensions -and
                    ($null -ne $pf.extensions.PSObject.Properties['processId'])) {
                    $processId = [int]$pf.extensions.processId
                }
                elseif ([string]$pf.targetKey -match '^(\d+)\|') {
                    $processId = [int]$Matches[1]
                }
                if ($null -eq $processId) { continue }
                $matches = @($Metrics | Where-Object {
                        if ($_.metricId -ne "cpu.process.$processId.percent") { return $false }
                        if ([string]$_.targetKey -eq [string]$pf.targetKey) { return $true }
                        if (($null -ne $_.PSObject.Properties['extensions']) -and $null -ne $_.extensions -and
                            ($null -ne $_.extensions.PSObject.Properties['processId']) -and [int]$_.extensions.processId -eq $processId) { return $true }
                        return $false
                    })
                foreach ($metric in $matches) {
                    $numericValue = 0.0
                    if (-not [double]::TryParse([string]$metric.value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$numericValue)) { continue }
                    if ($numericValue -le 0) { continue }
                    $sampleEnd = if ($null -ne $metric.PSObject.Properties['sampleEndUtc']) { $metric.sampleEndUtc } else { $null }
                    $sampleStart = if ($null -ne $metric.PSObject.Properties['sampleStartUtc']) { $metric.sampleStartUtc } else { $null }
                    $sampledEvidence.Add([PSCustomObject]@{
                            evidenceType = 'Metric'; source = 'LSDR.DIAG.CpuKernel'; label = 'Sampled Process CPU Utilization'
                            value = $numericValue; unit = [string]$metric.unit; targetKey = [string]$metric.targetKey
                            observedAtUtc = $sampleEnd
                            summary = "Sampled interval process CPU utilization: $numericValue% (metric $($metric.metricId); window $sampleStart to $sampleEnd; aggregation=$($metric.aggregation))"
                            sensitivity = 'Low'; sourceIdentifier = [string]$metric.metricId
                        })
                    $sampledExtensions.Add([PSCustomObject]@{
                            metricId = $metric.metricId; value = $numericValue; unit = $metric.unit
                            targetKey = $metric.targetKey; sampleStartUtc = $sampleStart; sampleEndUtc = $sampleEnd
                            dataQuality = $metric.dataQuality
                        })
                }
            }
            if ($sampledEvidence.Count -gt 0) {
                $sampledSummary = @($sampledEvidence | ForEach-Object { "$($_.value)$($_.unit)" } | Select-Object -Unique) -join ', '
                $correlationFindings.Add((New-LsdrCorrelationFinding `
                            -RuleId 'C001' `
                            -Title 'Host CPU pressure co-occurs with process CPU attribution' `
                            -Summary "Sustained host CPU pressure co-occurs with cumulative CPU-time attribution findings and matching sampled interval process utilization ($sampledSummary) for the same process identity. Cumulative CPU share alone does not indicate runaway behavior; this co-occurrence does not establish causation." `
                            -Severity 'Medium' `
                            -Confidence 'Medium' `
                            -SourceFindings ($cpuFindings + $cpuDominantProcessFindings) `
                            -AssertionType 'Co-occurrence' `
                            -AdditionalEvidence $sampledEvidence.ToArray() `
                            -ExtraExtensions ([PSCustomObject]@{ sampledProcessMetrics = $sampledExtensions.ToArray() })))
            }
        }
    }

    # C002: CPU.KernelDriverPressure - co-occurrence of kernel CPU time and driver events.
    $kernelCpu = @($cpuFindings | Where-Object { $_.ruleId -match 'Kernel|DPC|Interrupt' })
    if ($kernelCpu.Count -gt 0 -and $driverFindings.Count -gt 0) {
        $correlationFindings.Add((New-LsdrCorrelationFinding `
                    -RuleId 'C002' `
                    -Title 'Kernel/driver CPU pressure co-occurs with driver events' `
                    -Summary 'Elevated DPC/interrupt time co-occurs with driver or PnP events. This temporal co-occurrence suggests a driver-related contribution as a hypothesis, not a confirmed cause.' `
                    -Severity 'Medium' `
                    -Confidence 'Medium' `
                    -SourceFindings ($kernelCpu + $driverFindings) `
                    -AssertionType 'Co-occurrence'))
    }

    # C003: Memory.ProcessGrowth - requires an actual per-process memory-dominance finding.
    $memoryDominantProcessFindings = @($memoryFindings | Where-Object { $_.ruleId -eq 'MEM.ProcessDominant' })
    $otherMemoryPressureFindings = @($memoryFindings | Where-Object { $_.ruleId -ne 'MEM.ProcessDominant' })
    if ($otherMemoryPressureFindings.Count -gt 0 -and $memoryDominantProcessFindings.Count -gt 0) {
        $correlationFindings.Add((New-LsdrCorrelationFinding `
                    -RuleId 'C003' `
                    -Title 'Memory pressure co-occurs with process working-set attribution' `
                    -Summary 'Memory pressure findings co-occur with a specific process holding a large working-set share. This describes attribution context; it does not establish a leak or cause.' `
                    -Severity 'Medium' `
                    -Confidence 'Medium' `
                    -SourceFindings ($otherMemoryPressureFindings + $memoryDominantProcessFindings) `
                    -AssertionType 'Co-occurrence'))
    }

    # C004: Memory.PagingDiskAmplification - specifically disk latency.
    $diskLatencyFindings = @($diskFindings | Where-Object { $_.ruleId -match 'Latency' })
    if ($memoryFindings.Count -gt 0 -and $diskLatencyFindings.Count -gt 0) {
        $correlationFindings.Add((New-LsdrCorrelationFinding `
                    -RuleId 'C004' `
                    -Title 'Memory pressure co-occurs with disk latency' `
                    -Summary 'Memory pressure findings co-occur with disk read-latency findings. Paging amplification is a plausible hypothesis; this co-occurrence does not confirm causation.' `
                    -Severity 'Medium' `
                    -Confidence 'Medium' `
                    -SourceFindings ($memoryFindings + $diskLatencyFindings) `
                    -AssertionType 'Co-occurrence'))
    }

    # C005: Disk.CapacityUpdateImpact - requires recorded update failures and
    # capacity pressure on the OS drive. A pending reboot or low space on other
    # volumes is not evidence of an update failure.
    if ($osDiskCapacity.Count -gt 0 -and $updateFailureFindings.Count -gt 0) {
        $correlationFindings.Add((New-LsdrCorrelationFinding `
                    -RuleId 'C005' `
                    -Title 'Low OS-drive free space co-occurs with recorded Windows Update failures' `
                    -Summary "Recorded Windows Update installation failures co-occur with low free space on OS drive $osDrive. Low OS-drive free space is a known risk factor for update failures; this co-occurrence does not prove causation." `
                    -Severity 'Medium' `
                    -Confidence 'Medium' `
                    -SourceFindings ($osDiskCapacity + $updateFailureFindings) `
                    -AssertionType 'Risk factor'))
    }

    # C006: Network.LocalVsDnsVsExternal - requires at least two distinct layers.
    $connectivityNetworkFindings = @($networkFindings | Where-Object { $_.ruleId -notmatch 'WildcardListener|Port' })
    $networkLayers = @($connectivityNetworkFindings | ForEach-Object {
            switch -Regex ($_.ruleId) {
                'Gateway' { 'Gateway'; break }
                'DNS' { 'DNS'; break }
                'NoActiveAdapter' { 'Adapter'; break }
                default { $null }
            }
        } | Where-Object { $null -ne $_ } | Select-Object -Unique)
    if ($networkLayers.Count -ge 2) {
        $correlationFindings.Add((New-LsdrCorrelationFinding `
                    -RuleId 'C006' `
                    -Title 'Multiple network layer findings co-occur' `
                    -Summary 'Network findings span multiple layers (interface, DNS, external path). Review each layer independently; co-occurrence does not establish a single cause.' `
                    -Severity 'Medium' `
                    -Confidence 'Medium' `
                    -SourceFindings $connectivityNetworkFindings `
                    -AssertionType 'Co-occurrence'))
    }

    # C007: Crash.ResourceCorrelation - only when the crash query window itself
    # fits within the recency window and resource observations have timestamps
    # inside that aligned observation window.
    $alignedCrashEntries = [System.Collections.Generic.List[object]]::new()
    foreach ($cf in $crashFindings) {
        $alignment = Test-LsdrCrashWindowAlignment -Finding $cf -ReferenceUtc $ReferenceUtc -WindowHours $RecentEvidenceWindowHours
        if ($alignment.IsAligned) {
            $alignedCrashEntries.Add([PSCustomObject]@{ finding = $cf; alignment = $alignment })
        }
    }
    if ($alignedCrashEntries.Count -gt 0) {
        $resourceFindings = @($activeFindings | Where-Object { $_.category -in @('CPU', 'Memory', 'Disk') })
        $matchedCrashes = [System.Collections.Generic.List[object]]::new()
        $matchedResources = [System.Collections.Generic.List[object]]::new()
        $usedWindows = [System.Collections.Generic.List[object]]::new()
        $seenCrashIds = @{}
        $seenResourceIds = @{}
        foreach ($entry in $alignedCrashEntries) {
            $crashStart = $entry.alignment.WindowStartUtc
            $within = @($resourceFindings | Where-Object { Test-LsdrFindingObservedWithinWindow -Finding $_ -WindowStartUtc $crashStart -UpperBoundUtc $ReferenceUtc })
            if ($within.Count -gt 0) {
                if (-not $seenCrashIds.ContainsKey((Get-LsdrFindingIdentityKey -Finding $entry.finding))) {
                    $seenCrashIds[(Get-LsdrFindingIdentityKey -Finding $entry.finding)] = $true
                    $matchedCrashes.Add($entry.finding)
                }
                foreach ($rf in $within) {
                    if (-not $seenResourceIds.ContainsKey((Get-LsdrFindingIdentityKey -Finding $rf))) {
                        $seenResourceIds[(Get-LsdrFindingIdentityKey -Finding $rf)] = $true
                        $matchedResources.Add($rf)
                    }
                }
                $usedWindows.Add([PSCustomObject]@{
                        sourceFindingId = (Get-LsdrFindingIdentityKey -Finding $entry.finding)
                        windowStartUtc = $entry.alignment.WindowStartUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                        windowEndUtc = $entry.alignment.WindowEndUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                        observedAtUtc = $entry.alignment.ObservedAtUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                    })
            }
        }
        if ($matchedCrashes.Count -gt 0 -and $matchedResources.Count -gt 0) {
            $minStart = ($usedWindows | ForEach-Object { [datetime]::Parse($_.windowStartUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal) } | Measure-Object -Minimum).Minimum
            $maxEnd = ($usedWindows | ForEach-Object { [datetime]::Parse($_.windowEndUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal) } | Measure-Object -Maximum).Maximum
            $latestObserved = $ReferenceUtc
            $correlationFindings.Add((New-LsdrCorrelationFinding `
                        -RuleId 'C007' `
                        -Title 'Recent crash/hang events co-occur with resource findings' `
                        -Summary "Application crash/hang event findings and CPU, memory, or disk findings were observed within the same aligned observation window (query window no wider than $RecentEvidenceWindowHours hours). This is temporal co-occurrence, not confirmed causation." `
                        -Severity 'Medium' `
                        -Confidence 'Medium' `
                        -SourceFindings ($matchedCrashes.ToArray() + $matchedResources.ToArray()) `
                        -AssertionType 'Temporal co-occurrence' `
                        -TemporalContext ([PSCustomObject]@{
                                observedAtUtc = $latestObserved.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                                windowStartUtc = $minStart.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                                windowEndUtc = $maxEnd.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                                referenceUtc = $ReferenceUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                                maxWindowHours = $RecentEvidenceWindowHours
                                sourceWindows = $usedWindows.ToArray()
                            })))
        }
    }

    # C008: Crash.DriverCorrelation - same aligned temporal-window requirement.
    if ($alignedCrashEntries.Count -gt 0 -and $driverFindings.Count -gt 0) {
        $matchedCrashes8 = [System.Collections.Generic.List[object]]::new()
        $matchedDrivers = [System.Collections.Generic.List[object]]::new()
        $windows8 = [System.Collections.Generic.List[object]]::new()
        $seenCrash8 = @{}
        $seenDriver8 = @{}
        foreach ($entry in $alignedCrashEntries) {
            $withinDrivers = @($driverFindings | Where-Object { Test-LsdrFindingObservedWithinWindow -Finding $_ -WindowStartUtc $entry.alignment.WindowStartUtc -UpperBoundUtc $ReferenceUtc })
            if ($withinDrivers.Count -gt 0) {
                if (-not $seenCrash8.ContainsKey((Get-LsdrFindingIdentityKey -Finding $entry.finding))) {
                    $seenCrash8[(Get-LsdrFindingIdentityKey -Finding $entry.finding)] = $true
                    $matchedCrashes8.Add($entry.finding)
                }
                foreach ($df in $withinDrivers) {
                    if (-not $seenDriver8.ContainsKey((Get-LsdrFindingIdentityKey -Finding $df))) {
                        $seenDriver8[(Get-LsdrFindingIdentityKey -Finding $df)] = $true
                        $matchedDrivers.Add($df)
                    }
                }
                $windows8.Add([PSCustomObject]@{
                        sourceFindingId = (Get-LsdrFindingIdentityKey -Finding $entry.finding)
                        windowStartUtc = $entry.alignment.WindowStartUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                        windowEndUtc = $entry.alignment.WindowEndUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                        observedAtUtc = $entry.alignment.ObservedAtUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                    })
            }
        }
        if ($matchedCrashes8.Count -gt 0 -and $matchedDrivers.Count -gt 0) {
            $minStart8 = ($windows8 | ForEach-Object { [datetime]::Parse($_.windowStartUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal) } | Measure-Object -Minimum).Minimum
            $maxEnd8 = ($windows8 | ForEach-Object { [datetime]::Parse($_.windowEndUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal) } | Measure-Object -Maximum).Maximum
            $correlationFindings.Add((New-LsdrCorrelationFinding `
                        -RuleId 'C008' `
                        -Title 'Crash/restart events co-occur with driver/PnP findings' `
                        -Summary "Crash or restart findings and driver/PnP findings have observation timestamps within the same aligned window (query window no wider than $RecentEvidenceWindowHours hours). Temporal co-occurrence does not prove a driver cause." `
                        -Severity 'Medium' `
                        -Confidence 'Medium' `
                        -SourceFindings ($matchedCrashes8.ToArray() + $matchedDrivers.ToArray()) `
                        -AssertionType 'Temporal co-occurrence' `
                        -TemporalContext ([PSCustomObject]@{
                                observedAtUtc = $ReferenceUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                                windowStartUtc = $minStart8.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                                windowEndUtc = $maxEnd8.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                                referenceUtc = $ReferenceUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                                maxWindowHours = $RecentEvidenceWindowHours
                                sourceWindows = $windows8.ToArray()
                            })))
        }
    }

    # C009: Update.ServiceCacheCorrelation - requires proven update failures
    # plus OS-drive capacity pressure or confirmed failure of an update-related
    # service. Pending reboot and unrelated stopped services are not evidence.
    $relevantServiceFailures = @($confirmedServiceFailureFindings | Where-Object { Test-LsdrUpdateServiceFailureFinding -Finding $_ })
    if ($updateFailureFindings.Count -gt 0 -and ($relevantServiceFailures.Count -gt 0 -or $osDiskCapacity.Count -gt 0)) {
        $c009Sources = @($updateFailureFindings + $osDiskCapacity + $relevantServiceFailures)
        $factors = [System.Collections.Generic.List[string]]::new()
        if ($osDiskCapacity.Count -gt 0) { $factors.Add("low free space on OS drive $osDrive") }
        if ($relevantServiceFailures.Count -gt 0) { $factors.Add('confirmed failure evidence for an update-related service') }
        $correlationFindings.Add((New-LsdrCorrelationFinding `
                    -RuleId 'C009' `
                    -Title 'Update failures co-occur with OS-drive capacity or confirmed update-service failures' `
                    -Summary "Recorded Windows Update installation failures co-occur with $($factors -join ' and '). These are risk-factor and co-occurrence observations; they do not prove causation or identify which factor caused the failures." `
                    -Severity 'Medium' `
                    -Confidence 'Medium' `
                    -SourceFindings $c009Sources `
                    -AssertionType 'Risk factor'))
    }

    # C010: Security.ExposureContext - requires confirmed service failure
    # evidence, not merely an observed stopped service.
    $portFindings = @($networkFindings | Where-Object { $_.ruleId -match 'Port|Listener' })
    if ($securityFindings.Count -gt 0 -and ($portFindings.Count -gt 0 -or $confirmedServiceFailureFindings.Count -gt 0)) {
        $c010Sources = @($securityFindings + $portFindings + $confirmedServiceFailureFindings)
        $correlationFindings.Add((New-LsdrCorrelationFinding `
                    -RuleId 'C010' `
                    -Title 'Security posture gap co-occurs with active exposure evidence' `
                    -Summary 'A security posture finding co-occurs with an active listener or confirmed service failure evidence. Treat this as prioritization context rather than proof of exploitation.' `
                    -Severity 'Medium' `
                    -Confidence 'Medium' `
                    -SourceFindings $c010Sources `
                    -AssertionType 'Risk factor'))
    }

    return $correlationFindings.ToArray()
}

function New-LsdrCorrelationFinding {
    <#
    .SYNOPSIS
        Creates a correlation finding from the LSDR.CORRELATION module.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Factory function returns an in-memory finding object; no system state is changed.')]
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [string]$RuleId,

        [Parameter(Mandatory)]
        [string]$Title,

        [Parameter(Mandatory)]
        [string]$Summary,

        [Parameter(Mandatory)]
        [ValidateSet('Informational', 'Low', 'Medium', 'High', 'Critical')]
        [string]$Severity,

        [Parameter(Mandatory)]
        [ValidateSet('Low', 'Medium', 'High', 'Confirmed')]
        [string]$Confidence,

        [object[]]$SourceFindings = @(),

        [string]$DataQuality = $null,

        [string]$AssertionType = 'Co-occurrence',

        [object[]]$AdditionalEvidence = @(),

        [object]$TemporalContext = $null,

        [object]$ExtraExtensions = $null
    )

    $evidence = [System.Collections.Generic.List[object]]::new()
    $sourceFindingIds = [System.Collections.Generic.List[string]]::new()
    $sourceRuleIds = [System.Collections.Generic.List[string]]::new()
    $sourceDataQuality = [System.Collections.Generic.List[string]]::new()
    $sourceWindows = [System.Collections.Generic.List[object]]::new()
    $latestObserved = $null

    foreach ($sf in $SourceFindings) {
        if ($null -eq $sf) { continue }
        $observed = Get-LsdrFindingObservedUtc -Finding $sf
        if ($null -ne $observed -and ($null -eq $latestObserved -or $observed -gt $latestObserved)) { $latestObserved = $observed }
        if ($null -ne $sf.PSObject.Properties['findingId'] -and $sf.findingId) { $sourceFindingIds.Add([string]$sf.findingId) }
        if ($null -ne $sf.PSObject.Properties['ruleId'] -and $sf.ruleId) { $sourceRuleIds.Add([string]$sf.ruleId) }
        if ($null -ne $sf.PSObject.Properties['dataQuality'] -and $sf.dataQuality) { $sourceDataQuality.Add([string]$sf.dataQuality) }
        if (($null -ne $sf.PSObject.Properties['temporalContext']) -and $null -ne $sf.temporalContext) {
            $tc = $sf.temporalContext
            $ws = if ($null -ne $tc.PSObject.Properties['windowStartUtc']) { $tc.windowStartUtc } else { $null }
            $we = if ($null -ne $tc.PSObject.Properties['windowEndUtc']) { $tc.windowEndUtc } else { $null }
            if ($null -ne $ws -or $null -ne $we) {
                $sourceWindows.Add([PSCustomObject]@{ findingId = if ($null -ne $sf.PSObject.Properties['findingId']) { $sf.findingId } else { $null }; windowStartUtc = $ws; windowEndUtc = $we })
            }
        }
        $evidence.Add([PSCustomObject]@{
                evidenceType = 'CorrelatedFinding'
                source = $sf.moduleId
                label = $sf.title
                value = $sf.ruleId
                unit = $null
                targetKey = $sf.targetKey
                observedAtUtc = if ($null -ne $observed) { $observed.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ') } else { $null }
                summary = $sf.summary
                sensitivity = 'Low'
                sourceIdentifier = if ($null -ne $sf.PSObject.Properties['findingId']) { [string]$sf.findingId } else { $null }
            })
    }
    foreach ($extra in $AdditionalEvidence) {
        if ($null -eq $extra) { continue }
        $evidence.Add($extra)
        if ($null -ne $extra.PSObject.Properties['dataQuality'] -and $extra.dataQuality) { $sourceDataQuality.Add([string]$extra.dataQuality) }
    }

    if (-not [string]::IsNullOrWhiteSpace($DataQuality)) { $sourceDataQuality.Add($DataQuality) }
    $effectiveDataQuality = if ($sourceDataQuality.Count -gt 0) { Get-LsdrWorstDataQuality -Values $sourceDataQuality.ToArray() } else { 'Complete' }

    $effectiveTemporal = $TemporalContext
    if ($null -eq $effectiveTemporal) {
        $effectiveTemporal = [PSCustomObject]@{
            observedAtUtc = if ($null -ne $latestObserved) { $latestObserved.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ') } else { $null }
            windowStartUtc = if ($sourceWindows.Count -gt 0) { $sourceWindows[0].windowStartUtc } else { $null }
            windowEndUtc = if ($sourceWindows.Count -gt 0) { $sourceWindows[0].windowEndUtc } else { $null }
            sourceWindows = $sourceWindows.ToArray()
        }
    }

    $extensions = [ordered]@{
        assertionType = $AssertionType
        correlationRuleId = $RuleId
        sourceRuleIds = @($sourceRuleIds | Select-Object -Unique)
        sourceFindingIds = @($sourceFindingIds | Select-Object -Unique)
    }
    if ($null -ne $ExtraExtensions) {
        foreach ($prop in $ExtraExtensions.PSObject.Properties) {
            $extensions[$prop.Name] = $prop.Value
        }
    }

    return [PSCustomObject]@{
        findingId               = [guid]::NewGuid().ToString()
        ruleId                  = $RuleId
        moduleId                = 'LSDR.CORRELATION'
        category                = 'System'
        targetKey               = 'Host'
        status                  = 'Finding'
        severity                = $Severity
        confidence              = $Confidence
        dataQuality             = $effectiveDataQuality
        title                   = $Title
        summary                 = $Summary
        evidence                = $evidence.ToArray()
        possibleCauses          = @()
        likelyCause             = $null
        temporalContext         = $effectiveTemporal
        recommendation          = 'Review the listed source findings and their evidence. This correlation describes co-occurrence or risk context, not a confirmed cause.'
        suggestedRemediationIds = @()
        references              = @()
        extensions              = [PSCustomObject]$extensions
    }
}

function Get-LsdrRemediationLinkPath {
    <#
    .SYNOPSIS
        Returns the canonical path to the diagnosis-to-remediation policy.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    return [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Rules\remediation-links.json'))
}

function Get-LsdrRemediationLinkPolicy {
    <#
    .SYNOPSIS
        Loads the declarative diagnosis-to-remediation link policy.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    $policyPath = Get-LsdrRemediationLinkPath
    if (-not (Test-Path -LiteralPath $policyPath)) {
        throw "Remediation link policy was not found: $policyPath"
    }

    $content = Get-Content -LiteralPath $policyPath -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($content)) {
        throw "Remediation link policy is empty: $policyPath"
    }

    $policy = $content | ConvertFrom-Json
    if ($policy.schemaVersion -ne '1.0' -or $null -eq $policy.links -or $null -eq $policy.remediationVerification) {
        throw "Remediation link policy has an unsupported or incomplete contract: $policyPath"
    }

    return $policy
}

function Get-LsdrCurrentUserTempRoot {
    <#
    .SYNOPSIS
        Returns the canonical local current-user temp root, or null when unsafe/unavailable.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    if ([string]::IsNullOrWhiteSpace($env:TEMP)) { return $null }
    try {
        if (-not [System.IO.Path]::IsPathRooted($env:TEMP)) { return $null }
        $full = [System.IO.Path]::GetFullPath($env:TEMP)
        if ($full -match '^[\\/]{2}') { return $null }
        $driveRoot = [System.IO.Path]::GetPathRoot($full)
        if ([System.IO.DriveInfo]::new($driveRoot).DriveType -eq [System.IO.DriveType]::Network) { return $null }
        return $full
    }
    catch {
        return $null
    }
}

function Get-LsdrRecommendationFindingReference {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Factory function returns an in-memory reference object; no system state is changed.')]
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][object]$Finding)

    $evidenceSummaries = [System.Collections.Generic.List[string]]::new()
    if (($null -ne $Finding.PSObject.Properties['evidence']) -and $null -ne $Finding.evidence) {
        foreach ($ev in @($Finding.evidence | Select-Object -First 5)) {
            if ($null -eq $ev) { continue }
            if (($null -ne $ev.PSObject.Properties['summary']) -and -not [string]::IsNullOrWhiteSpace([string]$ev.summary)) {
                $evidenceSummaries.Add([string]$ev.summary)
            }
            elseif (($null -ne $ev.PSObject.Properties['label']) -and -not [string]::IsNullOrWhiteSpace([string]$ev.label)) {
                $evidenceSummaries.Add([string]$ev.label)
            }
        }
    }
    $assertionType = 'Direct observation'
    if (($null -ne $Finding.PSObject.Properties['extensions']) -and $null -ne $Finding.extensions -and
        ($null -ne $Finding.extensions.PSObject.Properties['assertionType']) -and -not [string]::IsNullOrWhiteSpace([string]$Finding.extensions.assertionType)) {
        $assertionType = [string]$Finding.extensions.assertionType
    }
    return [PSCustomObject]@{
        findingId     = if ($null -ne $Finding.PSObject.Properties['findingId']) { $Finding.findingId } else { $null }
        ruleId        = if ($null -ne $Finding.PSObject.Properties['ruleId']) { $Finding.ruleId } else { $null }
        moduleId      = if ($null -ne $Finding.PSObject.Properties['moduleId']) { $Finding.moduleId } else { $null }
        title         = if ($null -ne $Finding.PSObject.Properties['title']) { $Finding.title } else { $null }
        summary       = if ($null -ne $Finding.PSObject.Properties['summary']) { $Finding.summary } else { $null }
        targetKey     = if ($null -ne $Finding.PSObject.Properties['targetKey']) { $Finding.targetKey } else { $null }
        dataQuality   = if ($null -ne $Finding.PSObject.Properties['dataQuality']) { $Finding.dataQuality } else { $null }
        assertionType = $assertionType
        evidence      = $evidenceSummaries.ToArray()
    }
}

function Resolve-LsdrRecommendationTarget {
    <#
    .SYNOPSIS
        Resolves and validates the exact target declared by a remediation link.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [PSCustomObject]$Link,

        [Parameter(Mandatory)]
        [PSCustomObject]$Finding,

        [Parameter(Mandatory)]
        [PSCustomObject]$Config
    )

    $target = $null
    switch ($Link.targetStrategy) {
        'FindingTarget' { $target = [string]$Finding.targetKey }
        'Fixed' { $target = [string]$Link.fixedTarget }
        'CurrentUserTempRoot' {
            $tempRoot = Get-LsdrCurrentUserTempRoot
            if ($null -eq $tempRoot) {
                return [PSCustomObject]@{ IsValid = $false; Target = $null; Reason = 'The current-user temp root is unavailable or failed local-path safety checks.' }
            }
            $target = $tempRoot
        }
        'None' { $target = $null }
        default {
            return [PSCustomObject]@{
                IsValid = $false
                Target  = $null
                Reason  = "Unsupported target strategy '$($Link.targetStrategy)'."
            }
        }
    }

    switch ($Link.targetValidation) {
        'Guid' {
            $parsedGuid = [guid]::Empty
            if ([string]::IsNullOrWhiteSpace($target) -or -not [guid]::TryParse($target, [ref]$parsedGuid)) {
                return [PSCustomObject]@{
                    IsValid = $false
                    Target  = $target
                    Reason  = 'The diagnostic result does not contain an exact interface GUID. Rerun the current Network Path and DNS module before remediation.'
                }
            }
        }
        'AllowlistedService' {
            $allowedServices = @($Config.remediation.allowedServices)
            if ([string]::IsNullOrWhiteSpace($target) -or $target -notin $allowedServices) {
                return [PSCustomObject]@{
                    IsValid = $false
                    Target  = $target
                    Reason  = "The affected service is not an exact member of the configured allowlist ($($allowedServices -join ', '))."
                }
            }
        }
        'TempRootVolume' {
            $tempRoot = Get-LsdrCurrentUserTempRoot
            if ($null -eq $tempRoot) {
                return [PSCustomObject]@{ IsValid = $false; Target = $target; Reason = 'The current-user temp root is unavailable or failed local-path safety checks.' }
            }
            $tempVolume = [System.IO.Path]::GetPathRoot($tempRoot).TrimEnd('\')
            $affectedText = if ($null -ne $Finding.PSObject.Properties['targetKey']) { [string]$Finding.targetKey } else { '' }
            $affectedVolume = if ($affectedText -match '^[A-Za-z]:') { $affectedText.Substring(0, 2) } else { $null }
            $declaredCanAffect = $null
            if (($null -ne $Finding.PSObject.Properties['extensions']) -and $null -ne $Finding.extensions -and
                ($null -ne $Finding.extensions.PSObject.Properties['remediationCanAffectVolume'])) {
                $declaredCanAffect = [bool]$Finding.extensions.remediationCanAffectVolume
            }
            if ($declaredCanAffect -eq $false) {
                return [PSCustomObject]@{
                    IsValid = $false
                    Target  = $tempRoot
                    Reason  = "The affected volume '$affectedText' is not the current-user temp volume ($tempVolume). Clearing safe temp files affects only $tempRoot and cannot reclaim space on that volume."
                }
            }
            if ([string]::IsNullOrWhiteSpace($affectedVolume) -or $affectedVolume -ine $tempVolume) {
                return [PSCustomObject]@{
                    IsValid = $false
                    Target  = $tempRoot
                    Reason  = "The affected volume '$affectedText' does not match the current-user temp volume ($tempVolume). Clearing safe temp files cannot affect that volume."
                }
            }
            $target = $tempRoot
        }
        'None' {
            # No target validation is required for this fixed-scope action.
        }
        default {
            return [PSCustomObject]@{
                IsValid = $false
                Target  = $target
                Reason  = "Unsupported target validation '$($Link.targetValidation)'."
            }
        }
    }

    return [PSCustomObject]@{
        IsValid = $true
        Target  = $target
        Reason  = ''
    }
}

function Get-LsdrRecommendedActions {
    <#
    .SYNOPSIS
        Converts active findings into safe, target-aware remediation choices or guidance.
    .DESCRIPTION
        Only links declared in Rules/remediation-links.json can become
        executable recommendations. Each remediation is resolved through the
        trusted module registry and receives explicit target, evidence,
        expected benefit, prerequisites, availability, verification, and
        reversibility. Equivalent remediation recommendations are deduplicated
        while retaining every related finding reference. Findings without an
        approved applicable atomic remediation remain guidance.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [object[]]$Findings = @(),

        [Parameter(Mandatory)]
        [PSCustomObject]$RuntimeContext,

        [Parameter(Mandatory)]
        [PSCustomObject]$Config
    )

    $policy = Get-LsdrRemediationLinkPolicy
    $rawRecommendations = [System.Collections.Generic.List[object]]::new()
    $activeFindings = @($Findings | Where-Object { $_.status -eq 'Finding' })

    function Add-GuidanceRecommendation {
        param([object]$Finding, [object]$FindingReference, [object[]]$SupportingEvidence)
        $recommendationText = if (($null -ne $Finding.PSObject.Properties['recommendation']) -and -not [string]::IsNullOrWhiteSpace([string]$Finding.recommendation)) {
            [string]$Finding.recommendation
        }
        else { $null }
        if ([string]::IsNullOrWhiteSpace($recommendationText)) { return }
        $targetText = if ($null -ne $Finding.PSObject.Properties['targetKey']) { [string]$Finding.targetKey } else { $null }
        $rawRecommendations.Add([PSCustomObject]@{
                recommendationId     = "GUIDANCE.$($Finding.findingId)"
                kind                 = 'Guidance'
                priority             = 100
                findingId            = $Finding.findingId
                findingRuleId        = $Finding.ruleId
                findingTitle         = $Finding.title
                findingSummary       = $Finding.summary
                findingReferences    = @($FindingReference)
                relatedFindingIds    = @([string]$Finding.findingId)
                relatedFindingTitles = @([string]$Finding.title)
                remediationId        = $null
                remediationName      = $null
                target               = $targetText
                riskLevel            = 'None'
                requiresAdmin        = $false
                estimatedDurationSeconds = 0
                restartRequired      = 'Never'
                reversibility        = 'None'
                simulationMode       = 'Described'
                availability         = 'Guidance'
                actionMode           = 'Guidance'
                canPreview           = $false
                canExecute           = $false
                blockedReason        = ''
                rationale            = $recommendationText
                expectedBenefit      = 'Clarifies the observed condition and guides safe manual follow-up; this recommendation does not include an automated system change.'
                prerequisites        = @('Manual review of the referenced finding evidence and actual target is required before any action.')
                supportingEvidence   = $SupportingEvidence
                declaredChanges      = @()
                verification         = 'Rerun the relevant diagnostic module after taking the manual action.'
                verificationModuleIds = @($Finding.moduleId | Where-Object { $_ -ne 'LSDR.CORRELATION' })
            })
    }

    foreach ($finding in $activeFindings) {
        $links = @($policy.links | Where-Object { $_.findingRuleId -eq $finding.ruleId } | Sort-Object priority)
        $reference = Get-LsdrRecommendationFindingReference -Finding $finding
        $supportingEvidence = if ($reference.evidence.Count -gt 0) { @($reference.evidence) } else { @([string]$reference.summary) }

        if ($links.Count -eq 0) {
            Add-GuidanceRecommendation -Finding $finding -FindingReference $reference -SupportingEvidence $supportingEvidence
            continue
        }

        $emittedRemediation = $false
        foreach ($link in $links) {
            $registration = $null
            $linkPrerequisites = [System.Collections.Generic.List[string]]::new()
            if (($null -ne $link.PSObject.Properties['prerequisites']) -and $null -ne $link.prerequisites) {
                foreach ($p in @($link.prerequisites)) {
                    if (-not [string]::IsNullOrWhiteSpace([string]$p)) { $linkPrerequisites.Add([string]$p) }
                }
            }
            $expectedBenefit = if (($null -ne $link.PSObject.Properties['expectedBenefit']) -and -not [string]::IsNullOrWhiteSpace([string]$link.expectedBenefit)) {
                [string]$link.expectedBenefit
            }
            else { [string]$link.rationale }

            try {
                $registration = Get-LsdrModuleById -ModuleId $link.remediationId
            }
            catch {
                $emittedRemediation = $true
                $rawRecommendations.Add([PSCustomObject]@{
                        recommendationId     = $link.recommendationId
                        kind                 = 'Remediation'
                        priority             = [int]$link.priority
                        findingId            = $finding.findingId
                        findingRuleId        = $finding.ruleId
                        findingTitle         = $finding.title
                        findingSummary       = $finding.summary
                        findingReferences    = @($reference)
                        relatedFindingIds    = @([string]$finding.findingId)
                        relatedFindingTitles = @([string]$finding.title)
                        remediationId        = $link.remediationId
                        remediationName      = $link.remediationId
                        target               = $null
                        riskLevel            = 'Unknown'
                        requiresAdmin        = $false
                        estimatedDurationSeconds = 0
                        restartRequired      = 'Unknown'
                        reversibility        = 'Unknown'
                        simulationMode       = 'Unknown'
                        availability         = 'Unavailable'
                        actionMode           = 'Unavailable'
                        canPreview           = $false
                        canExecute           = $false
                        blockedReason        = 'The linked remediation is not present in the trusted module registry.'
                        rationale            = $link.rationale
                        expectedBenefit      = $expectedBenefit
                        prerequisites        = $linkPrerequisites.ToArray()
                        supportingEvidence   = $supportingEvidence
                        declaredChanges      = @()
                        verification         = $link.verification
                        verificationModuleIds = @($link.verificationModuleIds)
                    })
                continue
            }

            if ($registration.Kind -ne 'Remediation') {
                continue
            }

            $manifest = $registration.Manifest
            $isEnabled = ($null -eq $manifest.PSObject.Properties['enabled']) -or ($manifest.enabled -eq $true)
            $targetResult = Resolve-LsdrRecommendationTarget -Link $link -Finding $finding -Config $Config
            $omitWhenInvalid = (($null -ne $link.PSObject.Properties['omitWhenTargetInvalid']) -and $link.omitWhenTargetInvalid -eq $true)
            if (-not $targetResult.IsValid -and $omitWhenInvalid) {
                continue
            }
            $emittedRemediation = $true
            $availability = 'Available'
            $blockedReason = ''

            if (-not $isEnabled) {
                $availability = 'Unavailable'
                $blockedReason = 'This remediation is currently disabled pending isolated Windows qualification.'
            }
            elseif (-not $targetResult.IsValid) {
                $availability = 'Unavailable'
                $blockedReason = $targetResult.Reason
            }
            elseif ($RuntimeContext.Mode -eq 'ReadOnly') {
                $availability = 'PreviewOnly'
                $blockedReason = 'Switch to Operator or Developer mode after reviewing the preview to execute this action.'
            }
            elseif ($manifest.requiresAdmin -and -not $RuntimeContext.IsElevated) {
                $availability = 'RequiresElevation'
                $blockedReason = 'Administrator elevation is required at the execution boundary.'
            }

            $actionMode = if ($availability -eq 'Available') { 'Executable' }
            elseif ($availability -eq 'PreviewOnly') { 'PreviewOnly' }
            elseif ($availability -eq 'RequiresElevation') { 'Unavailable' }
            else { 'Unavailable' }

            $prerequisites = [System.Collections.Generic.List[string]]::new()
            foreach ($p in $linkPrerequisites.ToArray()) { $prerequisites.Add($p) }
            if (($null -ne $manifest.PSObject.Properties['preconditions']) -and $null -ne $manifest.preconditions) {
                foreach ($precondition in @($manifest.preconditions)) {
                    if ($null -eq $precondition) { continue }
                    $required = if ($null -ne $precondition.PSObject.Properties['required']) { [bool]$precondition.required } else { $true }
                    if ($required -and ($null -ne $precondition.PSObject.Properties['description']) -and -not [string]::IsNullOrWhiteSpace([string]$precondition.description)) {
                        $prerequisites.Add([string]$precondition.description)
                    }
                }
            }
            if ($availability -eq 'PreviewOnly') {
                $prerequisites.Add('Review the preview in ReadOnly mode, then switch to Operator or Developer mode to execute.')
            }
            elseif ($availability -eq 'RequiresElevation') {
                $prerequisites.Add('Administrator elevation is required at the execution boundary.')
            }
            elseif ($availability -eq 'Unavailable' -and -not [string]::IsNullOrWhiteSpace($blockedReason)) {
                $prerequisites.Add("Currently unavailable: $blockedReason")
            }

            $declaredChanges = @($manifest.declaredChanges | ForEach-Object { $_.description })
            $rawRecommendations.Add([PSCustomObject]@{
                    recommendationId     = $link.recommendationId
                    kind                 = 'Remediation'
                    priority             = [int]$link.priority
                    findingId            = $finding.findingId
                    findingRuleId        = $finding.ruleId
                    findingTitle         = $finding.title
                    findingSummary       = $finding.summary
                    findingReferences    = @($reference)
                    relatedFindingIds    = @([string]$finding.findingId)
                    relatedFindingTitles = @([string]$finding.title)
                    remediationId        = $manifest.remediationId
                    remediationName      = $manifest.displayName
                    target               = $targetResult.Target
                    riskLevel            = $manifest.riskLevel
                    requiresAdmin        = [bool]$manifest.requiresAdmin
                    estimatedDurationSeconds = [int]$manifest.estimatedDurationSeconds
                    restartRequired      = $manifest.requiresRestart
                    reversibility        = $manifest.reversibility
                    simulationMode       = $manifest.simulationMode
                    availability         = $availability
                    actionMode           = $actionMode
                    canPreview           = $isEnabled
                    canExecute           = ($isEnabled -and $availability -eq 'Available')
                    blockedReason        = $blockedReason
                    rationale            = $link.rationale
                    expectedBenefit      = $expectedBenefit
                    prerequisites        = @($prerequisites.ToArray() | Select-Object -Unique)
                    supportingEvidence   = $supportingEvidence
                    declaredChanges      = $declaredChanges
                    verification         = $link.verification
                    verificationModuleIds = @($link.verificationModuleIds)
                })
        }

        if (-not $emittedRemediation) {
            Add-GuidanceRecommendation -Finding $finding -FindingReference $reference -SupportingEvidence $supportingEvidence
        }
    }

    # Deduplicate equivalent remediation recommendations without losing any
    # finding reference or supporting evidence.
    $deduped = [System.Collections.Generic.List[object]]::new()
    $groupMap = @{}
    foreach ($entry in $rawRecommendations) {
        if ($entry.kind -ne 'Remediation') {
            $deduped.Add($entry)
            continue
        }
        $key = "$($entry.recommendationId)|$($entry.remediationId)|$($entry.target)|$($entry.availability)"
        if (-not $groupMap.ContainsKey($key)) {
            $groupMap[$key] = [System.Collections.Generic.List[object]]::new()
            $groupMap[$key].Add($entry)
        }
        else {
            $groupMap[$key].Add($entry)
        }
    }
    foreach ($key in @($groupMap.Keys)) {
        $group = @($groupMap[$key])
        $first = $group[0]
        if ($group.Count -gt 1) {
            $findingIds = [System.Collections.Generic.List[string]]::new()
            $titles = [System.Collections.Generic.List[string]]::new()
            $references = [System.Collections.Generic.List[object]]::new()
            $seenRefs = @{}
            $support = [System.Collections.Generic.List[string]]::new()
            $prereqs = [System.Collections.Generic.List[string]]::new()
            foreach ($item in $group) {
                if ($item.relatedFindingIds) {
                    foreach ($id in @($item.relatedFindingIds)) {
                        if (-not [string]::IsNullOrWhiteSpace([string]$id) -and -not $findingIds.Contains([string]$id)) { $findingIds.Add([string]$id) }
                    }
                }
                if ($item.relatedFindingTitles) {
                    foreach ($title in @($item.relatedFindingTitles)) {
                        if (-not [string]::IsNullOrWhiteSpace([string]$title) -and -not $titles.Contains([string]$title)) { $titles.Add([string]$title) }
                    }
                }
                if ($item.findingReferences) {
                    foreach ($ref in @($item.findingReferences)) {
                        $refKey = if ($null -ne $ref -and $null -ne $ref.PSObject.Properties['findingId']) { [string]$ref.findingId } else { [guid]::NewGuid().ToString() }
                        if (-not $seenRefs.ContainsKey($refKey)) {
                            $seenRefs[$refKey] = $true
                            $references.Add($ref)
                        }
                    }
                }
                if ($item.supportingEvidence) {
                    foreach ($ev in @($item.supportingEvidence)) {
                        if (-not [string]::IsNullOrWhiteSpace([string]$ev) -and -not $support.Contains([string]$ev)) { $support.Add([string]$ev) }
                    }
                }
                if ($item.prerequisites) {
                    foreach ($pre in @($item.prerequisites)) {
                        if (-not [string]::IsNullOrWhiteSpace([string]$pre) -and -not $prereqs.Contains([string]$pre)) { $prereqs.Add([string]$pre) }
                    }
                }
            }
            $first.relatedFindingIds = $findingIds.ToArray()
            $first.relatedFindingTitles = $titles.ToArray()
            $first.findingReferences = $references.ToArray()
            $first.supportingEvidence = $support.ToArray()
            $first.prerequisites = $prereqs.ToArray()
        }
        $deduped.Add($first)
    }

    return @($deduped | Sort-Object priority, findingTitle, recommendationId)
}

function Get-LsdrRemediationVerificationModuleIds {
    <#
    .SYNOPSIS
        Returns the diagnostic modules used for post-remediation verification.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [string]$RemediationId
    )

    $policy = Get-LsdrRemediationLinkPolicy
    $moduleIds = @($policy.remediationVerification |
        Where-Object { $_.remediationId -eq $RemediationId } |
        ForEach-Object { $_.moduleIds } |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        Select-Object -Unique)

    return @($moduleIds | Select-Object -Unique)
}

Export-ModuleMember -Function @(
    'Invoke-LsdrScan'
    'Get-LsdrRunStatus'
    'Get-LsdrProfileDefinitionPath'
    'Get-LsdrProfileDefinition'
    'Get-LsdrScenarioDefinitionPath'
    'Get-LsdrScenarioDefinitions'
    'ConvertTo-LsdrParameterHashtable'
    'Get-LsdrProfileModules'
    'Get-LsdrProfileModuleParameters'
    'Get-LsdrScenarioModules'
    'Get-LsdrFindingObservedUtc'
    'Test-LsdrFindingIsRecent'
    'Invoke-LsdrCorrelation'
    'Get-LsdrRemediationLinkPath'
    'Get-LsdrRemediationLinkPolicy'
    'Resolve-LsdrRecommendationTarget'
    'Get-LsdrRecommendedActions'
    'Get-LsdrRemediationVerificationModuleIds'
)
