#requires -Version 5.1
<#
.SYNOPSIS
    LSDR ModuleRunner - Isolated child-process execution and bounded diagnostic parallelism.
.DESCRIPTION
    Launches trusted modules in fresh isolated PowerShell processes with -NoProfile,
    drains stdout/stderr asynchronously with bounded char limits, enforces timeouts,
    validates contracts and identities, and supports bounded parallelism for independent
    read-only diagnostic modules while keeping resource-sampling modules isolated.
#>
Set-StrictMode -Version Latest
foreach ($dependency in @('Security', 'Contracts', 'ModuleRegistry')) {
    Import-Module (Join-Path $PSScriptRoot ($dependency + '.psm1')) -ErrorAction Stop
}

$script:ExclusiveResourceModuleIds = @(
    'LSDR.DIAG.CpuKernel'
    'LSDR.DIAG.MemoryPressure'
)

function Get-LsdrHostExecutablePath {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [switch]$ForceWindowsPowerShell
    )

    $isWindowsHost = -not $PSVersionTable.ContainsKey('Platform') -or $PSVersionTable.Platform -eq 'Win32NT'
    if ($ForceWindowsPowerShell -and $isWindowsHost) {
        return (Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe')
    }
    $engineName = if ($isWindowsHost) { if ($PSVersionTable.PSVersion.Major -ge 6) { 'pwsh.exe' } else { 'powershell.exe' } } else { 'pwsh' }
    return (Join-Path $PSHOME $engineName)
}

function Invoke-LsdrIsolatedProcess {
    <#
    .SYNOPSIS
        Executes a PowerShell script in a fresh child process with bounded async stream draining and timeout enforcement.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$ScriptPath,
        [Parameter(Mandatory)][string]$InputPath,
        [Parameter(Mandatory)][string]$OutputPath,
        [Parameter(Mandatory)][string]$WorkingDirectory,
        [ValidateRange(1, 7200)][int]$TimeoutSeconds = 60,
        [ValidateRange(4096, 1048576)][int]$MaxStreamChars = 262144,
        [switch]$ForceWindowsPowerShell
    )

    if (-not (Test-LsdrPathSafe -Path $ScriptPath -MustExist)) { throw 'Target script path is missing or unsafe.' }
    if (-not (Test-LsdrPathSafe -Path $WorkingDirectory -MustExist)) { throw 'Working directory is missing or unsafe.' }

    $enginePath = Get-LsdrHostExecutablePath -ForceWindowsPowerShell:$ForceWindowsPowerShell
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $enginePath
    $psi.Arguments = '-NoLogo -NoProfile -NonInteractive -File "' + $ScriptPath + '" -InputPath "' + $InputPath + '" -OutputPath "' + $OutputPath + '"'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = [System.IO.Path]::GetFullPath($WorkingDirectory)

    $child = [System.Diagnostics.Process]::new()
    $child.StartInfo = $psi
    $hostStatus = 'Failed'
    $exitCode = -1
    $failureCode = 'ModuleHostFailed'
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $null = $child.Start()
        $outBuffer = New-Object char[] 4096
        $errBuffer = New-Object char[] 4096
        $outRead = $child.StandardOutput.ReadAsync($outBuffer, 0, $outBuffer.Length)
        $errRead = $child.StandardError.ReadAsync($errBuffer, 0, $errBuffer.Length)
        $outDone = $false
        $errDone = $false
        $streamChars = 0L

        while ($true) {
            if (-not $outDone -and $outRead.IsCompleted) {
                $n = $outRead.GetAwaiter().GetResult()
                $streamChars += $n
                if ($n -eq 0) { $outDone = $true } else { $outRead = $child.StandardOutput.ReadAsync($outBuffer, 0, $outBuffer.Length) }
            }
            if (-not $errDone -and $errRead.IsCompleted) {
                $n = $errRead.GetAwaiter().GetResult()
                $streamChars += $n
                if ($n -eq 0) { $errDone = $true } else { $errRead = $child.StandardError.ReadAsync($errBuffer, 0, $errBuffer.Length) }
            }
            if ($streamChars -gt $MaxStreamChars) {
                $failureCode = 'ModuleConsoleOutputLimit'
                if (-not $child.HasExited) { $child.Kill(); $null = $child.WaitForExit(2000) }
                break
            }
            if ($watch.Elapsed.TotalSeconds -ge $TimeoutSeconds) {
                $hostStatus = 'TimedOut'
                $failureCode = 'ModuleTimedOut'
                if (-not $child.HasExited) { $child.Kill(); $null = $child.WaitForExit(2000) }
                break
            }
            if ($child.HasExited -and $outDone -and $errDone) {
                $exitCode = $child.ExitCode
                if ($exitCode -eq 0) { $hostStatus = 'Completed'; $failureCode = '' } else { $failureCode = 'ModuleNonzeroExit' }
                break
            }
            $null = $child.WaitForExit(25)
            if ($child.HasExited) { Start-Sleep -Milliseconds 5 }
        }
    }
    catch {
        $failureCode = 'ModuleHostException'
    }
    finally {
        $watch.Stop()
        try { if (-not $child.HasExited) { $child.Kill(); $null = $child.WaitForExit(2000) } } catch { $null = $_ }
        $child.Dispose()
    }

    return [PSCustomObject]@{
        HostStatus  = $hostStatus
        ExitCode    = $exitCode
        FailureCode = $failureCode
        ElapsedMs   = [int][Math]::Min([int]::MaxValue, $watch.ElapsedMilliseconds)
    }
}

function New-LsdrModuleInput {
    <#
    .SYNOPSIS
        Creates the JSON input payload for a module execution.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Factory function builds an in-memory input payload; no system state is changed.')]
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [PSCustomObject]$RuntimeContext,

        [Parameter(Mandatory)]
        [PSCustomObject]$ModuleRegistration,

        [Parameter(Mandatory)]
        [PSCustomObject]$Config,

        [hashtable]$Parameters = @{}
    )

    $executionId = [guid]::NewGuid().ToString()

    $thresholdSubset = $null
    if ($null -ne $Config.PSObject.Properties['thresholds']) {
        $thresholdSubset = $Config.thresholds
    }

    $profileValue = if ($null -ne $RuntimeContext.PSObject.Properties['Profile']) { $RuntimeContext.Profile } else { $null }
    $scenarioValue = if ($null -ne $RuntimeContext.PSObject.Properties['Scenario']) { $RuntimeContext.Scenario } else { $null }
    $privacyMode = if ($null -ne $Config.PSObject.Properties['privacy'] -and $null -ne $Config.privacy -and $null -ne $Config.privacy.PSObject.Properties['defaultExportMode']) {
        $Config.privacy.defaultExportMode
    }
    else { 'ShareSafe' }

    $inputPayload = [PSCustomObject]@{
        contractVersion       = '1.0'
        executionId           = $executionId
        runId                 = $RuntimeContext.RunId
        moduleId              = $ModuleRegistration.ModuleId
        mode                  = $RuntimeContext.Mode
        isElevated            = $RuntimeContext.IsElevated
        profile               = $profileValue
        scenario              = $scenarioValue
        parameters            = $Parameters
        thresholds            = $thresholdSubset
        outputPath            = (Join-Path $RuntimeContext.TempPath "$executionId-output.json")
        tempPath              = $RuntimeContext.TempPath
        privacyMode           = $privacyMode
        cancellationTokenPath = (Join-Path $RuntimeContext.TempPath "$executionId-cancel")
        hostSummary           = [PSCustomObject]@{
            osFamily     = $RuntimeContext.Platform.OSFamily
            build        = $RuntimeContext.Platform.Build
            architecture = $RuntimeContext.Platform.Architecture
            isElevated   = $RuntimeContext.IsElevated
        }
    }

    return $inputPayload
}

function Get-LsdrModuleMaxOutputBytes {
    param(
        [string]$ModuleId,
        [PSCustomObject]$Config
    )

    if ($ModuleId -eq 'LSDR.DIAG.RuntimeInspector') {
        return 16777216
    }
    if ($null -ne $Config -and $null -ne $Config.PSObject.Properties['runtime'] -and $null -ne $Config.runtime -and $null -ne $Config.runtime.PSObject.Properties['maxResultBytes']) {
        $configured = [int]$Config.runtime.maxResultBytes
        if ($configured -ge 65536 -and $configured -le 16777216) {
            return $configured
        }
    }
    return 5242880
}

function Read-LsdrValidatedModuleOutput {
    param(
        [string]$OutputPath,
        [string]$ExecutionId,
        [string]$RunId,
        [PSCustomObject]$Registration,
        [PSCustomObject]$Config,
        [string]$StartedText,
        [DateTime]$StartedUtc,
        [string]$HostStatus,
        [int]$ExitCode,
        [string]$FailureCode
    )

    $result = $null
    $hostStatus = $HostStatus
    $currentFailureCode = $FailureCode

    if ($hostStatus -eq 'Completed') {
        try {
            if (-not (Test-LsdrPathSafe -Path $OutputPath -MustExist)) { throw 'Unsafe output.' }
            $maxBytes = Get-LsdrModuleMaxOutputBytes -ModuleId $Registration.ModuleId -Config $Config
            $outputFile = Get-Item -LiteralPath $OutputPath -Force -ErrorAction Stop
            if ($outputFile.PSIsContainer -or $outputFile.Length -gt $maxBytes) {
                $currentFailureCode = 'ModuleOutputSizeLimit'
                throw 'Output exceeds byte limit.'
            }
            $jsonArguments = @{ ErrorAction = 'Stop' }
            if ((Get-Command ConvertFrom-Json).Parameters.ContainsKey('DateKind')) { $jsonArguments['DateKind'] = 'String' }
            $parsed = [IO.File]::ReadAllText($OutputPath, [Text.Encoding]::UTF8) | ConvertFrom-Json @jsonArguments
            $validation = Test-LsdrExecutionResult -Result $parsed
            if (-not $validation.IsValid) { $currentFailureCode = 'ContractViolation'; throw 'Invalid result.' }
            if ($parsed.executionId -ne $ExecutionId -or $parsed.runId -ne $RunId -or $parsed.moduleId -ne $Registration.ModuleId -or $parsed.moduleVersion -ne $Registration.Version) {
                $currentFailureCode = 'ModuleResultIdentityMismatch'
                throw 'Result identity mismatch.'
            }
            $result = $parsed
        }
        catch {
            $hostStatus = 'Failed'
            if ([string]::IsNullOrWhiteSpace($currentFailureCode) -or $currentFailureCode -eq 'ModuleHostFailed') {
                $currentFailureCode = 'NoValidOutput'
            }
        }
    }

    if (Test-Path -LiteralPath $OutputPath) {
        if (Test-LsdrPathSafe -Path $OutputPath -MustExist) {
            Remove-Item -LiteralPath $OutputPath -Force -ErrorAction Stop
        }
    }

    if ($null -eq $result) {
        return [PSCustomObject]@{
            contractVersion    = '1.0'
            executionId        = $ExecutionId
            runId              = $RunId
            moduleId           = $Registration.ModuleId
            moduleVersion      = $Registration.Version
            startedAtUtc       = $StartedText
            completedAtUtc     = [DateTime]::UtcNow.ToString('o')
            durationMs         = [int][Math]::Min([int]::MaxValue, ([DateTime]::UtcNow - $StartedUtc).TotalMilliseconds)
            executionStatus    = $hostStatus
            dataQuality        = 'Unavailable'
            metrics            = @()
            findings           = @()
            warnings           = @()
            errors             = @([PSCustomObject]@{ code = $currentFailureCode; message = "Module host did not produce an accepted result. Exit code: $ExitCode; status: $hostStatus." })
            rawOutputReference = $null
        }
    }

    return $result
}

function Invoke-LsdrModule {
    <#
    .SYNOPSIS
        Runs one trusted diagnostic through the static, signable module host.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][PSCustomObject]$RuntimeContext,
        [Parameter(Mandatory)][PSCustomObject]$ModuleRegistration,
        [Parameter(Mandatory)][PSCustomObject]$Config,
        [hashtable]$Parameters = @{}
    )

    $started = [DateTime]::UtcNow
    $startedText = $started.ToString('o')
    $registration = Get-LsdrModuleById -ModuleId ([string]$ModuleRegistration.ModuleId)
    if ($registration.Kind -ne 'Diagnostic' -or -not $registration.IsTrusted) { throw 'Only trusted diagnostics can run through ModuleRunner.' }
    if (-not (Test-LsdrPathSafe -Path $registration.EntryPoint -MustExist) -or -not (Test-LsdrPathSafe -Path $RuntimeContext.TempPath -MustExist)) { throw 'Module or temporary path is not a safe local path.' }
    $diagnosticRoot = [IO.Path]::GetFullPath((Get-LsdrModuleBasePath -Kind Diagnostic)).TrimEnd([char[]]@('/', '\')) + [IO.Path]::DirectorySeparatorChar
    if (-not ([IO.Path]::GetFullPath($registration.EntryPoint).StartsWith($diagnosticRoot, [StringComparison]::OrdinalIgnoreCase))) { throw 'Diagnostic entry point escapes the diagnostic root.' }

    $inputPayload = New-LsdrModuleInput -RuntimeContext $RuntimeContext -ModuleRegistration $registration -Config $Config -Parameters $Parameters
    $executionId = $inputPayload.executionId
    $inputPath = Join-Path $RuntimeContext.TempPath "$executionId-input.json"
    $outputPath = $inputPayload.outputPath
    $hostPath = Join-Path $PSScriptRoot 'ModuleHost.ps1'
    if (-not (Test-LsdrPathSafe -Path $hostPath -MustExist)) { throw 'Static module host is missing or unsafe.' }

    $inputText = $inputPayload | ConvertTo-Json -Depth 24 -Compress
    if ([Text.Encoding]::UTF8.GetByteCount($inputText) -gt 1048576) { throw 'Module input exceeds the 1 MiB limit.' }
    if ((Test-Path -LiteralPath $inputPath) -or (Test-Path -LiteralPath $outputPath)) { throw 'Module input/output identity already exists.' }
    [IO.File]::WriteAllText($inputPath, $inputText, [Text.UTF8Encoding]::new($false))

    $procOutcome = $null
    try {
        $procOutcome = Invoke-LsdrIsolatedProcess -ScriptPath $hostPath -InputPath $inputPath -OutputPath $outputPath `
            -WorkingDirectory $RuntimeContext.TempPath -TimeoutSeconds ([int]$registration.Timeout)
    }
    finally {
        if (Test-Path -LiteralPath $inputPath) {
            Remove-Item -LiteralPath $inputPath -Force -ErrorAction Stop
        }
    }

    return (Read-LsdrValidatedModuleOutput -OutputPath $outputPath -ExecutionId $executionId -RunId $RuntimeContext.RunId `
        -Registration $registration -Config $Config -StartedText $startedText -StartedUtc $started `
        -HostStatus $procOutcome.HostStatus -ExitCode $procOutcome.ExitCode -FailureCode $procOutcome.FailureCode)
}

function Invoke-LsdrParallelModuleBatch {
    param(
        [Parameter(Mandatory)][PSCustomObject]$RuntimeContext,
        [Parameter(Mandatory)][object[]]$BatchItems,
        [Parameter(Mandatory)][PSCustomObject]$Config,
        [Parameter(Mandatory)][int]$MaxConcurrency,
        [scriptblock]$ProgressCallback = $null,
        [int]$TotalModules = 1,
        [ref]$CompletedCounter
    )

    $hostPath = Join-Path $PSScriptRoot 'ModuleHost.ps1'
    if (-not (Test-LsdrPathSafe -Path $hostPath -MustExist)) { throw 'Static module host is missing or unsafe.' }
    $diagnosticRoot = [IO.Path]::GetFullPath((Get-LsdrModuleBasePath -Kind Diagnostic)).TrimEnd([char[]]@('/', '\')) + [IO.Path]::DirectorySeparatorChar
    $enginePath = Get-LsdrHostExecutablePath
    $workingDir = [IO.Path]::GetFullPath($RuntimeContext.TempPath)

    $queue = [System.Collections.Generic.Queue[object]]::new()
    foreach ($item in $BatchItems) { $queue.Enqueue($item) }

    $active = [System.Collections.Generic.List[object]]::new()
    $outputMap = @{}

    try {
        while ($queue.Count -gt 0 -or $active.Count -gt 0) {
            while ($queue.Count -gt 0 -and $active.Count -lt $MaxConcurrency) {
                $item = $queue.Dequeue()
                $reg = $item.Registration
                $started = [DateTime]::UtcNow
                $startedText = $started.ToString('o')
                try {
                    if ($reg.Kind -ne 'Diagnostic' -or -not $reg.IsTrusted) { throw 'Only trusted diagnostics can run through ModuleRunner.' }
                    if (-not (Test-LsdrPathSafe -Path $reg.EntryPoint -MustExist) -or -not (Test-LsdrPathSafe -Path $RuntimeContext.TempPath -MustExist)) { throw 'Module or temporary path is not a safe local path.' }
                    if (-not ([IO.Path]::GetFullPath($reg.EntryPoint).StartsWith($diagnosticRoot, [StringComparison]::OrdinalIgnoreCase))) { throw 'Diagnostic entry point escapes the diagnostic root.' }

                    $inputPayload = New-LsdrModuleInput -RuntimeContext $RuntimeContext -ModuleRegistration $reg -Config $Config -Parameters $item.Parameters
                    $executionId = $inputPayload.executionId
                    $inputPath = Join-Path $RuntimeContext.TempPath "$executionId-input.json"
                    $outputPath = $inputPayload.outputPath
                    $inputText = $inputPayload | ConvertTo-Json -Depth 24 -Compress
                    if ([Text.Encoding]::UTF8.GetByteCount($inputText) -gt 1048576) { throw 'Module input exceeds the 1 MiB limit.' }
                    [IO.File]::WriteAllText($inputPath, $inputText, [Text.UTF8Encoding]::new($false))

                    $psi = [System.Diagnostics.ProcessStartInfo]::new()
                    $psi.FileName = $enginePath
                    $psi.Arguments = '-NoLogo -NoProfile -NonInteractive -File "' + $hostPath + '" -InputPath "' + $inputPath + '" -OutputPath "' + $outputPath + '"'
                    $psi.UseShellExecute = $false
                    $psi.RedirectStandardOutput = $true
                    $psi.RedirectStandardError = $true
                    $psi.CreateNoWindow = $true
                    $psi.WorkingDirectory = $workingDir

                    $child = [System.Diagnostics.Process]::new()
                    $child.StartInfo = $psi
                    $null = $child.Start()

                    $outBuf = New-Object char[] 4096
                    $errBuf = New-Object char[] 4096
                    $active.Add([PSCustomObject]@{
                        OrderIndex  = $item.OrderIndex
                        Reg         = $reg
                        ExecutionId = $executionId
                        InputPath   = $inputPath
                        OutputPath  = $outputPath
                        Started     = $started
                        StartedText = $startedText
                        Timeout     = [int]$reg.Timeout
                        Child       = $child
                        Watch       = [System.Diagnostics.Stopwatch]::StartNew()
                        OutBuf      = $outBuf
                        ErrBuf      = $errBuf
                        OutRead     = $child.StandardOutput.ReadAsync($outBuf, 0, $outBuf.Length)
                        ErrRead     = $child.StandardError.ReadAsync($errBuf, 0, $errBuf.Length)
                        OutDone     = $false
                        ErrDone     = $false
                        StreamChars = 0L
                        HostStatus  = 'Failed'
                        ExitCode    = -1
                        FailureCode = 'ModuleHostFailed'
                    })
                }
                catch {
                    $outputMap[$item.OrderIndex] = [PSCustomObject]@{
                        contractVersion = '1.0'
                        executionId     = [guid]::NewGuid().ToString()
                        runId           = $RuntimeContext.RunId
                        moduleId        = $reg.ModuleId
                        moduleVersion   = $reg.Version
                        startedAtUtc    = $startedText
                        completedAtUtc  = [DateTime]::UtcNow.ToString('o')
                        durationMs      = 0
                        executionStatus = 'Failed'
                        dataQuality     = 'Unavailable'
                        metrics         = @()
                        findings        = @()
                        warnings        = @()
                        errors          = @([PSCustomObject]@{ code = 'ExecutionException'; message = $_.Exception.Message })
                    }
                    $CompletedCounter.Value++
                    if ($null -ne $ProgressCallback) {
                        & $ProgressCallback -ModuleId $reg.ModuleId -Index $CompletedCounter.Value -Total $TotalModules
                    }
                }
            }

            $finished = [System.Collections.Generic.List[object]]::new()
            foreach ($slot in $active) {
                $done = $false
                try {
                    if (-not $slot.OutDone -and $slot.OutRead.IsCompleted) {
                        $n = $slot.OutRead.GetAwaiter().GetResult()
                        $slot.StreamChars += $n
                        if ($n -eq 0) { $slot.OutDone = $true } else { $slot.OutRead = $slot.Child.StandardOutput.ReadAsync($slot.OutBuf, 0, $slot.OutBuf.Length) }
                    }
                    if (-not $slot.ErrDone -and $slot.ErrRead.IsCompleted) {
                        $n = $slot.ErrRead.GetAwaiter().GetResult()
                        $slot.StreamChars += $n
                        if ($n -eq 0) { $slot.ErrDone = $true } else { $slot.ErrRead = $slot.Child.StandardError.ReadAsync($slot.ErrBuf, 0, $slot.ErrBuf.Length) }
                    }
                    if ($slot.StreamChars -gt 262144) {
                        $slot.FailureCode = 'ModuleConsoleOutputLimit'
                        if (-not $slot.Child.HasExited) { $slot.Child.Kill(); $null = $slot.Child.WaitForExit(2000) }
                        $done = $true
                    }
                    elseif ($slot.Watch.Elapsed.TotalSeconds -ge $slot.Timeout) {
                        $slot.HostStatus = 'TimedOut'
                        $slot.FailureCode = 'ModuleTimedOut'
                        if (-not $slot.Child.HasExited) { $slot.Child.Kill(); $null = $slot.Child.WaitForExit(2000) }
                        $done = $true
                    }
                    elseif ($slot.Child.HasExited -and $slot.OutDone -and $slot.ErrDone) {
                        $slot.ExitCode = $slot.Child.ExitCode
                        if ($slot.ExitCode -eq 0) { $slot.HostStatus = 'Completed'; $slot.FailureCode = '' } else { $slot.FailureCode = 'ModuleNonzeroExit' }
                        $done = $true
                    }
                }
                catch {
                    $slot.FailureCode = 'ModuleHostException'
                    $done = $true
                }

                if ($done) {
                    $finished.Add($slot)
                }
            }

            foreach ($slot in $finished) {
                $null = $active.Remove($slot)
                $slot.Watch.Stop()
                try { if (-not $slot.Child.HasExited) { $slot.Child.Kill(); $null = $slot.Child.WaitForExit(2000) } } catch { $null = $_ }
                $slot.Child.Dispose()
                if (Test-Path -LiteralPath $slot.InputPath) {
                    Remove-Item -LiteralPath $slot.InputPath -Force -ErrorAction SilentlyContinue
                }
                $outputMap[$slot.OrderIndex] = Read-LsdrValidatedModuleOutput `
                    -OutputPath $slot.OutputPath -ExecutionId $slot.ExecutionId -RunId $RuntimeContext.RunId `
                    -Registration $slot.Reg -Config $Config -StartedText $slot.StartedText -StartedUtc $slot.Started `
                    -HostStatus $slot.HostStatus -ExitCode $slot.ExitCode -FailureCode $slot.FailureCode
                $CompletedCounter.Value++
                if ($null -ne $ProgressCallback) {
                    & $ProgressCallback -ModuleId $slot.Reg.ModuleId -Index $CompletedCounter.Value -Total $TotalModules
                }
            }

            if ($active.Count -gt 0 -and $finished.Count -eq 0) {
                Start-Sleep -Milliseconds 20
            }
        }
    }
    finally {
        foreach ($slot in $active) {
            try { if (-not $slot.Child.HasExited) { $slot.Child.Kill(); $null = $slot.Child.WaitForExit(1000) } } catch { $null = $_ }
            try { $slot.Child.Dispose() } catch { $null = $_ }
            if (Test-Path -LiteralPath $slot.InputPath) { Remove-Item -LiteralPath $slot.InputPath -Force -ErrorAction SilentlyContinue }
            if (Test-Path -LiteralPath $slot.OutputPath) { Remove-Item -LiteralPath $slot.OutputPath -Force -ErrorAction SilentlyContinue }
        }
    }

    return $outputMap
}

function Invoke-LsdrModuleSet {
    <#
    .SYNOPSIS
        Executes a set of diagnostic modules with failure containment and bounded
        parallelism for independent modules while isolating resource-measurement modules.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)]
        [PSCustomObject]$RuntimeContext,

        [Parameter(Mandatory)]
        [string[]]$ModuleIds,

        [Parameter(Mandatory)]
        [PSCustomObject]$Config,

        [hashtable]$ModuleParameters = @{},

        [scriptblock]$ProgressCallback = $null
    )

    $total = $ModuleIds.Count
    if ($total -eq 0) { return @() }

    $orderedResults = New-Object object[] $total
    $parallelCandidates = [System.Collections.Generic.List[object]]::new()
    $exclusiveCandidates = [System.Collections.Generic.List[object]]::new()
    $completedCount = 0

    for ($i = 0; $i -lt $total; $i++) {
        $moduleId = $ModuleIds[$i]
        try {
            $registration = Get-LsdrModuleById -ModuleId $moduleId
        }
        catch {
            $orderedResults[$i] = [PSCustomObject]@{
                contractVersion = '1.0'
                executionId     = [guid]::NewGuid().ToString()
                runId           = $RuntimeContext.RunId
                moduleId        = $moduleId
                moduleVersion   = '0.0.0'
                startedAtUtc    = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                completedAtUtc  = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                durationMs      = 0
                executionStatus = 'Failed'
                dataQuality     = 'Unavailable'
                metrics         = @()
                findings        = @()
                warnings        = @()
                errors          = @([PSCustomObject]@{ code = 'ModuleNotFound'; message = $_.Exception.Message })
            }
            $completedCount++
            if ($null -ne $ProgressCallback) { & $ProgressCallback -ModuleId $moduleId -Index $completedCount -Total $total }
            continue
        }

        if ($registration.Kind -ne 'Diagnostic') {
            $orderedResults[$i] = [PSCustomObject]@{
                contractVersion = '1.0'
                executionId     = [guid]::NewGuid().ToString()
                runId           = $RuntimeContext.RunId
                moduleId        = $moduleId
                moduleVersion   = $registration.Version
                startedAtUtc    = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                completedAtUtc  = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                durationMs      = 0
                executionStatus = 'Failed'
                dataQuality     = 'Unavailable'
                metrics         = @()
                findings        = @()
                warnings        = @()
                errors          = @([PSCustomObject]@{ code = 'NotADiagnosticModule'; message = "'$moduleId' is a $($registration.Kind) module and cannot be run as part of a diagnostic scan." })
            }
            $completedCount++
            if ($null -ne $ProgressCallback) { & $ProgressCallback -ModuleId $moduleId -Index $completedCount -Total $total }
            continue
        }

        if ($registration.RequiresAdmin -and -not $RuntimeContext.IsElevated) {
            $orderedResults[$i] = [PSCustomObject]@{
                contractVersion = '1.0'
                executionId     = [guid]::NewGuid().ToString()
                runId           = $RuntimeContext.RunId
                moduleId        = $moduleId
                moduleVersion   = $registration.Version
                startedAtUtc    = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                completedAtUtc  = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                durationMs      = 0
                executionStatus = 'Partial'
                dataQuality     = 'Partial'
                metrics         = @()
                findings        = @()
                warnings        = @([PSCustomObject]@{ code = 'NotElevated'; message = 'Module requires elevation; running with limited data' })
                errors          = @()
            }
            $completedCount++
            if ($null -ne $ProgressCallback) { & $ProgressCallback -ModuleId $moduleId -Index $completedCount -Total $total }
            continue
        }

        $paramsForModule = if ($ModuleParameters.ContainsKey($moduleId)) { $ModuleParameters[$moduleId] } else { @{} }
        $workItem = [PSCustomObject]@{
            OrderIndex   = $i
            ModuleId     = $moduleId
            Registration = $registration
            Parameters   = $paramsForModule
        }

        if ($script:ExclusiveResourceModuleIds -contains $moduleId) {
            $exclusiveCandidates.Add($workItem)
        }
        else {
            $parallelCandidates.Add($workItem)
        }
    }

    # Determine adaptive concurrency bounded by config and host CPU count.
    $configuredParallel = 3
    if ($null -ne $Config -and $null -ne $Config.PSObject.Properties['runtime'] -and $null -ne $Config.runtime -and $null -ne $Config.runtime.PSObject.Properties['maxParallelModules']) {
        $configuredParallel = [int]$Config.runtime.maxParallelModules
    }
    $hostCap = [Math]::Max(1, [Math]::Min(4, [Environment]::ProcessorCount - 1))
    $effectiveConcurrency = [Math]::Max(1, [Math]::Min($configuredParallel, $hostCap))

    # 1) Run independent read-only modules with bounded parallelism (or serially if concurrency == 1).
    if ($parallelCandidates.Count -gt 0) {
        if ($effectiveConcurrency -gt 1 -and $parallelCandidates.Count -gt 1) {
            $batchResults = Invoke-LsdrParallelModuleBatch `
                -RuntimeContext $RuntimeContext `
                -BatchItems $parallelCandidates.ToArray() `
                -Config $Config `
                -MaxConcurrency $effectiveConcurrency `
                -ProgressCallback $ProgressCallback `
                -TotalModules $total `
                -CompletedCounter ([ref]$completedCount)
            foreach ($idx in $batchResults.Keys) {
                $orderedResults[$idx] = $batchResults[$idx]
            }
        }
        else {
            foreach ($item in $parallelCandidates) {
                $completedCount++
                if ($null -ne $ProgressCallback) { & $ProgressCallback -ModuleId $item.ModuleId -Index $completedCount -Total $total }
                try {
                    $orderedResults[$item.OrderIndex] = Invoke-LsdrModule -RuntimeContext $RuntimeContext -ModuleRegistration $item.Registration -Config $Config -Parameters $item.Parameters
                }
                catch {
                    $orderedResults[$item.OrderIndex] = [PSCustomObject]@{
                        contractVersion = '1.0'
                        executionId     = [guid]::NewGuid().ToString()
                        runId           = $RuntimeContext.RunId
                        moduleId        = $item.ModuleId
                        moduleVersion   = $item.Registration.Version
                        startedAtUtc    = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                        completedAtUtc  = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                        durationMs      = 0
                        executionStatus = 'Failed'
                        dataQuality     = 'Unavailable'
                        metrics         = @()
                        findings        = @()
                        warnings        = @()
                        errors          = @([PSCustomObject]@{ code = 'ExecutionException'; message = $_.Exception.Message })
                    }
                }
            }
        }
    }

    # 2) Run resource-measurement modules strictly serially and alone so concurrent
    #    child processes never skew CPU or memory measurements.
    foreach ($item in $exclusiveCandidates) {
        $completedCount++
        if ($null -ne $ProgressCallback) { & $ProgressCallback -ModuleId $item.ModuleId -Index $completedCount -Total $total }
        try {
            $orderedResults[$item.OrderIndex] = Invoke-LsdrModule -RuntimeContext $RuntimeContext -ModuleRegistration $item.Registration -Config $Config -Parameters $item.Parameters
        }
        catch {
            $orderedResults[$item.OrderIndex] = [PSCustomObject]@{
                contractVersion = '1.0'
                executionId     = [guid]::NewGuid().ToString()
                runId           = $RuntimeContext.RunId
                moduleId        = $item.ModuleId
                moduleVersion   = $item.Registration.Version
                startedAtUtc    = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                completedAtUtc  = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                durationMs      = 0
                executionStatus = 'Failed'
                dataQuality     = 'Unavailable'
                metrics         = @()
                findings        = @()
                warnings        = @()
                errors          = @([PSCustomObject]@{ code = 'ExecutionException'; message = $_.Exception.Message })
            }
        }
    }

    return $orderedResults
}

Export-ModuleMember -Function @(
    'Get-LsdrHostExecutablePath'
    'Invoke-LsdrIsolatedProcess'
    'New-LsdrModuleInput'
    'Invoke-LsdrModule'
    'Invoke-LsdrModuleSet'
)
