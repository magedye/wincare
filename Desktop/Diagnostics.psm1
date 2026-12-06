#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking

function ConvertTo-WinCareScanData {
    param([object]$Scan)
    $manifest=$Scan.RunManifest
    $rows=@(
        [pscustomobject]@{Kind='Run';Name=$manifest.profile;Id=$manifest.runId;State=$manifest.status;Detail=$manifest.completedAtUtc;Evidence=$manifest}
        foreach ($module in $Scan.ModuleResults) {
            [pscustomobject]@{Kind='Module result';Name=$module.moduleId;State=$module.executionStatus;Detail=$module.dataQuality;Evidence=$module}
        }
        foreach ($item in $Scan.Findings) {
            [pscustomobject]@{Kind='Finding';Name=$item.title;State=$item.severity;Detail=$item.summary;Evidence=$item}
        }
        foreach ($item in $Scan.Metrics) {
            [pscustomobject]@{Kind='Metric';Name=$item.name;State=$item.dataQuality;Detail="$($item.value) $($item.unit)";Evidence=$item}
        }
        foreach ($item in $Scan.RecommendedActions) {
            $recName = if ($item.PSObject.Properties['remediationName'] -and $item.remediationName) { [string]$item.remediationName }
                elseif ($item.PSObject.Properties['findingTitle'] -and $item.findingTitle) { [string]$item.findingTitle }
                else { 'Review guidance' }
            $recState = if ($item.PSObject.Properties['availability'] -and $item.availability) { [string]$item.availability } else { 'Guidance' }
            $recDetail = if ($item.PSObject.Properties['blockedReason'] -and $item.blockedReason) { [string]$item.blockedReason }
                elseif ($item.PSObject.Properties['rationale'] -and $item.rationale) { [string]$item.rationale }
                elseif ($item.PSObject.Properties['findingSummary'] -and $item.findingSummary) { [string]$item.findingSummary }
                else { 'Review finding evidence before taking any manual or governed step.' }
            $recRisk = if ($item.PSObject.Properties['riskLevel'] -and $item.riskLevel) { [string]$item.riskLevel } else { 'None' }
            [pscustomobject]@{Kind='Recommendation';Name=$recName;State=$recState;Detail=$recDetail;Risk=$recRisk;Evidence=$item}
        }
    )
    [pscustomobject]@{records=$rows;scan=$Scan;status=$manifest.status}
}

function Get-WinCareRunPath {
    param([string]$Path)
    $safe=Resolve-WinCareLocalPath -Path $Path -Directory
    foreach ($name in @('run.json','findings.json','metrics.json')) {
        $null=Resolve-WinCareLocalPath -Path (Join-Path $safe $name)
    }
    return $safe
}

function Remove-WinCareEmptyRunTemp {
    param([object]$Context,[string]$ApprovedRoot)
    if ((Test-LsdrPathSafe -Path $Context.TempPath -ApprovedRoot $ApprovedRoot -MustExist) -and
        @(Get-ChildItem -LiteralPath $Context.TempPath -Force).Count -eq 0) {
        [IO.Directory]::Delete($Context.TempPath)
    }
}

function Get-WinCareConnections {
    param([string]$DataRoot,[object]$Config,[hashtable]$Options)
    $range=$Options.ContainsKey('rangeStart')
    if ($range -ne $Options.ContainsKey('rangeEnd') -or ($range -and $Options.rangeStart -gt $Options.rangeEnd)) {
        throw 'Select a valid start and end for the port range.'
    }
    $parameters=$Options.Clone()
    $parameters.Remove('Mode')
    $parameters.findAvailablePort=$range
    $parameters.includeProcessDetails=$true
    $parameters.includeOwner=$true
    $parameters.includeParentChain=$true
    $parameters.maxResults=250
    $context=Initialize-LsdrRuntime -Mode ReadOnly -Action Scan -DataPath $DataRoot -Transient
    try {
        $id='LSDR.DIAG.PortsConnections'
        $module=Invoke-LsdrModuleSet -RuntimeContext $context -ModuleIds $id -Config $Config -ModuleParameters @{$id=$parameters}
        $rows=@(
            [pscustomobject]@{Kind='Scope';Name='Connection parameters';State=$module.dataQuality;Evidence=[pscustomobject]$parameters}
            foreach ($item in $module.errors) {
                [pscustomobject]@{Kind='Error';Name=$item.code;State='Unavailable';Detail=$item.message;Evidence=$item}
            }
            foreach ($metric in $module.metrics) {
                if ($metric.metricId -eq 'network.endpoints.detail') {
                    foreach ($endpoint in @((ConvertFrom-Json -InputObject $metric.value) | Where-Object {$_})) {
                        [pscustomobject]@{Kind='Endpoint';Name="$($endpoint.protocol) $($endpoint.localAddress):$($endpoint.localPort)";State=$endpoint.state
                            Detail="$($endpoint.processName) (PID $($endpoint.owningPid))";Evidence=$endpoint}
                    }
                } elseif ($metric.metricId -ne 'network.listeners.detail') {
                    [pscustomobject]@{Kind='Metric';Name=$metric.name;State=$metric.dataQuality;Detail="$($metric.value) $($metric.unit)";Evidence=$metric}
                }
            }
            foreach ($item in $module.findings) {
                [pscustomobject]@{Kind='Finding';Name=$item.title;State=$item.severity;Detail=$item.summary;Evidence=$item}
            }
        )
        return [pscustomobject]@{records=$rows;status=$module.executionStatus}
    } finally { Remove-WinCareEmptyRunTemp -Context $context -ApprovedRoot ([IO.Path]::GetTempPath()) }
}

function Invoke-WinCareDiagnostics {
    [CmdletBinding()]
    param([object]$Proof,[string]$Route,[string]$InputValue,[string]$OtherInput,[hashtable]$Options)
    # The request owns this runspace. Share the pinned CLI dependencies within it.
    foreach ($name in @('Security','Storage','Config','Contracts','ModuleRegistry','ModuleRunner','Audit','Bootstrap','DiagnosticsEngine','Comparison')) {
        Import-Module (Join-Path $Proof.Root "Core/$name.psm1") -Scope Global -DisableNameChecking -ErrorAction Stop
    }
    $dataRoot=Join-Path (Get-WinCareLocalAppDataPath) 'WinCare/LSDR'
    if (-not (Test-LsdrPathSafe -Path $dataRoot)) { throw 'The WinCare diagnostic data folder is unsafe.' }
    $config=Get-LsdrEffectiveConfig
    if ($Route -eq 'Connections') { return (Get-WinCareConnections -DataRoot $dataRoot -Config $config -Options $Options) }
    if ($Route -eq 'DiagnosticCatalog') {
        $rows=@(
            foreach ($check in Invoke-LsdrDoctor -DataPath $dataRoot) {
                [pscustomobject]@{Kind='Environment';Name=$check.Check;State=$check.Status;Detail=$check.Detail}
            }
            foreach ($mod in (Get-LsdrModuleRegistry)) {
                $state=if ($mod.Kind -eq 'Diagnostic') {'Available'} else {'Information only'}
                [pscustomobject]@{Kind=$mod.Kind;Name=$mod.DisplayName;Id=$mod.ModuleId;State=$state;Detail=$mod.Category;RequiresAdmin=$mod.RequiresAdmin;Version=$mod.Version}
            }
            foreach ($scenario in (Get-LsdrScenarioDefinitions)) {
                [pscustomobject]@{Kind='Scenario';Name=$scenario.displayName;Id=$scenario.scenarioId;State='Available';Detail=$scenario.description;Modules=$scenario.modules}
            }
        )
        return [pscustomobject]@{records=$rows;status='Completed'}
    }
    if ($Route -in @('Diagnostics','Scenario')) {
        $scanProfile=if ($Route -eq 'Scenario') {'Standard'} else {$Options.Profile}
        $scenario=$null
        $ids=@()
        if ($Route -eq 'Scenario') {
            $scenario=[string]($InputValue.Trim())
            if ($scenario -cnotin @((Get-LsdrScenarioDefinitions) | ForEach-Object scenarioId)) { throw 'Select a scenario from Diagnostic catalog.' }
        } elseif ($scanProfile -eq 'Custom') {
            $ids=@($InputValue.Split(',') | ForEach-Object {$_.Trim()} | Where-Object {$_} | Sort-Object -Unique)
            $trusted=@((Get-LsdrModuleRegistry) | Where-Object Kind -eq Diagnostic | ForEach-Object ModuleId)
            if (-not $ids.Count -or @($ids | Where-Object {$_ -cnotin $trusted}).Count) {
                throw 'Select one or more trusted diagnostic module IDs.'
            }
        } elseif ($InputValue) { throw 'Select Custom to specify diagnostic modules.' }
        $context=Initialize-LsdrRuntime -Mode ReadOnly -Action Scan -DataPath $dataRoot
        if (-not $context.IsSupported) { throw 'The diagnostic engine does not support this Windows environment.' }
        try {
            $scan=Invoke-LsdrScan -RuntimeContext $context -Config $config -Profile $scanProfile -Scenario $scenario -CustomModuleIds $ids
            foreach ($module in $scan.ModuleResults) { Save-LsdrModuleResult -RuntimeContext $context -ModuleId $module.moduleId -Result $module }
            Save-LsdrRun -RuntimeContext $context -RunManifest $scan.RunManifest -Findings $scan.Findings -Metrics $scan.Metrics
            Write-LsdrAuditEntry -AuditPath $context.AuditPath -Action 'WinCare ReadOnly Scan' -Target Host -RiskLevel None -Result $scan.RunManifest.status -Mode ReadOnly -IsElevated $context.IsElevated -RunId $context.RunId | Out-Null
            return (ConvertTo-WinCareScanData -Scan $scan)
        } finally { Remove-WinCareEmptyRunTemp -Context $context -ApprovedRoot $dataRoot }
    }

    $runsRoot=Join-Path $dataRoot 'Runs'
    $baselineRoot=Join-Path $dataRoot 'Baselines'
    foreach ($path in @($runsRoot,$baselineRoot)) {
        if (-not (Test-LsdrPathSafe -Path $path -ApprovedRoot $dataRoot)) { throw 'The WinCare diagnostic data folder is unsafe.' }
    }
    $runs=@((Get-LsdrRunHistory -DataRoot $dataRoot) | Where-Object {
        $_.mode -eq 'ReadOnly' -and $_.contractVersion -eq '1.0' -and $_.runId -as [guid] -and
        (Test-LsdrPathSafe -Path $_.runDirectory -ApprovedRoot $runsRoot -MustExist)
    })
    $baselines=@()
    if (Test-Path -LiteralPath $baselineRoot -PathType Container) {
        $baselines=@(Get-ChildItem -LiteralPath $baselineRoot -Directory | Where-Object {
            $_.Name -match '^[A-Za-z0-9_-]{1,80}$' -and (Test-LsdrPathSafe -Path $_.FullName -ApprovedRoot $baselineRoot -MustExist)
        } | Sort-Object Name -Descending | Select-Object -First 50)
    }
    if ($Route -eq 'Runs') {
        $rows=@(
            foreach ($run in $runs) {
                [pscustomobject]@{Kind='Saved run';Name=($run.profile + ' ' + $run.completedAtUtc);Id=$run.runId;State=$run.status;Detail=$run.scenario;Evidence=$run}
            }
            foreach ($baseline in $baselines) {
                [pscustomobject]@{Kind='Baseline';Name=$baseline.Name;Id=$baseline.Name;State='Saved';Detail=$baseline.LastWriteTimeUtc.ToString('u')}
            }
        )
        return [pscustomobject]@{records=$rows;status='Completed'}
    }
    $runId=if ($Route -eq 'CompareRuns') {$OtherInput} else {$InputValue}
    $run=$runs | Where-Object runId -CEQ $runId | Select-Object -First 1
    if (-not $run) { throw 'Select an existing diagnostic run from Diagnostic run history.' }
    $current=Get-WinCareRunPath -Path $run.runDirectory
    if ($Route -eq 'Run') {
        $moduleResults=@(
            foreach ($id in @($run.selectedModules)) {
                if ($id -notmatch '^LSDR\.DIAG\.[A-Za-z0-9]+$') { throw 'Select a valid stored diagnostic run.' }
                $path=Join-Path $current "modules/$id.json"
                if (Test-Path -LiteralPath $path -PathType Leaf) { Read-LsdrJsonFile -Path (Resolve-WinCareLocalPath -Path $path) }
            }
        )
        $findings=@(Read-LsdrJsonFile -Path (Join-Path $current 'findings.json') | Where-Object {$_})
        $metrics=@(Read-LsdrJsonFile -Path (Join-Path $current 'metrics.json') | Where-Object {$_})
        $viewContext=[pscustomobject]@{Mode='ReadOnly';IsElevated=(Test-LsdrElevation)}
        $recommendations=@(Get-LsdrRecommendedActions -Findings $findings -RuntimeContext $viewContext -Config $config)
        $scan=[pscustomobject]@{RunManifest=$run;Findings=$findings;Metrics=$metrics;ModuleResults=$moduleResults;RecommendedActions=$recommendations}
        return (ConvertTo-WinCareScanData -Scan $scan)
    }
    if ($Route -eq 'Baseline') {
        if ($OtherInput -notmatch '^[A-Za-z0-9_-]{1,40}$') { throw 'Select a baseline name using 1 to 40 letters, numbers, hyphens or underscores.' }
        if ($run.status -notin @('Completed','Partial')) { throw 'Select a completed or partial run for the baseline.' }
        $name=$OtherInput+'-'+[guid]::NewGuid().ToString('N').Substring(0,12)
        $saved=Save-LsdrBaseline -RunPath $current -BaselinePath $baselineRoot -BaselineName $name
        Write-LsdrAuditEntry -AuditPath (Join-Path $dataRoot 'Audit') -Action 'WinCare Save Baseline' -Target $run.runId -RiskLevel None -Result Completed -Mode ReadOnly -IsElevated (Test-LsdrElevation) | Out-Null
        $id=[IO.Path]::GetFileName($saved)
        return [pscustomobject]@{records=@([pscustomobject]@{Kind='Baseline';Name=$id;Id=$id;State='Saved';Detail=$run.runId});status='Completed'}
    }
    $prior=$runs | Where-Object runId -CEQ $InputValue | Select-Object -First 1
    if ($prior) { $before=Get-WinCareRunPath -Path $prior.runDirectory }
    else {
        $baseline=$baselines | Where-Object Name -CEQ $InputValue | Select-Object -First 1
        if (-not $baseline) { throw 'Select an existing run or named baseline as the comparison reference.' }
        $before=Get-WinCareRunPath -Path $baseline.FullName
        $prior=Read-LsdrJsonFile -Path (Join-Path $before 'run.json')
    }
    if ($prior.hostId -ne $run.hostId -or $prior.profile -ne $run.profile -or $prior.scenario -ne $run.scenario -or
        $prior.configurationHash -ne $run.configurationHash -or $prior.trustedRegistryHash -ne $run.trustedRegistryHash -or
        (@($prior.selectedModules | Sort-Object) -join ',') -ne (@($run.selectedModules | Sort-Object) -join ',')) {
        throw 'Select runs with matching host, profile, scenario, modules and configuration.'
    }
    if ($prior.status -notin @('Completed','Partial') -or $run.status -notin @('Completed','Partial')) {
        throw 'Select completed or partial runs for comparison.'
    }
    $comparison=Compare-LsdrRun -BaselineRunPath $before -CurrentRunPath $current
    $rows=@(
        [pscustomobject]@{Kind='Comparison';Name='Diagnostic changes';Detail='Findings are grouped by rule. Review module coverage when interpreting differences.';Evidence=$comparison.summary}
        foreach ($name in @('newFindings','resolvedFindings','persistentFindings')) {
            $label=switch ($name) {'newFindings' {'New finding'} 'resolvedFindings' {'No longer observed'} 'persistentFindings' {'Recurring rule'}}
            foreach ($item in $comparison.$name) {
                [pscustomobject]@{Kind=$label;Name=$item.title;State=$item.severity;Detail=$item.summary;Evidence=$item}
            }
        }
        foreach ($metric in $comparison.metricComparisons) {
            [pscustomobject]@{Kind='Metric change';Name=$metric.name;State=$metric.status;Detail="$($metric.baselineValue) to $($metric.currentValue) $($metric.unit)";Evidence=$metric}
        }
    )
    $status=if ($prior.status -eq 'Partial' -or $run.status -eq 'Partial') {'Partial'} else {'Completed'}
    [pscustomobject]@{records=$rows;status=$status}
}

Export-ModuleMember -Function Invoke-WinCareDiagnostics
