#requires -Version 5.1
<#
.SYNOPSIS
    LSDR Bootstrap - Environment detection, platform validation, and initialization.
.DESCRIPTION
    Detects the runtime environment, validates platform compatibility, checks
    elevation state, and creates the runtime context object used by all other modules.
#>
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Security.psm1') -ErrorAction Stop

function Test-LsdrPlatformSupported {
    <#
    .SYNOPSIS
        Determines whether the current OS is a supported platform.
    .OUTPUTS
        PSCustomObject with IsSupported, OSFamily, Build, Architecture, and Reason.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    $result = [PSCustomObject]@{
        IsSupported  = $false
        OSFamily     = 'Unknown'
        Build        = 0
        Architecture = 'Unknown'
        Reason       = ''
    }

    # Must be Windows. $PSVersionTable.Platform only exists on PowerShell 6+;
    # its absence on Windows PowerShell 5.1 means Windows, not "unknown".
    if ($PSVersionTable.ContainsKey('Platform') -and $PSVersionTable.Platform -ne 'Win32NT') {
        $result.Reason = 'Non-Windows platform detected'
        return $result
    }

    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    $build = [int]$os.BuildNumber
    $arch = if ([System.Environment]::Is64BitOperatingSystem) { 'x64' } else { 'x86' }

    $result.Build = $build
    $result.Architecture = $arch

    if ($arch -ne 'x64') {
        $result.Reason = "Unsupported architecture: $arch. Only x64 is supported."
        return $result
    }

    # Windows 10 22H2 (build 19045) or Windows 11 (build 22000+)
    if ($build -ge 22000) {
        $result.OSFamily = 'Windows11'
        $result.IsSupported = $true
    }
    elseif ($build -ge 19045) {
        $result.OSFamily = 'Windows10_22H2_Legacy'
        $result.IsSupported = $true
    }
    else {
        $result.Reason = "Unsupported Windows build: $build. Requires Windows 10 22H2 (19045) or later."
    }

    return $result
}

function Test-LsdrElevation {
    <#
    .SYNOPSIS
        Determines whether the current process is running elevated.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [System.Security.Principal.WindowsPrincipal]::new($identity)
    return $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-LsdrPowerShellInfo {
    <#
    .SYNOPSIS
        Returns PowerShell version information.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    return [PSCustomObject]@{
        Version     = $PSVersionTable.PSVersion.ToString()
        Major       = $PSVersionTable.PSVersion.Major
        Minor       = $PSVersionTable.PSVersion.Minor
        Edition     = if ($PSVersionTable.PSEdition) { $PSVersionTable.PSEdition } else { 'Desktop' }
        IsWindowsPS = ($PSVersionTable.PSVersion.Major -eq 5 -and $PSVersionTable.PSVersion.Minor -eq 1)
    }
}

function Get-LsdrRuntimeEngineVersion {
    <#
    .SYNOPSIS
        Returns the internal LSDR engine release identifier.
    .DESCRIPTION
        The LSDR engine release is distinct from the WinCare product version
        (root VERSION). Contracts/TrustedModules are authoritative for the
        engine release when loaded; this helper also works during early
        bootstrap before Contracts is imported.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $contractsCommand = Get-Command -Name 'Get-LsdrProductVersion' -ErrorAction SilentlyContinue
    if ($null -ne $contractsCommand) {
        try {
            $version = [string](& $contractsCommand)
            if ($version -match '^\d+\.\d+\.\d+(?:-rc\.\d+)?$') { return $version }
        }
        catch {
            $null = $_.Exception
        }
    }

    $trustedPath = Join-Path $PSScriptRoot 'TrustedModules.psd1'
    if (Test-Path -LiteralPath $trustedPath -PathType Leaf) {
        try {
            $trusted = Import-PowerShellDataFile -LiteralPath $trustedPath -ErrorAction Stop
            if ($null -ne $trusted -and -not [string]::IsNullOrWhiteSpace([string]$trusted.ProductVersion)) {
                return [string]$trusted.ProductVersion
            }
        }
        catch {
            $null = $_.Exception
        }
    }
    return '0.3.0'
}

function Get-LsdrRuntimeProductVersion {
    <#
    .SYNOPSIS
        Resolves the enclosing product version (WinCare VERSION) when present.
    .DESCRIPTION
        WinCare packages and source checkouts carry the authoritative product
        version in root VERSION. The LSDR engine can also be invoked standalone
        without an enclosing product, in which case callers fall back to the
        LSDR engine release (0.3.0).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $cursor = $PSScriptRoot
    for ($level = 0; $level -lt 6; $level++) {
        if ([string]::IsNullOrWhiteSpace($cursor)) { break }
        $candidate = Join-Path $cursor 'VERSION'
        try {
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                $item = Get-Item -LiteralPath $candidate -Force -ErrorAction Stop
                if ((($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) -and $item.Length -le 128) {
                    $value = ([System.IO.File]::ReadAllText($candidate, [System.Text.Encoding]::UTF8)).Trim()
                    if ($value -match '^\d+\.\d+\.\d+(?:-rc\.\d+)?$') { return $value }
                }
            }
        }
        catch {
            $null = $_.Exception
        }
        $parent = Split-Path -Path $cursor -Parent
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $cursor) { break }
        $cursor = $parent
    }
    return $null
}

function Initialize-LsdrRuntime {
    <#
    .SYNOPSIS
        Creates the immutable runtime context for an LSDR session.
    .PARAMETER Mode
        Operating mode: ReadOnly, Operator, or Developer.
    .PARAMETER DataPath
        Override for the data root path.
    .PARAMETER Action
        The action being performed.
    .OUTPUTS
        PSCustomObject representing the runtime context.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('ReadOnly', 'Operator', 'Developer')]
        [string]$Mode,

        [string]$DataPath = $null,

        [Parameter(Mandatory)]
        [ValidateSet('Doctor', 'Scan', 'Scenario', 'Remediate', 'Compare', 'Baseline', 'Report', 'Modules', 'History', 'Maintenance')]
        [string]$Action,

        [switch]$Transient
    )

    $platform = Test-LsdrPlatformSupported
    $isElevated = Test-LsdrElevation
    $psInfo = Get-LsdrPowerShellInfo

    # Resolve data root
    $dataRoot = if ($DataPath) {
        $DataPath
    }
    else {
        $env:LOCALAPPDATA + '\LSDR'
    }

    # Expand environment variables in path
    $dataRoot = [System.Environment]::ExpandEnvironmentVariables($dataRoot)

    if (-not [IO.Path]::IsPathRooted($dataRoot)) {
        $dataRoot = Join-Path (Get-Location).ProviderPath $dataRoot
    }
    if (-not (Test-LsdrPathSafe -Path $dataRoot)) { throw 'The data root must be a safe local path.' }
    $dataRoot = [IO.Path]::GetFullPath($dataRoot)

    # Generate run ID
    $runId = [guid]::NewGuid().ToString()

    # Create runtime paths
    $now = [System.DateTime]::UtcNow
    $year = $now.ToString('yyyy')
    $month = $now.ToString('MM')
    $runPath = Join-Path $dataRoot "Runs\$year\$month\$runId"
    $tempPath = Join-Path $dataRoot "Temp\$runId"
    $auditPath = Join-Path $dataRoot "Audit"
    $baselinePath = Join-Path $dataRoot "Baselines"
    $reportPath = Join-Path $dataRoot "Reports"

    $directories = @($runPath, $tempPath, $auditPath, $baselinePath, $reportPath)
    if ($Transient) {
        $tempPath = Join-Path ([IO.Path]::GetTempPath()) ("LSDR-Inspector-" + $runId)
        $directories = @($tempPath)
    }
    foreach ($dir in $directories) {
        if (-not (Test-LsdrPathSafe -Path $dir)) { throw 'A runtime directory is unsafe.' }
        if (-not (Test-Path -LiteralPath $dir)) {
            $null = New-Item -ItemType Directory -Path $dir -Force
        }
    }

    # ProductVersion identifies the enclosing WinCare product (root VERSION)
    # and falls back to the internal LSDR engine release when run standalone.
    # EngineVersion always identifies the internal LSDR Toolkit release.
    $engineVersion = Get-LsdrRuntimeEngineVersion
    $productVersion = Get-LsdrRuntimeProductVersion
    if ([string]::IsNullOrWhiteSpace($productVersion)) { $productVersion = $engineVersion }

    $context = [PSCustomObject]@{
        RunId          = $runId
        Mode           = $Mode
        Action         = $Action
        IsElevated     = $isElevated
        Platform       = $platform
        PowerShell     = $psInfo
        DataRoot       = $dataRoot
        RunPath        = $runPath
        TempPath       = $tempPath
        AuditPath      = $auditPath
        BaselinePath   = $baselinePath
        ReportPath     = $reportPath
        StartedAtUtc   = $now.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        ProcessId      = $PID
        UserId         = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        MachineName    = $env:COMPUTERNAME
        IsSupported    = $platform.IsSupported
        ProductVersion = $productVersion
        EngineVersion  = $engineVersion
    }

    return $context
}

function Invoke-LsdrDoctor {
    <#
    .SYNOPSIS
        Performs environment health checks and reports readiness.
    .PARAMETER DataPath
        Override for the data root path (default: %LOCALAPPDATA%\LSDR).
    .OUTPUTS
        Array of check result objects.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [string]$DataPath = $null
    )

    $checks = [System.Collections.Generic.List[object]]::new()

    # Platform check
    $platform = Test-LsdrPlatformSupported
    $checks.Add([PSCustomObject]@{
            Check  = 'Platform'
            Status = if ($platform.IsSupported) { 'Pass' } else { 'Fail' }
            Detail = if ($platform.IsSupported) { "$($platform.OSFamily) build $($platform.Build) $($platform.Architecture)" } else { $platform.Reason }
        })

    # PowerShell version
    $psInfo = Get-LsdrPowerShellInfo
    $psOk = ($psInfo.Major -ge 5)
    $checks.Add([PSCustomObject]@{
            Check  = 'PowerShell'
            Status = if ($psOk) { 'Pass' } else { 'Fail' }
            Detail = "Version $($psInfo.Version) ($($psInfo.Edition))"
        })

    # Elevation
    $isElevated = Test-LsdrElevation
    $checks.Add([PSCustomObject]@{
            Check  = 'Elevation'
            Status = 'Info'
            Detail = if ($isElevated) { 'Running elevated' } else { 'Not elevated (some modules may report limited data)' }
        })

    # Data directory safe & writable
    $dataRoot = if ($DataPath) { [System.IO.Path]::GetFullPath([System.Environment]::ExpandEnvironmentVariables($DataPath)) } else { [System.IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'LSDR')) }
    $pathSafe = $true
    if (Get-Command -Name 'Test-LsdrPathSafe' -ErrorAction SilentlyContinue) {
        $pathSafe = Test-LsdrPathSafe -Path $dataRoot
    }
    $testFile = Join-Path $dataRoot "doctor-test-$([guid]::NewGuid().ToString('N')).tmp"
    $dataWritable = $false
    if ($pathSafe) {
        try {
            if (-not (Test-Path -LiteralPath $dataRoot)) {
                $null = New-Item -ItemType Directory -Path $dataRoot -Force
            }
            Set-Content -LiteralPath $testFile -Value 'test' -Force
            $dataWritable = $true
            Remove-Item -LiteralPath $testFile -Force -ErrorAction SilentlyContinue
        }
        catch {
            $dataWritable = $false
        }
    }
    $checks.Add([PSCustomObject]@{
            Check  = 'DataDirectory'
            Status = if ($pathSafe -and $dataWritable) { 'Pass' } else { 'Fail' }
            Detail = "Path: $dataRoot, Safe: $pathSafe, Writable: $dataWritable"
        })

    # Core modules present
    $corePath = Join-Path $PSScriptRoot '.'
    $requiredModules = @('Bootstrap', 'Config', 'Contracts', 'ModuleRegistry', 'ModuleRunner', 'DiagnosticsEngine', 'RemediationEngine', 'Storage', 'Audit', 'Security', 'Comparison', 'Reporting', 'UI', 'HistoryStore')
    $missingModules = @()
    foreach ($mod in $requiredModules) {
        $modFile = Join-Path $corePath "$mod.psm1"
        if (-not (Test-Path -LiteralPath $modFile)) {
            $missingModules += $mod
        }
    }
    $checks.Add([PSCustomObject]@{
            Check  = 'CoreModules'
            Status = if ($missingModules.Count -eq 0) { 'Pass' } else { 'Fail' }
            Detail = if ($missingModules.Count -eq 0) { "All $($requiredModules.Count) core modules present" } else { "Missing: $($missingModules -join ', ')" }
        })

    # Shared SQLite adapter readiness
    $sqliteDll = Join-Path $corePath 'Bin\Lsdr.Sqlite.dll'
    $winSqlite = Join-Path ([Environment]::SystemDirectory) 'winsqlite3.dll'
    $sqliteReady = (Test-Path -LiteralPath $sqliteDll -PathType Leaf) -and (Test-Path -LiteralPath $winSqlite -PathType Leaf)
    $checks.Add([PSCustomObject]@{
            Check  = 'HistoryDatabaseProvider'
            Status = if ($sqliteReady) { 'Pass' } else { 'Fail' }
            Detail = if ($sqliteReady) { 'Lsdr.Sqlite.dll + System32\winsqlite3.dll available' } else { 'SQLite adapter or OS winsqlite3.dll missing' }
        })

    return $checks.ToArray()
}

Export-ModuleMember -Function @(
    'Test-LsdrPlatformSupported'
    'Test-LsdrElevation'
    'Get-LsdrPowerShellInfo'
    'Initialize-LsdrRuntime'
    'Invoke-LsdrDoctor'
)
