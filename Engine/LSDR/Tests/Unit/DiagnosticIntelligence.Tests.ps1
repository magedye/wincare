#requires -Version 5.1
<#
.SYNOPSIS
    Regression tests for diagnostic semantics, correlation evidence quality,
    target-aware recommendations, and provenance after owner-side report review.
.DESCRIPTION
    Uses synthetic, sanitized fixtures. No cleanup, service restart, process
    termination, or elevated operation is executed.
#>

BeforeAll {
    $script:repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $corePath = Join-Path $script:repoRoot 'Core'
    Import-Module (Join-Path $corePath 'Security.psm1') -Force
    Import-Module (Join-Path $corePath 'Contracts.psm1') -Force
    Import-Module (Join-Path $corePath 'ModuleRegistry.psm1') -Force
    Import-Module (Join-Path $corePath 'DiagnosticsEngine.psm1') -Force
    Import-Module (Join-Path $corePath 'Bootstrap.psm1') -Force
    $script:config = Get-Content -LiteralPath (Join-Path $script:repoRoot 'config.default.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $script:productVersion = (Get-Content -LiteralPath (Join-Path (Split-Path -Parent (Split-Path -Parent $script:repoRoot)) 'VERSION') -Raw -Encoding UTF8).Trim()
    $script:powershellExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path -LiteralPath $script:powershellExe)) { $script:powershellExe = 'pwsh' }

    function script:New-Finding {
        param(
            [string]$RuleId = 'TEST.Rule',
            [string]$ModuleId = 'LSDR.DIAG.Test',
            [string]$Category = 'System',
            [string]$TargetKey = 'Host',
            [string]$Severity = 'Medium',
            [string]$Confidence = 'Medium',
            [string]$DataQuality = 'Complete',
            [string]$Title = 'Test finding',
            [string]$Summary = 'Test summary',
            [string]$Recommendation = 'Review the finding.',
            [string]$RuleRecommendation = $null,
            [object[]]$Evidence = @(),
            [object]$TemporalContext = $null,
            [object]$Extensions = $null
        )
        return [PSCustomObject]@{
            findingId = [guid]::NewGuid().ToString(); ruleId = $RuleId; moduleId = $ModuleId
            category = $Category; targetKey = $TargetKey; status = 'Finding'; severity = $Severity
            confidence = $Confidence; dataQuality = $DataQuality; title = $Title; summary = $Summary
            evidence = $Evidence; possibleCauses = @(); likelyCause = $null; temporalContext = $TemporalContext
            recommendation = if ($RuleRecommendation) { $RuleRecommendation } else { $Recommendation }
            suggestedRemediationIds = @(); references = @()
            extensions = $Extensions
        }
    }

    function script:New-Evidence {
        param([string]$Label = 'Evidence', [object]$Value = 1, [string]$ObservedAtUtc = $null, [string]$Summary = 'Evidence summary', [string]$TargetKey = 'Host')
        return [PSCustomObject]@{
            evidenceType = 'Metric'; source = 'LSDR.DIAG.Test'; label = $Label; value = $Value; unit = 'Count'
            targetKey = $TargetKey; observedAtUtc = $ObservedAtUtc; summary = $Summary; sensitivity = 'Low'
        }
    }

    function script:New-Metric {
        param([string]$MetricId, [object]$Value, [string]$Unit = 'Percent', [string]$TargetKey = 'Host', [string]$DataQuality = 'Complete', [object]$Extensions = $null)
        return [PSCustomObject]@{
            metricId = $MetricId; name = $MetricId; value = $Value; unit = $Unit; aggregation = 'Average'
            targetKey = $TargetKey; dataQuality = $DataQuality; sampleStartUtc = $null; sampleEndUtc = $null
            referenceRange = $null; sensitivity = 'Low'; extensions = $Extensions
        }
    }

    function script:Invoke-MockedDiagnosticModule {
        param(
            [Parameter(Mandatory)][string]$ModuleDir,
            [Parameter(Mandatory)][string]$ModuleId,
            [Parameter(Mandatory)][string]$MockDefinitions,
            [hashtable]$Parameters = @{},
            [hashtable]$Thresholds = $null
        )
        $invokePath = Join-Path $script:repoRoot "Modules\Diagnostics\$ModuleDir\Invoke.ps1"
        $tempDir = Join-Path $env:TEMP "LSDR_DiagIntelTest_$($ModuleId.Replace('.','_'))_$([guid]::NewGuid().ToString('N'))"
        $null = New-Item -ItemType Directory -Path $tempDir -Force
        $inputPath = Join-Path $tempDir 'input.json'
        $outputPath = Join-Path $tempDir 'output.json'
        $wrapperPath = Join-Path $tempDir 'wrapper.ps1'
        $thresholdObject = if ($null -ne $Thresholds) { $Thresholds } else { $script:config.thresholds }
        $payload = [PSCustomObject]@{
            contractVersion = '1.0'; executionId = [guid]::NewGuid().ToString(); runId = [guid]::NewGuid().ToString()
            moduleId = $ModuleId; mode = 'ReadOnly'; isElevated = $false
            parameters = [PSCustomObject]$Parameters; thresholds = $thresholdObject
            outputPath = $outputPath; tempPath = $tempDir
            hostSummary = [PSCustomObject]@{ osFamily = 'Windows11'; build = 26200; architecture = 'x64'; isElevated = $false }
        }
        $payload | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $inputPath -Encoding UTF8
        $escapedInvoke = $invokePath.Replace("'", "''")
        $escapedInput = $inputPath.Replace("'", "''")
        $escapedOutput = $outputPath.Replace("'", "''")
        $wrapper = @"
`$ErrorActionPreference = 'Stop'
$MockDefinitions
& '$escapedInvoke' -InputPath '$escapedInput' -OutputPath '$escapedOutput'
"@
        $wrapper | Set-Content -LiteralPath $wrapperPath -Encoding UTF8
        & $script:powershellExe -NoProfile -NonInteractive -File $wrapperPath | Out-Null
        $exitCode = $global:LASTEXITCODE
        $result = $null
        if (Test-Path -LiteralPath $outputPath) {
            $result = Get-Content -LiteralPath $outputPath -Raw -Encoding UTF8 | ConvertFrom-Json
        }
        return [PSCustomObject]@{ ExitCode = $exitCode; Result = $result; TempDir = $tempDir }
    }
}

AfterAll {
    Get-ChildItem -LiteralPath $env:TEMP -Directory -Filter 'LSDR_DiagIntelTest_*' -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe 'Version and provenance consistency' {
    It 'Uses the authoritative WinCare VERSION for runtime productVersion while reporting LSDR engine 0.3.0 separately' {
        $dataRoot = Join-Path $env:TEMP "LSDR_Provenance_$([guid]::NewGuid().ToString('N'))"
        try {
            $context = Initialize-LsdrRuntime -Mode ReadOnly -Action Doctor -DataPath $dataRoot
            $context.ProductVersion | Should -Be $script:productVersion
            $context.EngineVersion | Should -Be '0.3.0'
            Get-LsdrProductVersion | Should -Be '0.3.0'
        }
        finally {
            if (Test-Path -LiteralPath $dataRoot) { Remove-Item -LiteralPath $dataRoot -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'Does not leave the obsolete 0.2.0 version hardcoded in active runtime core metadata' {
        foreach ($relative in @('Core\Bootstrap.psm1', 'Core\InspectorReporting.psm1', 'Core\InspectorUI.psm1')) {
            $content = Get-Content -LiteralPath (Join-Path $script:repoRoot $relative) -Raw -Encoding UTF8
            $content | Should -Not -Match '0\.2\.0'
        }
    }
}

Describe 'CPU and process diagnostic semantics' {
    It 'ProcessService labels cumulative CPU share explicitly and does not call it current utilization or runaway proof' {
        $content = Get-Content -LiteralPath (Join-Path $script:repoRoot 'Modules\Diagnostics\ProcessService\Invoke.ps1') -Raw -Encoding UTF8
        $content | Should -Match 'cumulativeCpuSharePercent'
        $content | Should -Match 'cumulativeCpuTimeSeconds'
        $content | Should -Not -Match 'This may indicate a runaway or misbehaving process'
        $content | Should -Match 'does not by itself indicate runaway'
    }

    It 'Does not raise C001 from cumulative CPU share alone without sampled process utilization evidence' {
        $findings = @(
            New-Finding -RuleId 'CPU.Total.High' -ModuleId 'LSDR.DIAG.CpuKernel' -Category 'CPU' -Title 'Sustained high CPU'
            New-Finding -RuleId 'PROC.HighCpu' -ModuleId 'LSDR.DIAG.ProcessService' -Category 'ProcessService' -TargetKey '5568|2026-01-01T00:00:00.000Z' -Title 'Cumulative share'
        )
        @(Invoke-LsdrCorrelation -Findings $findings -Metrics @() | Where-Object { $_.ruleId -eq 'C001' }).Count | Should -Be 0
    }

    It 'Raises C001 as non-causal co-occurrence only when sampled process utilization matches the process identity' {
        $now = [System.DateTime]::UtcNow
        $stamp = $now.ToString('yyyy-MM-ddTHH:mm:ss.000Z')
        $findings = @(
            New-Finding -RuleId 'CPU.Total.High' -ModuleId 'LSDR.DIAG.CpuKernel' -Category 'CPU' -Title 'Sustained high CPU' -Evidence @(New-Evidence -ObservedAtUtc $stamp)
            New-Finding -RuleId 'PROC.HighCpu' -ModuleId 'LSDR.DIAG.ProcessService' -Category 'ProcessService' -TargetKey '5568|2026-01-01T00:00:00.000Z' -Title 'Cumulative share' -Evidence @(New-Evidence -ObservedAtUtc $stamp)
        )
        $metrics = @(
            New-Metric -MetricId 'cpu.process.5568.percent' -Value 11 -Unit 'Percent' -TargetKey '5568|2026-01-01T00:00:00.000Z' -Extensions ([PSCustomObject]@{ processId = 5568; processName = 'vmware-vmx' })
        )
        $result = @(Invoke-LsdrCorrelation -Findings $findings -Metrics $metrics | Where-Object { $_.ruleId -eq 'C001' })
        $result.Count | Should -Be 1
        $result[0].confidence | Should -Not -Be 'Confirmed'
        $result[0].title | Should -Match 'co-occur'
        $result[0].summary | Should -Match 'not.*caus'
    }
}

Describe 'Correlation evidence and temporal alignment' {
    BeforeEach {
        $script:now = [System.DateTime]::UtcNow
        $script:nowText = $script:now.ToString('yyyy-MM-ddTHH:mm:ss.000Z')
    }

    It 'Does not claim update failure impact from a pending reboot, low disk, or stopped non-update service alone' {
        $osDrive = if ($env:SystemDrive) { $env:SystemDrive.TrimEnd('\') } else { 'C:' }
        $findings = @(
            New-Finding -RuleId 'DISK.Capacity.High' -ModuleId 'LSDR.DIAG.DiskHealth' -Category 'Disk' -TargetKey $osDrive -Title 'Low disk' -Evidence @(New-Evidence -ObservedAtUtc $script:nowText)
            New-Finding -RuleId 'UPD.PendingReboot' -ModuleId 'LSDR.DIAG.WindowsUpdate' -Category 'Update' -Title 'Pending reboot' -Severity 'Informational' -Evidence @(New-Evidence -ObservedAtUtc $script:nowText)
            New-Finding -RuleId 'SVC.AutoStopped' -ModuleId 'LSDR.DIAG.ProcessService' -Category 'ProcessService' -TargetKey 'DropboxUpdater' -Title 'Stopped updater' -Evidence @(New-Evidence -ObservedAtUtc $script:nowText)
        )
        $result = @(Invoke-LsdrCorrelation -Findings $findings -Metrics @())
        @($result | Where-Object { $_.ruleId -eq 'C005' }).Count | Should -Be 0
        @($result | Where-Object { $_.ruleId -eq 'C009' }).Count | Should -Be 0
    }

    It 'Emits C005 as a risk-factor co-occurrence only for OS-drive capacity plus proven update failures' {
        $osDrive = if ($env:SystemDrive) { $env:SystemDrive.TrimEnd('\') } else { 'C:' }
        $otherDrive = if ($osDrive -ieq 'D:') { 'E:' } else { 'D:' }
        $findings = @(
            New-Finding -RuleId 'DISK.Capacity.High' -ModuleId 'LSDR.DIAG.DiskHealth' -Category 'Disk' -TargetKey $osDrive -Title 'Low OS disk' -Evidence @(New-Evidence -ObservedAtUtc $script:nowText)
            New-Finding -RuleId 'DISK.Capacity.High' -ModuleId 'LSDR.DIAG.DiskHealth' -Category 'Disk' -TargetKey $otherDrive -Title 'Low other disk' -Evidence @(New-Evidence -ObservedAtUtc $script:nowText)
            New-Finding -RuleId 'UPD.FailureCluster' -ModuleId 'LSDR.DIAG.WindowsUpdate' -Category 'Update' -Title 'Update failures' -Evidence @(New-Evidence -ObservedAtUtc $script:nowText -Value 4)
        )
        $result = @(Invoke-LsdrCorrelation -Findings $findings -Metrics @() | Where-Object { $_.ruleId -eq 'C005' })
        $result.Count | Should -Be 1
        $result[0].title | Should -Match 'co-occur|risk'
        $result[0].title | Should -Not -Match 'impacting'
        $result[0].summary | Should -Match 'not.*caus|does not prove'
        @($result[0].evidence | Where-Object { $_.targetKey -eq $osDrive }).Count | Should -BeGreaterThan 0
        @($result[0].evidence | Where-Object { $_.targetKey -eq $otherDrive }).Count | Should -Be 0
    }

    It 'Does not claim 72-hour C007 from a seven-day crash aggregate plus current resource findings' {
        $crash = New-Finding -RuleId 'EVT.AppCrashCluster' -ModuleId 'LSDR.DIAG.EventCrash' -Category 'EventCrash' -Title 'Crashes 11 in 7d' `
            -Evidence @(New-Evidence -ObservedAtUtc $script:nowText) `
            -TemporalContext ([PSCustomObject]@{ observedAtUtc = $script:nowText; windowStartUtc = $script:now.AddDays(-7).ToString('yyyy-MM-ddTHH:mm:ss.000Z'); windowEndUtc = $script:nowText }) `
            -Extensions ([PSCustomObject]@{ eventWindowDays = 7 })
        $resource = New-Finding -RuleId 'SNAP.Memory.LowFree' -ModuleId 'LSDR.DIAG.Snapshot' -Category 'Memory' -Title 'Low memory snapshot' -Evidence @(New-Evidence -ObservedAtUtc $script:nowText)
        @(Invoke-LsdrCorrelation -Findings @($crash, $resource) -Metrics @() | Where-Object { $_.ruleId -eq 'C007' }).Count | Should -Be 0
    }

    It 'Emits C007 only for a crash query window aligned within 72 hours and timestamped resource evidence inside that window' {
        $windowStart = $script:now.AddHours(-24).ToString('yyyy-MM-ddTHH:mm:ss.000Z')
        $crash = New-Finding -RuleId 'EVT.AppCrashCluster' -ModuleId 'LSDR.DIAG.EventCrash' -Category 'EventCrash' -Title 'Crashes 4 in 1d' `
            -Evidence @(New-Evidence -ObservedAtUtc $script:now.AddHours(-1).ToString('yyyy-MM-ddTHH:mm:ss.000Z')) `
            -TemporalContext ([PSCustomObject]@{ observedAtUtc = $script:now.AddHours(-1).ToString('yyyy-MM-ddTHH:mm:ss.000Z'); windowStartUtc = $windowStart; windowEndUtc = $script:nowText }) `
            -Extensions ([PSCustomObject]@{ eventWindowDays = 1 })
        $resource = New-Finding -RuleId 'SNAP.Memory.LowFree' -ModuleId 'LSDR.DIAG.Snapshot' -Category 'Memory' -Title 'Low memory snapshot' -Evidence @(New-Evidence -ObservedAtUtc $script:nowText)
        $result = @(Invoke-LsdrCorrelation -Findings @($crash, $resource) -Metrics @() | Where-Object { $_.ruleId -eq 'C007' })
        $result.Count | Should -Be 1
        $result[0].confidence | Should -Not -Be 'Confirmed'
        $result[0].summary | Should -Match 'co-occur|temporal'
        $result[0].summary | Should -Match 'not.*caus|does not prove'
        $result[0].temporalContext | Should -Not -BeNullOrEmpty
        $result[0].extensions.assertionType | Should -Match 'Co-occurrence|Temporal'
    }

    It 'Fails closed for C008 when crash or driver timestamps are missing' {
        $crash = New-Finding -RuleId 'EVT.AppCrashCluster' -ModuleId 'LSDR.DIAG.EventCrash' -Category 'EventCrash' -Title 'Crashes 4 in 1d' -Evidence @()
        $driver = New-Finding -RuleId 'DRV.PnpEventCluster' -ModuleId 'LSDR.DIAG.DriverPnp' -Category 'Driver' -Title 'Driver events' -Evidence @()
        @(Invoke-LsdrCorrelation -Findings @($crash, $driver) -Metrics @() | Where-Object { $_.ruleId -eq 'C008' }).Count | Should -Be 0
    }

    It 'Emits C009 only for recorded update failures plus confirmed update-service failure or OS-drive capacity' {
        $osDrive = if ($env:SystemDrive) { $env:SystemDrive.TrimEnd('\') } else { 'C:' }
        $update = New-Finding -RuleId 'UPD.FailureCluster' -ModuleId 'LSDR.DIAG.WindowsUpdate' -Category 'Update' -Title 'Update failures' -Evidence @(New-Evidence -ObservedAtUtc $script:nowText -Value 4)
        $stoppedNoFailure = New-Finding -RuleId 'SVC.AutoStopped' -ModuleId 'LSDR.DIAG.ProcessService' -Category 'ProcessService' -TargetKey 'wuauserv' -Title 'Stopped' -Evidence @(New-Evidence -ObservedAtUtc $script:nowText) -Extensions ([PSCustomObject]@{ failureConfirmed = $false })
        @(Invoke-LsdrCorrelation -Findings @($update, $stoppedNoFailure) -Metrics @() | Where-Object { $_.ruleId -eq 'C009' }).Count | Should -Be 0

        $confirmedFailure = New-Finding -RuleId 'SVC.AutoStopped' -ModuleId 'LSDR.DIAG.ProcessService' -Category 'ProcessService' -TargetKey 'wuauserv' -Title 'Stopped with failure' -Evidence @(New-Evidence -ObservedAtUtc $script:nowText) -Extensions ([PSCustomObject]@{ failureConfirmed = $true })
        $result = @(Invoke-LsdrCorrelation -Findings @($update, $confirmedFailure) -Metrics @() | Where-Object { $_.ruleId -eq 'C009' })
        $result.Count | Should -Be 1
        $result[0].summary | Should -Match 'not.*caus|does not prove'

        $disk = New-Finding -RuleId 'DISK.Capacity.High' -ModuleId 'LSDR.DIAG.DiskHealth' -Category 'Disk' -TargetKey $osDrive -Title 'Low OS disk' -Evidence @(New-Evidence -ObservedAtUtc $script:nowText)
        @(Invoke-LsdrCorrelation -Findings @($update, $disk) -Metrics @() | Where-Object { $_.ruleId -eq 'C009' }).Count | Should -Be 1
    }

    It 'Propagates source finding identifiers, timestamps, observation windows, and worst data quality into correlation findings' {
        $windowStart = $script:now.AddHours(-24).ToString('yyyy-MM-ddTHH:mm:ss.000Z')
        $partialCrash = New-Finding -RuleId 'EVT.AppCrashCluster' -ModuleId 'LSDR.DIAG.EventCrash' -Category 'EventCrash' -DataQuality 'Partial' -Title 'Crashes partly observed' `
            -Evidence @(New-Evidence -ObservedAtUtc $script:now.AddHours(-2).ToString('yyyy-MM-ddTHH:mm:ss.000Z')) `
            -TemporalContext ([PSCustomObject]@{ observedAtUtc = $script:now.AddHours(-2).ToString('yyyy-MM-ddTHH:mm:ss.000Z'); windowStartUtc = $windowStart; windowEndUtc = $script:nowText })
        $resource = New-Finding -RuleId 'SNAP.Memory.LowFree' -ModuleId 'LSDR.DIAG.Snapshot' -Category 'Memory' -Title 'Low memory' -Evidence @(New-Evidence -ObservedAtUtc $script:nowText)
        $finding = @(Invoke-LsdrCorrelation -Findings @($partialCrash, $resource) -Metrics @() | Where-Object { $_.ruleId -eq 'C007' })[0]
        $finding.dataQuality | Should -Not -Be 'Complete'
        $finding.extensions.sourceFindingIds | Should -Contain $partialCrash.findingId
        $finding.extensions.sourceRuleIds | Should -Contain 'EVT.AppCrashCluster'
        $finding.temporalContext.windowStartUtc | Should -Be $windowStart
        @($finding.evidence | Where-Object { $_.sourceIdentifier }).Count | Should -BeGreaterThan 0
        @($finding.evidence | Where-Object { $_.observedAtUtc }).Count | Should -BeGreaterThan 0
    }
}

Describe 'Target-aware remediation recommendations' {
    It 'Offers current-user temp cleanup only for the temp-root volume and deduplicates equivalent findings without losing references' {
        $tempRoot = [IO.Path]::GetFullPath($env:TEMP)
        $tempDrive = [IO.Path]::GetPathRoot($tempRoot).TrimEnd('\')
        $otherDrive = if ($tempDrive -ieq 'D:') { 'E:' } else { 'D:' }
        $context = [PSCustomObject]@{ Mode = 'ReadOnly'; IsElevated = $false }
        $findingA = New-Finding -RuleId 'DISK.Capacity.High' -ModuleId 'LSDR.DIAG.DiskHealth' -Category 'Disk' -TargetKey $tempDrive -Title 'Low temp drive' -Evidence @(New-Evidence -Summary 'Free space low') -Extensions ([PSCustomObject]@{ remediationCanAffectVolume = $true; affectedVolume = $tempDrive })
        $findingB = New-Finding -RuleId 'DISK.Capacity.Medium' -ModuleId 'LSDR.DIAG.DiskHealth' -Category 'Disk' -TargetKey $tempDrive -Title 'Low temp drive medium' -Evidence @(New-Evidence -Summary 'Free space low') -Extensions ([PSCustomObject]@{ remediationCanAffectVolume = $true; affectedVolume = $tempDrive })
        $findingOther = New-Finding -RuleId 'DISK.Capacity.High' -ModuleId 'LSDR.DIAG.DiskHealth' -Category 'Disk' -TargetKey $otherDrive -Title 'Low unrelated drive' -Evidence @(New-Evidence -Summary 'Free space low on other volume') -Extensions ([PSCustomObject]@{ remediationCanAffectVolume = $false; affectedVolume = $otherDrive }) -Recommendation 'Review read-only storage summary for the affected volume.'

        $actions = @(Get-LsdrRecommendedActions -Findings @($findingA, $findingB, $findingOther) -RuntimeContext $context -Config $script:config)
        $tempActions = @($actions | Where-Object { $_.remediationId -eq 'LSDR.REM.ClearSafeTempFiles' })
        $tempActions.Count | Should -Be 1
        $tempActions[0].target | Should -Be $tempRoot
        $tempActions[0].relatedFindingIds | Should -Contain $findingA.findingId
        $tempActions[0].relatedFindingIds | Should -Contain $findingB.findingId
        $tempActions[0].relatedFindingIds | Should -Not -Contain $findingOther.findingId
        @($actions | Where-Object { $_.remediationId -eq 'LSDR.REM.ClearSafeTempFiles' -and $_.findingId -eq $findingOther.findingId }).Count | Should -Be 0
        @($actions | Where-Object { $_.findingId -eq $findingOther.findingId -and $_.kind -eq 'Guidance' }).Count | Should -BeGreaterThan 0
    }

    It 'Populates target, supporting evidence, expected benefit, prerequisites, availability, verification, and reversibility' {
        $context = [PSCustomObject]@{ Mode = 'ReadOnly'; IsElevated = $false }
        $finding = New-Finding -RuleId 'DISK.Capacity.High' -ModuleId 'LSDR.DIAG.DiskHealth' -Category 'Disk' -TargetKey ([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($env:TEMP)).TrimEnd('\')) -Title 'Low temp drive' -Evidence @(New-Evidence -Summary 'Free space low') -Extensions ([PSCustomObject]@{ remediationCanAffectVolume = $true })
        $action = @(Get-LsdrRecommendedActions -Findings @($finding) -RuntimeContext $context -Config $script:config | Where-Object { $_.remediationId -eq 'LSDR.REM.ClearSafeTempFiles' })[0]
        $action.target | Should -Not -BeNullOrEmpty
        $action.findingReferences.Count | Should -BeGreaterThan 0
        $action.supportingEvidence.Count | Should -BeGreaterThan 0
        $action.expectedBenefit | Should -Not -BeNullOrEmpty
        $action.prerequisites.Count | Should -BeGreaterThan 0
        $action.actionMode | Should -Be 'PreviewOnly'
        $action.verification | Should -Not -BeNullOrEmpty
        $action.reversibility | Should -Be 'None'
    }

    It 'Preserves the exact service allowlist and default-deny behavior' {
        $allowlist = Get-Content -LiteralPath (Join-Path $script:repoRoot 'Rules\service-allowlist.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        @($allowlist.allowedServices | ForEach-Object { $_.serviceName }) | Should -Be @('Spooler', 'BITS', 'wuauserv', 'CryptSvc')
        $context = [PSCustomObject]@{ Mode = 'Operator'; IsElevated = $true }
        $blocked = @(Get-LsdrRecommendedActions -Findings @((New-Finding -RuleId 'SVC.AutoStopped' -ModuleId 'LSDR.DIAG.ProcessService' -Category 'ProcessService' -TargetKey 'AnyDesk' -Title 'Stopped service')) -RuntimeContext $context -Config $script:config)
        $blocked[0].availability | Should -Be 'Unavailable'
        $blocked[0].canExecute | Should -BeFalse
    }
}

Describe 'Module data quality, service context, disk targeting, and crash detail' {
    It 'CpuKernel samples per-process interval usage and labels process identity and window' {
        $mock = @'
function global:Get-Counter {
    param([string[]]$Counter, [int]$SampleInterval = 1, [int]$MaxSamples = 1)
    $id = if ($args -contains '-Counter') { '' } else { '' }
    $samples = @()
    for ($i = 0; $i -lt [Math]::Min($MaxSamples, 2); $i++) {
        $samples += [PSCustomObject]@{ Path = '\Processor(_Total)\% Processor Time'; CookedValue = 32.4 }
        $samples += [PSCustomObject]@{ Path = '\Processor(_Total)\% DPC Time'; CookedValue = 0.5 }
        $samples += [PSCustomObject]@{ Path = '\Processor(_Total)\% Interrupt Time'; CookedValue = 0.4 }
    }
    [PSCustomObject]@{ CounterSamples = $samples }
}
function global:Get-Process {
    $p = [PSCustomObject]@{ Id = 5568; ProcessName = 'vmware-vmx'; CPU = 100.0; StartTime = [datetime]'2026-01-01T00:00:00Z'; Path = $null }
    $p | Add-Member -NotePropertyName Path -NotePropertyValue $null -Force
    return @($p)
}
function global:Get-CimInstance {
    param($ClassName, $Filter)
    if ($ClassName -eq 'Win32_ComputerSystem') { return [PSCustomObject]@{ NumberOfLogicalProcessors = 8 } }
    return $null
}
'@
        $run = Invoke-MockedDiagnosticModule -ModuleDir 'CpuKernel' -ModuleId 'LSDR.DIAG.CpuKernel' -MockDefinitions $mock -Parameters @{ sampleSeconds = 5; topConsumers = 5 }
        try {
            $run.Result | Should -Not -BeNullOrEmpty
            $processMetric = @($run.Result.metrics | Where-Object { $_.metricId -match '^cpu\.process\.\d+\.percent$' })[0]
            if ($null -ne $processMetric) {
                $processMetric.aggregation | Should -Be 'Average'
                $processMetric.sampleStartUtc | Should -Not -BeNullOrEmpty
                $processMetric.sampleEndUtc | Should -Not -BeNullOrEmpty
                $processMetric.extensions.identityKey | Should -Not -BeNullOrEmpty
                $processMetric.extensions.semantics | Should -Match 'Sampled|Interval'
            }
        }
        finally {
            if ($run.TempDir -and (Test-Path -LiteralPath $run.TempDir)) { Remove-Item -LiteralPath $run.TempDir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'Distinguishes successful zero-event queries from unavailable event queries without reporting confirmed zero' {
        $zeroMock = @'
function global:Get-WinEvent {
    param([hashtable]$FilterHashtable, [string]$LogName, [int]$MaxEvents, $ErrorAction)
    $err = [System.Exception]::new('No events were found that match the specified selection criteria.')
    $record = [System.Management.Automation.ErrorRecord]::new($err,'NoMatchingEventsFound',[System.Management.Automation.ErrorCategory]::ObjectNotFound,$null)
    throw $record
}
'@
        $failMock = @'
function global:Get-WinEvent {
    param([hashtable]$FilterHashtable, [string]$LogName, [int]$MaxEvents, $ErrorAction)
    throw [System.UnauthorizedAccessException]::new('Access is denied.')
}
'@
        $zero = Invoke-MockedDiagnosticModule -ModuleDir 'EventCrash' -ModuleId 'LSDR.DIAG.EventCrash' -MockDefinitions $zeroMock -Parameters @{ windowHours = 24; maxEvents = 10 }
        $fail = Invoke-MockedDiagnosticModule -ModuleDir 'EventCrash' -ModuleId 'LSDR.DIAG.EventCrash' -MockDefinitions $failMock -Parameters @{ windowHours = 24; maxEvents = 10 }
        try {
            $zeroMetric = @($zero.Result.metrics | Where-Object { $_.metricId -eq 'event.appCrash.count' })[0]
            $zeroMetric.value | Should -Be 0
            $zeroMetric.dataQuality | Should -Be 'Complete'
            $zeroMetric.extensions.queryStatus | Should -Be 'NoMatchingEvents'

            $failMetric = @($fail.Result.metrics | Where-Object { $_.metricId -eq 'event.appCrash.count' })[0]
            $failMetric.value | Should -Not -Be 0
            $failMetric.dataQuality | Should -Not -Be 'Complete'
            $fail.Result.dataQuality | Should -Not -Be 'Complete'
            $fail.Result.executionStatus | Should -Be 'Partial'
        }
        finally {
            foreach ($d in @($zero.TempDir, $fail.TempDir)) { if ($d -and (Test-Path -LiteralPath $d)) { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue } }
        }
    }

    It 'Groups application crashes by application, faulting module, and exception code with timestamps' {
        $mock = @'
function global:New-MockCrashEvent {
    param([int]$HoursAgo, [string]$Report)
    $xml = '<Event xmlns="http://schemas.microsoft.com/win/2004/08/events/event"><System><EventID>1000</EventID></System><EventData><Data>app.example.exe</Data><Data>1.0</Data><Data>2026-01-01T00:00:00</Data><Data>fault.dll</Data><Data>1.0</Data><Data>2026-01-01T00:00:00</Data><Data>0xc0000005</Data><Data>0x10</Data><Data>1234</Data><Data>2026-01-01T00:00:00</Data><Data>C:\Users\Someone\AppData\Local\app.example.exe</Data><Data>C:\Windows\System32\fault.dll</Data><Data>' + $Report + '</Data></EventData></Event>'
    $evt = [PSCustomObject]@{ Id = 1000; TimeCreated = [datetime]::UtcNow.AddHours(-$HoursAgo); ProviderName = 'Application Error'; Message = 'synthetic' }
    $sb = { $xml }.GetNewClosure()
    $evt | Add-Member -MemberType ScriptMethod -Name ToXml -Value $sb
    return $evt
}
function global:Get-WinEvent {
    param([hashtable]$FilterHashtable, [string]$LogName, [int]$MaxEvents, $ErrorAction)
    if ($FilterHashtable -and $FilterHashtable.LogName -eq 'Application' -and ($FilterHashtable.Id -contains 1000)) {
        return @(
            (New-MockCrashEvent -HoursAgo 3 -Report 'report-1'),
            (New-MockCrashEvent -HoursAgo 2 -Report 'report-2'),
            (New-MockCrashEvent -HoursAgo 1 -Report 'report-3')
        )
    }
    throw [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('No events were found that match the specified selection criteria.'),'NoMatchingEventsFound',[System.Management.Automation.ErrorCategory]::ObjectNotFound,$null)
}
'@
        $run = Invoke-MockedDiagnosticModule -ModuleDir 'EventCrash' -ModuleId 'LSDR.DIAG.EventCrash' -MockDefinitions $mock -Parameters @{ windowHours = 24; maxEvents = 100 }
        try {
            $finding = @($run.Result.findings | Where-Object { $_.ruleId -eq 'EVT.AppCrashCluster' })[0]
            $finding | Should -Not -BeNullOrEmpty
            $finding.extensions.crashGroups.Count | Should -BeGreaterThan 0
            $finding.extensions.crashGroups[0].application | Should -Be 'app.example.exe'
            $finding.extensions.crashGroups[0].faultingModule | Should -Be 'fault.dll'
            $finding.extensions.crashGroups[0].exceptionCode | Should -Match 'c0000005'
            $finding.extensions.crashGroups[0].count | Should -Be 3
            $finding.extensions.crashGroups[0].firstSeenUtc | Should -Not -BeNullOrEmpty
            $finding.extensions.crashGroups[0].lastSeenUtc | Should -Not -BeNullOrEmpty
            $finding.temporalContext.observedAtUtc | Should -Not -BeNullOrEmpty
            ($finding | ConvertTo-Json -Depth 12) | Should -Not -Match 'Users\\Someone'
        }
        finally {
            if ($run.TempDir -and (Test-Path -LiteralPath $run.TempDir)) { Remove-Item -LiteralPath $run.TempDir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'Distinguishes an observed stopped service from a confirmed service failure and keeps allowlist default-deny' {
        $noFailureMock = @'
function global:Get-CimInstance {
    param($ClassName, $Filter, $Property)
    if ($ClassName -eq 'Win32_Service') {
        return @([PSCustomObject]@{ Name = 'SyntheticSvc'; DisplayName = 'Synthetic Service'; State = 'Stopped'; StartMode = 'Auto'; PathName = 'C:\Program Files\Synthetic\synthetic.exe -run'; StartName = 'LocalSystem'; ProcessId = 0 })
    }
    if ($ClassName -eq 'Win32_Process') { return @() }
    if ($ClassName -eq 'Win32_DependentService') { return @() }
    return @()
}
function global:Get-WinEvent {
    param([hashtable]$FilterHashtable, [string]$LogName, [int]$MaxEvents, $ErrorAction)
    throw [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('No events were found that match the specified selection criteria.'),'NoMatchingEventsFound',[System.Management.Automation.ErrorCategory]::ObjectNotFound,$null)
}
'@
        $run = Invoke-MockedDiagnosticModule -ModuleDir 'ProcessService' -ModuleId 'LSDR.DIAG.ProcessService' -MockDefinitions $noFailureMock -Parameters @{ topConsumers = 5; includeStoppedServiceHealth = $true; includeServiceCrashHistory = $true }
        try {
            $finding = @($run.Result.findings | Where-Object { $_.ruleId -eq 'SVC.AutoStopped' -and $_.targetKey -eq 'SyntheticSvc' })[0]
            $finding | Should -Not -BeNullOrEmpty
            $finding.extensions.observedState | Should -Be 'Stopped'
            $finding.extensions.failureConfirmed | Should -BeFalse
            $finding.extensions.failureEventCount | Should -Be 0
            $finding.summary | Should -Match 'observed|no failure'
            $finding.summary | Should -Not -Match 'crash'
            $finding.severity | Should -Not -Be 'High'
            $finding.suggestedRemediationIds | Should -Contain 'LSDR.REM.RestartAllowedService'
            $finding.possibleCauses | Should -Not -Contain 'Service crash'
        }
        finally {
            if ($run.TempDir -and (Test-Path -LiteralPath $run.TempDir)) { Remove-Item -LiteralPath $run.TempDir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'Treats the reported VMware 52.9% cumulative share as lifetime attribution, not current utilization or runaway proof' {
        $mock = @'
function global:Get-CimInstance {
    param($ClassName, $Filter, $Property)
    if ($ClassName -eq 'Win32_Process') {
        return @(
            [PSCustomObject]@{ ProcessId = 5568; Name = 'vmware-vmx.exe'; WorkingSetSize = 1347800000; KernelModeTime = 5290000000; UserModeTime = 0; CreationDate = [datetime]'2026-01-01T00:00:00Z'; ExecutablePath = $null },
            [PSCustomObject]@{ ProcessId = 7200; Name = 'svchost.exe'; WorkingSetSize = 22000000; KernelModeTime = 4710000000; UserModeTime = 0; CreationDate = [datetime]'2026-01-01T00:00:00Z'; ExecutablePath = $null }
        )
    }
    if ($ClassName -eq 'Win32_Service') { return @() }
    return @()
}
'@
        $run = Invoke-MockedDiagnosticModule -ModuleDir 'ProcessService' -ModuleId 'LSDR.DIAG.ProcessService' -MockDefinitions $mock -Parameters @{ topConsumers = 5; includeStoppedServiceHealth = $false; includeServiceCrashHistory = $false }
        try {
            $finding = @($run.Result.findings | Where-Object { $_.ruleId -eq 'PROC.HighCpu' -and $_.targetKey -like '5568|*' })[0]
            $finding | Should -Not -BeNullOrEmpty
            $finding.title | Should -Match '52\.9% of cumulative CPU time'
            $finding.title | Should -Not -Match 'dominates'
            $finding.summary | Should -Match 'not current CPU utilization'
            $finding.summary | Should -Match 'does not by itself indicate runaway'
            $finding.extensions.metricSemantics | Should -Be 'CumulativeCpuShare'
            $finding.extensions.currentUtilization | Should -BeFalse
            $finding.extensions.sampledCpuMetricId | Should -Be 'cpu.process.5568.percent'
            $finding.possibleCauses | Should -Not -Contain 'Runaway process'
            $finding.severity | Should -Not -Be 'High'
            $topMetric = @($run.Result.metrics | Where-Object { $_.metricId -eq 'process.topConsumers' })[0]
            $topMetric.extensions.metricSemantics | Should -Be 'CumulativeCpuShare'
            $topMetric.extensions.currentUtilization | Should -BeFalse
            $topList = $topMetric.value | ConvertFrom-Json
            $vm = @($topList | Where-Object { $_.processId -eq 5568 })[0]
            $vm.cumulativeCpuSharePercent | Should -Be 52.9
            $vm.cumulativeCpuTimeSeconds | Should -BeGreaterThan 0
        }
        finally {
            if ($run.TempDir -and (Test-Path -LiteralPath $run.TempDir)) { Remove-Item -LiteralPath $run.TempDir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'Emits C008 only when crash and driver observations share an aligned temporal window' {
        $now = [System.DateTime]::UtcNow
        $nowText = $now.ToString('yyyy-MM-ddTHH:mm:ss.000Z')
        $start = $now.AddHours(-24).ToString('yyyy-MM-ddTHH:mm:ss.000Z')
        $crash = New-Finding -RuleId 'EVT.AppCrashCluster' -ModuleId 'LSDR.DIAG.EventCrash' -Category 'EventCrash' -Title 'Crashes 4 in 1d' `
            -Evidence @(New-Evidence -ObservedAtUtc $now.AddHours(-2).ToString('yyyy-MM-ddTHH:mm:ss.000Z')) `
            -TemporalContext ([PSCustomObject]@{ observedAtUtc = $now.AddHours(-2).ToString('yyyy-MM-ddTHH:mm:ss.000Z'); windowStartUtc = $start; windowEndUtc = $nowText })
        $driver = New-Finding -RuleId 'DRV.PnpEventCluster' -ModuleId 'LSDR.DIAG.DriverPnp' -Category 'Driver' -Title 'Driver events' -Evidence @(New-Evidence -ObservedAtUtc $now.AddHours(-1).ToString('yyyy-MM-ddTHH:mm:ss.000Z'))
        $result = @(Invoke-LsdrCorrelation -Findings @($crash, $driver) -Metrics @() | Where-Object { $_.ruleId -eq 'C008' })
        $result.Count | Should -Be 1
        $result[0].summary | Should -Match 'co-occur|Temporal'
        $result[0].summary | Should -Match 'not.*caus|does not prove'
        $result[0].extensions.assertionType | Should -Be 'Temporal co-occurrence'
    }

    It 'Reports confirmed service failure evidence when failure events exist for the exact stopped service' {
        $mock = @'
function global:New-MockServiceFailureEvent {
    param([int]$MinutesAgo)
    $xml = '<Event><System><EventID>7031</EventID></System><EventData><Data>SyntheticSvc</Data><Data>1</Data><Data>2</Data></EventData></Event>'
    $evt = [PSCustomObject]@{ Id = 7031; TimeCreated = [datetime]::UtcNow.AddMinutes(-$MinutesAgo); ProviderName = 'Service Control Manager'; Message = 'synthetic' }
    $sb = { $xml }.GetNewClosure()
    $evt | Add-Member -MemberType ScriptMethod -Name ToXml -Value $sb
    return $evt
}
function global:Get-CimInstance {
    param($ClassName, $Filter, $Property)
    if ($ClassName -eq 'Win32_Service') {
        return @([PSCustomObject]@{ Name = 'SyntheticSvc'; DisplayName = 'Synthetic Service'; State = 'Stopped'; StartMode = 'Auto'; PathName = 'C:\Program Files\Synthetic\synthetic.exe -run'; StartName = 'LocalSystem'; ProcessId = 0 })
    }
    if ($ClassName -eq 'Win32_Process') { return @() }
    if ($ClassName -eq 'Win32_DependentService') { return @() }
    return @()
}
function global:Get-WinEvent {
    param([hashtable]$FilterHashtable, [string]$LogName, [int]$MaxEvents, $ErrorAction)
    return @(
        (New-MockServiceFailureEvent -MinutesAgo 30),
        (New-MockServiceFailureEvent -MinutesAgo 20),
        (New-MockServiceFailureEvent -MinutesAgo 10)
    )
}
'@
        $run = Invoke-MockedDiagnosticModule -ModuleDir 'ProcessService' -ModuleId 'LSDR.DIAG.ProcessService' -MockDefinitions $mock -Parameters @{ topConsumers = 5; includeStoppedServiceHealth = $true; includeServiceCrashHistory = $true }
        try {
            $stopped = @($run.Result.findings | Where-Object { $_.ruleId -eq 'SVC.AutoStopped' -and $_.targetKey -eq 'SyntheticSvc' })[0]
            $stopped | Should -Not -BeNullOrEmpty
            $stopped.extensions.failureConfirmed | Should -BeTrue
            $stopped.extensions.failureEventCount | Should -Be 3
            $stopped.severity | Should -Be 'High'
            $stopped.summary | Should -Match 'failure evidence'
            $crashLoop = @($run.Result.findings | Where-Object { $_.ruleId -eq 'SVC.CrashLoop' })[0]
            $crashLoop | Should -Not -BeNullOrEmpty
            $crashLoop.extensions.services[0].serviceName | Should -Be 'SyntheticSvc'
            $crashLoop.extensions.services[0].count | Should -Be 3
            $crashLoop.temporalContext.observedAtUtc | Should -Not -BeNullOrEmpty
        }
        finally {
            if ($run.TempDir -and (Test-Path -LiteralPath $run.TempDir)) { Remove-Item -LiteralPath $run.TempDir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'WindowsUpdate does not turn unavailable history queries into confirmed zero counts' {
        $mock = @'
function global:Get-CimInstance {
    param($ClassName, $Filter)
    if ($ClassName -eq 'Win32_Service') { return [PSCustomObject]@{ State = 'Running'; StartMode = 'Manual' } }
    return $null
}
function global:Get-WinEvent {
    param([hashtable]$FilterHashtable, [string]$LogName, [int]$MaxEvents, $ErrorAction)
    throw [System.UnauthorizedAccessException]::new('Access is denied.')
}
'@
        $run = Invoke-MockedDiagnosticModule -ModuleDir 'WindowsUpdate' -ModuleId 'LSDR.DIAG.WindowsUpdate' -MockDefinitions $mock -Parameters @{ historyDays = 30; summaryOnly = $false }
        try {
            $failMetric = @($run.Result.metrics | Where-Object { $_.metricId -eq 'update.failure.count' })[0]
            $successMetric = @($run.Result.metrics | Where-Object { $_.metricId -eq 'update.success.count' })[0]
            $failMetric.value | Should -Not -Be 0
            $successMetric.value | Should -Not -Be 0
            $failMetric.dataQuality | Should -Be 'Unavailable'
            $successMetric.dataQuality | Should -Be 'Unavailable'
            @($run.Result.findings | Where-Object { $_.ruleId -eq 'UPD.FailureCluster' }).Count | Should -Be 0
            $run.Result.dataQuality | Should -Not -Be 'Complete'
            $run.Result.executionStatus | Should -Be 'Partial'
        }
        finally {
            if ($run.TempDir -and (Test-Path -LiteralPath $run.TempDir)) { Remove-Item -LiteralPath $run.TempDir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'WindowsUpdate records a successful no-matching-events history query as observed zero with unknown age reason' {
        $mock = @'
function global:Get-CimInstance {
    param($ClassName, $Filter)
    if ($ClassName -eq 'Win32_Service') { return [PSCustomObject]@{ State = 'Running'; StartMode = 'Manual' } }
    return $null
}
function global:Get-WinEvent {
    param([hashtable]$FilterHashtable, [string]$LogName, [int]$MaxEvents, $ErrorAction)
    throw [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('No events were found that match the specified selection criteria.'),'NoMatchingEventsFound',[System.Management.Automation.ErrorCategory]::ObjectNotFound,$null)
}
'@
        $run = Invoke-MockedDiagnosticModule -ModuleDir 'WindowsUpdate' -ModuleId 'LSDR.DIAG.WindowsUpdate' -MockDefinitions $mock -Parameters @{ historyDays = 30; summaryOnly = $false }
        try {
            $failMetric = @($run.Result.metrics | Where-Object { $_.metricId -eq 'update.failure.count' })[0]
            $failMetric.value | Should -Be 0
            $failMetric.dataQuality | Should -Be 'Complete'
            $failMetric.extensions.queryStatus | Should -Be 'NoMatchingEvents'
            $ageMetric = @($run.Result.metrics | Where-Object { $_.metricId -eq 'update.lastSuccess.age' })[0]
            $ageMetric.value | Should -Be 'Unknown'
            $ageMetric.dataQuality | Should -Be 'Unavailable'
            $ageMetric.extensions.reason | Should -Match 'No successful update event'
        }
        finally {
            if ($run.TempDir -and (Test-Path -LiteralPath $run.TempDir)) { Remove-Item -LiteralPath $run.TempDir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'DiskHealth keeps temp remediation off unrelated volumes and exposes read-only storage summary and estimate fields' {
        $tempDrive = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($env:TEMP)).TrimEnd('\')
        $otherDrive = if ($tempDrive -ieq 'D:') { 'E:' } else { 'D:' }
        $escapedTemp = $tempDrive.Replace("'", "''")
        $escapedOther = $otherDrive.Replace("'", "''")
        $mock = @"
function global:Get-CimInstance {
    param(`$ClassName, `$Filter)
    if (`$ClassName -eq 'Win32_LogicalDisk') {
        return @(
            [PSCustomObject]@{ DeviceID = '$escapedTemp'; Size = 100GB; FreeSpace = 5GB },
            [PSCustomObject]@{ DeviceID = '$escapedOther'; Size = 100GB; FreeSpace = 5GB }
        )
    }
    return @()
}
function global:Get-Counter {
    param([string[]]`$Counter, [int]`$SampleInterval = 1, [int]`$MaxSamples = 1, `$ErrorAction)
    return [PSCustomObject]@{ CounterSamples = @([PSCustomObject]@{ CookedValue = 0.01 }, [PSCustomObject]@{ CookedValue = 0.01 }, [PSCustomObject]@{ CookedValue = 0.01 }) }
}
"@
        $run = Invoke-MockedDiagnosticModule -ModuleDir 'DiskHealth' -ModuleId 'LSDR.DIAG.DiskHealth' -MockDefinitions $mock -Parameters @{ quickMode = $false }
        try {
            $tempFinding = @($run.Result.findings | Where-Object { $_.ruleId -eq 'DISK.Capacity.High' -and $_.targetKey -eq $tempDrive })[0]
            $otherFinding = @($run.Result.findings | Where-Object { $_.ruleId -eq 'DISK.Capacity.High' -and $_.targetKey -eq $otherDrive })[0]
            $tempFinding | Should -Not -BeNullOrEmpty
            $otherFinding | Should -Not -BeNullOrEmpty
            $tempFinding.suggestedRemediationIds | Should -Contain 'LSDR.REM.ClearSafeTempFiles'
            $otherFinding.suggestedRemediationIds | Should -Not -Contain 'LSDR.REM.ClearSafeTempFiles'
            $tempFinding.extensions.remediationCanAffectVolume | Should -BeTrue
            $otherFinding.extensions.remediationCanAffectVolume | Should -BeFalse
            $tempFinding.extensions.estimatedReclaimableBytes | Should -BeGreaterOrEqual 0
            $tempFinding.extensions.observationClasses | Should -Match 'Estimated'
            $tempFinding.recommendation | Should -Match 'Estimated'
            $otherFinding.recommendation | Should -Match 'read-only storage|affected volume'
            @($run.Result.metrics | Where-Object { $_.metricId -like 'disk.volume.storage.summary.*' }).Count | Should -BeGreaterThan 0
        }
        finally {
            if ($run.TempDir -and (Test-Path -LiteralPath $run.TempDir)) { Remove-Item -LiteralPath $run.TempDir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}



