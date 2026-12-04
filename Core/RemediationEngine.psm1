#requires -Version 5.1
<#
.SYNOPSIS
    LSDR RemediationEngine - Safe atomic remediation execution.
.DESCRIPTION
    Enforces mode, elevation, trust, kind, enabled state, safe paths, risk,
    and approval requirements. Executes one remediation at a time using
    ModuleRunner's deadlock-free async process isolation with identity
    verification, contract validation, targeted verification, audit recording,
    and guaranteed temporary-file cleanup.
#>
Set-StrictMode -Version Latest

foreach ($dependency in @('Security', 'Contracts', 'ModuleRegistry', 'ModuleRunner', 'Audit')) {
    $depPath = Join-Path $PSScriptRoot ($dependency + '.psm1')
    if (Test-Path -LiteralPath $depPath -PathType Leaf) {
        Import-Module $depPath -ErrorAction Stop
    }
}

function Test-LsdrRemediationAllowed {
    <#
    .SYNOPSIS
        Checks whether a remediation is allowed under current mode and conditions.
    .OUTPUTS
        PSCustomObject with IsAllowed and Reason.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [PSCustomObject]$RuntimeContext,

        [Parameter(Mandatory)]
        [PSCustomObject]$RemediationManifest,

        [string]$ApproveRisk = $null,

        [string]$Target = $null,

        [switch]$NonInteractive
    )

    if ($null -ne $RemediationManifest.PSObject.Properties['enabled'] -and $RemediationManifest.enabled -ne $true) {
        return [PSCustomObject]@{ IsAllowed = $false; Reason = 'This remediation is unavailable pending a qualified execution and recovery plan.' }
    }

    if ($RuntimeContext.Mode -eq 'ReadOnly') {
        return [PSCustomObject]@{ IsAllowed = $false; Reason = 'Remediation is blocked in ReadOnly mode.' }
    }

    if ($RemediationManifest.requiresAdmin -and -not $RuntimeContext.IsElevated) {
        return [PSCustomObject]@{ IsAllowed = $false; Reason = "Remediation '$($RemediationManifest.remediationId)' requires elevation." }
    }

    $riskLevel = $RemediationManifest.riskLevel
    if ($NonInteractive -and [string]::IsNullOrWhiteSpace($ApproveRisk)) {
        return [PSCustomObject]@{ IsAllowed = $false; Reason = "Non-interactive execution requires -ApproveRisk $riskLevel." }
    }
    if (-not [string]::IsNullOrWhiteSpace($ApproveRisk) -and $ApproveRisk -ne $riskLevel) {
        return [PSCustomObject]@{ IsAllowed = $false; Reason = "Risk level mismatch: remediation is '$riskLevel' but approved '$ApproveRisk'." }
    }
    if ($NonInteractive -and $riskLevel -eq 'Medium' -and [string]::IsNullOrWhiteSpace($Target)) {
        return [PSCustomObject]@{ IsAllowed = $false; Reason = 'Non-interactive Medium-risk execution requires an explicit -Target.' }
    }

    return [PSCustomObject]@{ IsAllowed = $true; Reason = '' }
}

function Write-LsdrRemediationAudit {
    <#
    .SYNOPSIS
        Writes one remediation lifecycle audit record without pipeline noise.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [PSCustomObject]$RuntimeContext,

        [Parameter(Mandatory)]
        [PSCustomObject]$Manifest,

        [Parameter(Mandatory)]
        [string]$ExecutionId,

        [string]$Target = $null,

        [Parameter(Mandatory)]
        [string]$Result,

        [Parameter(Mandatory)]
        [bool]$PreviewShown,

        [Parameter(Mandatory)]
        [string]$ApprovalState,

        [object]$Details = $null
    )

    $targetForAudit = if ([string]::IsNullOrWhiteSpace($Target)) { 'Host' } else { $Target }
    Write-LsdrAuditEntry `
        -AuditPath $RuntimeContext.AuditPath `
        -Action "Remediation:$($Manifest.remediationId)" `
        -Target $targetForAudit `
        -RiskLevel $Manifest.riskLevel `
        -Result $Result `
        -Mode $RuntimeContext.Mode `
        -IsElevated $RuntimeContext.IsElevated `
        -RunId $RuntimeContext.RunId `
        -ExecutionId $ExecutionId `
        -Details $Details `
        -PreviewShown $PreviewShown `
        -ApprovalState $ApprovalState | Out-Null
}

function Invoke-LsdrRemediation {
    <#
    .SYNOPSIS
        Executes a single atomic remediation with full safety sequence.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [PSCustomObject]$RuntimeContext,

        [Parameter(Mandatory)]
        [string]$RemediationId,

        [Parameter(Mandatory)]
        [PSCustomObject]$Config,

        [string]$Target = $null,

        [string]$ApproveRisk = $null,

        [switch]$Force
    )

    $startedAtUtc = [System.DateTime]::UtcNow
    $startedAtStr = $startedAtUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    $executionId = [guid]::NewGuid().ToString()

    $registration = Get-LsdrModuleById -ModuleId $RemediationId
    if ($registration.Kind -ne 'Remediation' -or -not $registration.IsTrusted) {
        return New-LsdrRemediationResult -ExecutionId $executionId -RunId $RuntimeContext.RunId `
            -RemediationId $RemediationId -RemediationVersion ([string]$registration.Version) `
            -StartedAtUtc $startedAtStr -CompletedAtUtc (Get-LsdrUtcTimestamp) `
            -ExecutionStatus 'Failed' -RiskLevel 'Low' -SimulationMode 'Described' `
            -PreviewShown $false -ApprovalMethod 'NoneForPreview' `
            -RestartRequired 'No' -RollbackAvailability 'None' `
            -Errors @([PSCustomObject]@{ code = 'NotARemediationModule'; message = "'$RemediationId' is not a trusted remediation module." })
    }

    $manifest = $registration.Manifest
    $restartRequired = ConvertTo-LsdrRestartRequiredValue -RequiresRestart $manifest.requiresRestart

    # Disabled remediations are never exposed as operationally available—not even in preview.
    if ($null -ne $manifest.PSObject.Properties['enabled'] -and $manifest.enabled -ne $true) {
        Write-LsdrRemediationAudit -RuntimeContext $RuntimeContext -Manifest $manifest -ExecutionId $executionId `
            -Target $Target -Result 'Blocked' -PreviewShown $false -ApprovalState 'RejectedByPolicy' `
            -Details 'Remediation is disabled pending qualification.'
        return New-LsdrRemediationResult -ExecutionId $executionId -RunId $RuntimeContext.RunId `
            -RemediationId $RemediationId -RemediationVersion $manifest.version `
            -StartedAtUtc $startedAtStr -CompletedAtUtc (Get-LsdrUtcTimestamp) `
            -ExecutionStatus 'Failed' -RiskLevel $manifest.riskLevel -SimulationMode $manifest.simulationMode `
            -PreviewShown $false -ApprovalMethod 'NoneForPreview' -RestartRequired $restartRequired -RollbackAvailability 'None' `
            -Errors @([PSCustomObject]@{ code = 'RemediationUnavailable'; message = 'This remediation is unavailable pending a qualified execution and recovery plan.' })
    }

    # WhatIf is a read-only preview available even in ReadOnly mode or without elevation.
    if ($WhatIfPreference) {
        $previewResult = New-LsdrRemediationResult -ExecutionId $executionId -RunId $RuntimeContext.RunId `
            -RemediationId $RemediationId -RemediationVersion $manifest.version `
            -StartedAtUtc $startedAtStr -CompletedAtUtc (Get-LsdrUtcTimestamp) `
            -ExecutionStatus 'Previewed' -RiskLevel $manifest.riskLevel -SimulationMode $manifest.simulationMode `
            -PreviewShown $true -ApprovalMethod 'NoneForPreview' `
            -RestartRequired $restartRequired -RollbackAvailability $manifest.reversibility `
            -Changes $manifest.declaredChanges
        Write-LsdrRemediationAudit -RuntimeContext $RuntimeContext -Manifest $manifest -ExecutionId $executionId `
            -Target $Target -Result 'Previewed' -PreviewShown $true -ApprovalState 'NoneForPreview'
        return $previewResult
    }

    $permission = Test-LsdrRemediationAllowed -RuntimeContext $RuntimeContext -RemediationManifest $manifest `
        -ApproveRisk $ApproveRisk -Target $Target -NonInteractive:$Force
    if (-not $permission.IsAllowed) {
        $blockedResult = New-LsdrRemediationResult -ExecutionId $executionId -RunId $RuntimeContext.RunId `
            -RemediationId $RemediationId -RemediationVersion $manifest.version `
            -StartedAtUtc $startedAtStr -CompletedAtUtc (Get-LsdrUtcTimestamp) `
            -ExecutionStatus 'Failed' -RiskLevel $manifest.riskLevel -SimulationMode $manifest.simulationMode `
            -PreviewShown $false -ApprovalMethod 'NoneForPreview' `
            -RestartRequired $restartRequired -RollbackAvailability $manifest.reversibility `
            -Preconditions @([PSCustomObject]@{ description = 'Remediation is allowed under current mode/elevation/risk policy'; met = $false }) `
            -Errors @([PSCustomObject]@{ code = 'RemediationBlocked'; message = $permission.Reason })
        Write-LsdrRemediationAudit -RuntimeContext $RuntimeContext -Manifest $manifest -ExecutionId $executionId `
            -Target $Target -Result 'Blocked' -PreviewShown $false -ApprovalState 'RejectedByPolicy' -Details $permission.Reason
        return $blockedResult
    }

    # Canonical & root-containment safety checks before executing any script.
    $remediationRoot = [IO.Path]::GetFullPath((Get-LsdrModuleBasePath -Kind Remediation)).TrimEnd([char[]]@('/', '\')) + [IO.Path]::DirectorySeparatorChar
    $entryPoint = $registration.EntryPoint
    if (-not (Test-LsdrPathSafe -Path $entryPoint -MustExist) -or
        -not ([IO.Path]::GetFullPath($entryPoint).StartsWith($remediationRoot, [StringComparison]::OrdinalIgnoreCase)) -or
        -not (Test-LsdrPathSafe -Path $RuntimeContext.TempPath -MustExist)) {
        Write-LsdrRemediationAudit -RuntimeContext $RuntimeContext -Manifest $manifest -ExecutionId $executionId `
            -Target $Target -Result 'Blocked' -PreviewShown $false -ApprovalState 'RejectedByPolicy' -Details 'Unsafe remediation or temp path.'
        return New-LsdrRemediationResult -ExecutionId $executionId -RunId $RuntimeContext.RunId `
            -RemediationId $RemediationId -RemediationVersion $manifest.version `
            -StartedAtUtc $startedAtStr -CompletedAtUtc (Get-LsdrUtcTimestamp) `
            -ExecutionStatus 'Failed' -RiskLevel $manifest.riskLevel -SimulationMode $manifest.simulationMode `
            -PreviewShown $false -ApprovalMethod 'NoneForPreview' -RestartRequired $restartRequired -RollbackAvailability 'None' `
            -Errors @([PSCustomObject]@{ code = 'UnsafeRemediationPath'; message = 'Remediation entry point or temporary path failed local path safety validation.' })
    }

    $approvalMethod = if ($Force) { 'NonInteractiveExplicit' } else { 'Interactive' }
    if (-not $Force) {
        Show-LsdrRemediationPreview -Manifest $manifest
        $approved = Confirm-LsdrAction -Message 'Execute this remediation?'
        if (-not $approved) {
            $cancelledResult = New-LsdrRemediationResult -ExecutionId $executionId -RunId $RuntimeContext.RunId `
                -RemediationId $RemediationId -RemediationVersion $manifest.version `
                -StartedAtUtc $startedAtStr -CompletedAtUtc (Get-LsdrUtcTimestamp) `
                -ExecutionStatus 'Cancelled' -RiskLevel $manifest.riskLevel -SimulationMode $manifest.simulationMode `
                -PreviewShown $true -ApprovalMethod $approvalMethod `
                -RestartRequired $restartRequired -RollbackAvailability $manifest.reversibility `
                -Changes $manifest.declaredChanges
            Write-LsdrRemediationAudit -RuntimeContext $RuntimeContext -Manifest $manifest -ExecutionId $executionId `
                -Target $Target -Result 'Cancelled' -PreviewShown $true -ApprovalState $approvalMethod
            return $cancelledResult
        }
    }

    Write-LsdrRemediationAudit -RuntimeContext $RuntimeContext -Manifest $manifest -ExecutionId $executionId `
        -Target $Target -Result 'Started' -PreviewShown (-not [bool]$Force) -ApprovalState $approvalMethod

    $inputPath = Join-Path $RuntimeContext.TempPath "$executionId-rem-input.json"
    $outputPath = Join-Path $RuntimeContext.TempPath "$executionId-rem-output.json"
    $verifyOutputPath = Join-Path $RuntimeContext.TempPath "$executionId-verify-output.json"

    $inputPayload = [PSCustomObject]@{
        contractVersion         = '1.0'
        executionId             = $executionId
        runId                   = $RuntimeContext.RunId
        remediationId           = $RemediationId
        remediationVersion      = $manifest.version
        mode                    = $RuntimeContext.Mode
        isElevated              = $RuntimeContext.IsElevated
        target                  = $Target
        parameters              = @{}
        tempPath                = $RuntimeContext.TempPath
        outputPath              = $outputPath
        riskLevel               = $manifest.riskLevel
        simulationMode          = $manifest.simulationMode
        restartRequired         = $restartRequired
        rollbackAvailability    = $manifest.reversibility
        previewShown            = (-not [bool]$Force)
        approvalMethod          = $approvalMethod
        allowedServices         = $Config.remediation.allowedServices
        safeTempMinimumAgeHours = $Config.remediation.safeTempMinimumAgeHours
    }

    $result = $null
    try {
        $inputJson = $inputPayload | ConvertTo-Json -Depth 20 -Compress
        if ([Text.Encoding]::UTF8.GetByteCount($inputJson) -gt 1048576) {
            throw 'Remediation input exceeds 1 MiB limit.'
        }
        [System.IO.File]::WriteAllText($inputPath, $inputJson, [System.Text.UTF8Encoding]::new($false))

        $procOutcome = Invoke-LsdrIsolatedProcess -ScriptPath $entryPoint -InputPath $inputPath -OutputPath $outputPath `
            -WorkingDirectory $RuntimeContext.TempPath -TimeoutSeconds ([int]$manifest.timeoutSeconds) -ForceWindowsPowerShell

        if ($procOutcome.HostStatus -eq 'Completed' -and (Test-LsdrPathSafe -Path $outputPath -MustExist)) {
            $outputInfo = Get-Item -LiteralPath $outputPath -Force -ErrorAction Stop
            if (-not $outputInfo.PSIsContainer -and $outputInfo.Length -le 5242880) {
                $outputContent = [System.IO.File]::ReadAllText($outputPath, [System.Text.Encoding]::UTF8)
                if (-not [string]::IsNullOrWhiteSpace($outputContent)) {
                    $jsonArgs = @{ ErrorAction = 'Stop' }
                    if ((Get-Command ConvertFrom-Json).Parameters.ContainsKey('DateKind')) { $jsonArgs['DateKind'] = 'String' }
                    $parsedResult = $outputContent | ConvertFrom-Json @jsonArgs
                    $contractCheck = Test-LsdrRemediationResult -Result $parsedResult
                    if ($contractCheck.IsValid -and
                        $parsedResult.executionId -eq $executionId -and
                        $parsedResult.runId -eq $RuntimeContext.RunId -and
                        $parsedResult.remediationId -eq $RemediationId) {
                        $result = $parsedResult
                    }
                }
            }
        }

        $completedAtUtc = Get-LsdrUtcTimestamp
        if ($null -eq $result) {
            $failStatus = if ($procOutcome.HostStatus -eq 'TimedOut') { 'TimedOut' } else { 'Failed' }
            $failCode = if ($procOutcome.HostStatus -eq 'TimedOut') { 'RemediationTimedOut' } else { 'RemediationExecutionFailed' }
            $failMessage = if ($procOutcome.HostStatus -eq 'TimedOut') {
                "Remediation exceeded timeout of $($manifest.timeoutSeconds)s"
            }
            else {
                "Remediation produced no valid, identity-verified output (hostStatus=$($procOutcome.HostStatus), exitCode=$($procOutcome.ExitCode))."
            }
            $result = New-LsdrRemediationResult -ExecutionId $executionId -RunId $RuntimeContext.RunId `
                -RemediationId $RemediationId -RemediationVersion $manifest.version `
                -StartedAtUtc $startedAtStr -CompletedAtUtc $completedAtUtc `
                -ExecutionStatus $failStatus -RiskLevel $manifest.riskLevel -SimulationMode $manifest.simulationMode `
                -PreviewShown (-not [bool]$Force) -ApprovalMethod $approvalMethod `
                -RestartRequired $restartRequired -RollbackAvailability $manifest.reversibility `
                -Changes $manifest.declaredChanges `
                -Errors @([PSCustomObject]@{ code = $failCode; message = $failMessage })
        }

        # Run built-in targeted verification using the same deadlock-free runner
        $verifyEntryPoint = Join-Path $registration.Directory $manifest.verificationEntryPoint
        if ($result.executionStatus -eq 'Completed' -and
            (Test-LsdrPathSafe -Path $verifyEntryPoint -MustExist) -and
            ([IO.Path]::GetFullPath($verifyEntryPoint).StartsWith($remediationRoot, [StringComparison]::OrdinalIgnoreCase))) {
            try {
                $verifyTimeout = [Math]::Max(60, [int]$manifest.timeoutSeconds)
                $verifyOutcome = Invoke-LsdrIsolatedProcess -ScriptPath $verifyEntryPoint -InputPath $inputPath -OutputPath $verifyOutputPath `
                    -WorkingDirectory $RuntimeContext.TempPath -TimeoutSeconds $verifyTimeout -ForceWindowsPowerShell

                $verifyResult = [PSCustomObject]@{ status = 'Unavailable'; message = 'Verification did not run to completion' }
                if ($verifyOutcome.HostStatus -eq 'Completed' -and (Test-LsdrPathSafe -Path $verifyOutputPath -MustExist)) {
                    $vInfo = Get-Item -LiteralPath $verifyOutputPath -Force -ErrorAction Stop
                    if (-not $vInfo.PSIsContainer -and $vInfo.Length -le 1048576) {
                        $verifyContent = [System.IO.File]::ReadAllText($verifyOutputPath, [System.Text.Encoding]::UTF8)
                        if (-not [string]::IsNullOrWhiteSpace($verifyContent)) {
                            $verifyResult = $verifyContent | ConvertFrom-Json -ErrorAction Stop
                        }
                    }
                }
                $result.verification = $verifyResult

                $statusProp = $verifyResult.PSObject.Properties['status']
                if ($null -ne $statusProp -and $statusProp.Value -eq 'VerificationFailed') {
                    $result.executionStatus = 'VerificationFailed'
                }
            }
            catch {
                $result.verification = [PSCustomObject]@{ status = 'Unavailable'; message = $_.Exception.Message }
            }
        }
    }
    finally {
        foreach ($tempArtifact in @($inputPath, $outputPath, $verifyOutputPath)) {
            if ((Test-Path -LiteralPath $tempArtifact -PathType Leaf) -and (Test-LsdrPathSafe -Path $tempArtifact -ApprovedRoot $RuntimeContext.TempPath -MustExist)) {
                Remove-Item -LiteralPath $tempArtifact -Force -ErrorAction SilentlyContinue
            }
        }
    }

    Write-LsdrRemediationAudit -RuntimeContext $RuntimeContext -Manifest $manifest -ExecutionId $executionId `
        -Target $Target -Result $result.executionStatus -PreviewShown $result.previewShown -ApprovalState $approvalMethod `
        -Details $result.verification

    return $result
}

Export-ModuleMember -Function @(
    'Test-LsdrRemediationAllowed'
    'Write-LsdrRemediationAudit'
    'Invoke-LsdrRemediation'
)
