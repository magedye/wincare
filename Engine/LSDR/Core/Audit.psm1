#requires -Version 5.1
<#
.SYNOPSIS
    LSDR Audit - Hash-chained audit logging with locking and segmentation.
.DESCRIPTION
    Provides tamper-evident audit logging using SHA-256 hash chains stored
    as monthly JSONL files with safe size-based segmentation, cross-process
    locking, fail-closed integrity checks, and cross-period verification.
#>
Set-StrictMode -Version Latest

$script:AuditSegmentMaxBytes = 7340032 # 7 MiB soft rotation threshold (below 8 MiB hard cap)

function Get-LsdrAuditFiles {
    <#
    .SYNOPSIS
        Returns ordered audit JSONL files for a specific month or all periods.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)]
        [string]$AuditPath,

        [string]$Month = $null,

        [switch]$AllPeriods
    )

    if (-not (Test-Path -LiteralPath $AuditPath -PathType Container)) {
        return @()
    }

    $pattern = if ($AllPeriods -or [string]::IsNullOrWhiteSpace($Month)) {
        '^audit-(?<ym>\d{4}-\d{2})(?:\.part(?<part>\d{3}))?\.jsonl$'
    }
    else {
        '^audit-' + [regex]::Escape($Month) + '(?:\.part(?<part>\d{3}))?\.jsonl$'
    }

    $matched = [System.Collections.Generic.List[object]]::new()
    foreach ($file in @(Get-ChildItem -LiteralPath $AuditPath -File -Filter 'audit-*.jsonl' -ErrorAction SilentlyContinue)) {
        if ($file.Name -match $pattern) {
            $ym = if ($Matches.ContainsKey('ym')) { $Matches['ym'] } else { $Month }
            $partNum = if ($Matches.ContainsKey('part') -and -not [string]::IsNullOrWhiteSpace($Matches['part'])) { [int]$Matches['part'] } else { 1 }
            $matched.Add([PSCustomObject]@{
                FullName = $file.FullName
                Name     = $file.Name
                Month    = $ym
                Part     = $partNum
                Length   = $file.Length
                SortKey  = ('{0}|{1:D4}' -f $ym, $partNum)
            })
        }
    }

    return @($matched.ToArray() | Sort-Object SortKey)
}

function Get-LsdrAuditFilePath {
    <#
    .SYNOPSIS
        Returns the active audit file path for the current UTC month (supports segmented parts).
    .PARAMETER AuditPath
        The audit directory path.
    .PARAMETER MaxSegmentBytes
        Optional segment rotation byte threshold (default 7 MiB).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$AuditPath,

        [int]$MaxSegmentBytes = $script:AuditSegmentMaxBytes,

        [string]$Month = $null
    )

    $resolvedMonth = if ([string]::IsNullOrWhiteSpace($Month)) { [System.DateTime]::UtcNow.ToString('yyyy-MM') } else { $Month }
    $files = @(Get-LsdrAuditFiles -AuditPath $AuditPath -Month $resolvedMonth)
    if ($files.Count -eq 0) {
        return Join-Path $AuditPath "audit-$resolvedMonth.jsonl"
    }

    $latest = $files[$files.Count - 1]
    if ($MaxSegmentBytes -gt 0 -and $latest.Length -ge $MaxSegmentBytes) {
        $nextPart = $latest.Part + 1
        return Join-Path $AuditPath ('audit-{0}.part{1:D3}.jsonl' -f $resolvedMonth, $nextPart)
    }

    return $latest.FullName
}

function Enter-LsdrAuditLock {
    param(
        [Parameter(Mandatory)]
        [string]$AuditPath,

        [int]$TimeoutMs = 5000
    )

    if (-not (Test-Path -LiteralPath $AuditPath -PathType Container)) {
        $null = [System.IO.Directory]::CreateDirectory($AuditPath)
    }

    $lockPath = Join-Path $AuditPath 'audit.lock'
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        try {
            return [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        }
        catch [System.IO.IOException] {
            if ($watch.ElapsedMilliseconds -ge $TimeoutMs) {
                throw 'AuditLockTimeout: Could not acquire exclusive audit lock within timeout.'
            }
            Start-Sleep -Milliseconds 25
        }
    }
}

function Get-LsdrLastAuditEntry {
    <#
    .SYNOPSIS
        Reads the last entry from the current month's audit segments to get chain state.
        Fails closed if the last audit entry is malformed rather than silently resetting to GENESIS.
    .PARAMETER AuditPath
        The audit directory path.
    .OUTPUTS
        PSCustomObject with Sequence and EntryHash, or defaults for a new chain.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [string]$AuditPath,

        [string]$Month = $null
    )

    $resolvedMonth = if ([string]::IsNullOrWhiteSpace($Month)) { [System.DateTime]::UtcNow.ToString('yyyy-MM') } else { $Month }
    $files = @(Get-LsdrAuditFiles -AuditPath $AuditPath -Month $resolvedMonth)
    if ($files.Count -eq 0) {
        return [PSCustomObject]@{
            Sequence  = 0
            EntryHash = 'GENESIS'
        }
    }

    $lastLine = $null
    $sourceFile = $null
    for ($fIdx = $files.Count - 1; $fIdx -ge 0; $fIdx--) {
        $candidate = $files[$fIdx].FullName
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { continue }
        $lines = [System.IO.File]::ReadAllLines($candidate, [System.Text.Encoding]::UTF8)
        for ($i = $lines.Count - 1; $i -ge 0; $i--) {
            if (-not [string]::IsNullOrWhiteSpace($lines[$i])) {
                $lastLine = $lines[$i]
                $sourceFile = $candidate
                break
            }
        }
        if ($null -ne $lastLine) { break }
    }

    if ($null -eq $lastLine) {
        return [PSCustomObject]@{
            Sequence  = 0
            EntryHash = 'GENESIS'
        }
    }

    try {
        $entry = $lastLine | ConvertFrom-Json -ErrorAction Stop
        if ($null -eq $entry -or
            $null -eq $entry.PSObject.Properties['sequence'] -or
            $null -eq $entry.PSObject.Properties['entryHash'] -or
            [string]::IsNullOrWhiteSpace([string]$entry.entryHash)) {
            throw 'Missing sequence or entryHash on tail audit record.'
        }
        return [PSCustomObject]@{
            Sequence  = [int]$entry.sequence
            EntryHash = [string]$entry.entryHash
        }
    }
    catch {
        throw "AuditChainCorrupted: Last audit entry in '$sourceFile' is malformed and cannot be safely extended. ($($_.Exception.Message))"
    }
}

function Get-LsdrEntryHash {
    <#
    .SYNOPSIS
        Computes the SHA-256 hash for an audit entry.
    .PARAMETER Entry
        The audit entry object (without entryHash field).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [PSCustomObject]$Entry
    )

    $json = $Entry | ConvertTo-Json -Depth 10 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($bytes)
        return [BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

function Get-LsdrCurrentAuditUser {
    try {
        $isWindowsHost = -not $PSVersionTable.ContainsKey('Platform') -or $PSVersionTable.Platform -eq 'Win32NT'
        if ($isWindowsHost) {
            return [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        }
    }
    catch { $null = $_ }
    return [Environment]::UserName
}

function Write-LsdrAuditEntry {
    <#
    .SYNOPSIS
        Writes a hash-chained audit entry to the monthly audit log with exclusive locking and safe segmentation.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [string]$AuditPath,

        [Parameter(Mandatory)]
        [string]$Action,

        [Parameter(Mandatory)]
        [string]$Target,

        [ValidateSet('None', 'Low', 'Medium')]
        [string]$RiskLevel = 'None',

        [Parameter(Mandatory)]
        [string]$Result,

        [ValidateSet('ReadOnly', 'Operator', 'Developer')]
        [string]$Mode = 'ReadOnly',

        [bool]$IsElevated = $false,

        [string]$RunId = $null,
        [string]$ExecutionId = $null,
        [object]$Details = $null,
        [bool]$PreviewShown = $false,
        [string]$ApprovalState = $null,
        [int]$MaxSegmentBytes = $script:AuditSegmentMaxBytes
    )

    $lock = Enter-LsdrAuditLock -AuditPath $AuditPath
    try {
        # Capture UTC instant once so chain lookup and segment path stay on identical YYYY-MM across midnight boundary.
        $nowUtc = [System.DateTime]::UtcNow
        $monthKey = $nowUtc.ToString('yyyy-MM')
        $timestampUtc = $nowUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')

        $chainState = Get-LsdrLastAuditEntry -AuditPath $AuditPath -Month $monthKey
        $sequence = $chainState.Sequence + 1
        $previousHash = $chainState.EntryHash
        $userId = Get-LsdrCurrentAuditUser

        $entryForHash = [PSCustomObject]@{
            entryId       = [guid]::NewGuid().ToString()
            timestampUtc  = $timestampUtc
            sequence      = $sequence
            previousHash  = $previousHash
            userId        = $userId
            processId     = $PID
            mode          = $Mode
            isElevated    = $IsElevated
            action        = $Action
            target        = $Target
            riskLevel     = $RiskLevel
            previewShown  = $PreviewShown
            approvalState = $ApprovalState
            result        = $Result
            runId         = $RunId
            executionId   = $ExecutionId
            details       = $Details
        }

        $entryHash = Get-LsdrEntryHash -Entry $entryForHash

        $finalEntry = [PSCustomObject]@{
            entryId       = $entryForHash.entryId
            timestampUtc  = $timestampUtc
            sequence      = $sequence
            previousHash  = $previousHash
            entryHash     = $entryHash
            userId        = $userId
            processId     = $PID
            mode          = $Mode
            isElevated    = $IsElevated
            action        = $Action
            target        = $Target
            riskLevel     = $RiskLevel
            previewShown  = $PreviewShown
            approvalState = $ApprovalState
            result        = $Result
            runId         = $RunId
            executionId   = $ExecutionId
            details       = $Details
        }

        $auditFile = Get-LsdrAuditFilePath -AuditPath $AuditPath -MaxSegmentBytes $MaxSegmentBytes -Month $monthKey
        $directory = Split-Path $auditFile -Parent
        if (-not (Test-Path -LiteralPath $directory)) {
            $null = [System.IO.Directory]::CreateDirectory($directory)
        }

        $json = $finalEntry | ConvertTo-Json -Depth 10 -Compress
        $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
        $lineBytes = $utf8NoBom.GetBytes($json + [Environment]::NewLine)
        $stream = [System.IO.File]::Open($auditFile, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::Read)
        try {
            $stream.Write($lineBytes, 0, $lineBytes.Length)
            $stream.Flush($true)
        }
        finally {
            $stream.Dispose()
        }

        return $finalEntry
    }
    finally {
        $lock.Dispose()
    }
}

function Test-LsdrAuditChain {
    <#
    .SYNOPSIS
        Verifies the integrity of the current month's audit chain (across all segments) or all historical periods.
    .PARAMETER AuditPath
        The audit directory path.
    .PARAMETER AllPeriods
        Verify all monthly audit chains under AuditPath.
    .OUTPUTS
        PSCustomObject with IsValid, EntriesChecked, PeriodsChecked, SegmentsChecked, and Errors.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [string]$AuditPath,

        [switch]$AllPeriods
    )

    $errors = [System.Collections.Generic.List[string]]::new()
    $entriesChecked = 0
    $segmentsChecked = 0
    $periodsChecked = 0

    $files = @(if ($AllPeriods) {
        Get-LsdrAuditFiles -AuditPath $AuditPath -AllPeriods
    }
    else {
        $month = [System.DateTime]::UtcNow.ToString('yyyy-MM')
        Get-LsdrAuditFiles -AuditPath $AuditPath -Month $month
    })

    if ($files.Count -eq 0) {
        return [PSCustomObject]@{
            IsValid         = $true
            EntriesChecked  = 0
            PeriodsChecked  = 0
            SegmentsChecked = 0
            Errors          = @()
        }
    }

    $groups = @($files | Group-Object Month | Sort-Object Name)
    foreach ($group in $groups) {
        $periodsChecked++
        $previousHash = 'GENESIS'
        $expectedSequence = 1

        foreach ($segment in @($group.Group | Sort-Object Part)) {
            $segmentsChecked++
            $lines = [System.IO.File]::ReadAllLines($segment.FullName, [System.Text.Encoding]::UTF8)
            $lineNo = 0
            foreach ($line in $lines) {
                $lineNo++
                if ([string]::IsNullOrWhiteSpace($line)) { continue }

                try {
                    $entry = $line | ConvertFrom-Json -ErrorAction Stop
                }
                catch {
                    $errors.Add("Malformed entry in $($segment.Name) at line $lineNo")
                    $expectedSequence++
                    continue
                }

                if ($null -eq $entry -or
                    $null -eq $entry.PSObject.Properties['sequence'] -or
                    $null -eq $entry.PSObject.Properties['previousHash'] -or
                    $null -eq $entry.PSObject.Properties['entryHash']) {
                    $errors.Add("Missing required chain fields in $($segment.Name) at line $lineNo")
                    $expectedSequence++
                    continue
                }

                if ($entry.sequence -ne $expectedSequence) {
                    $errors.Add("Sequence gap in $($segment.Name): expected $expectedSequence, got $($entry.sequence)")
                }

                if ($entry.previousHash -ne $previousHash) {
                    $errors.Add("Hash chain broken in $($segment.Name) at sequence $($entry.sequence)")
                }

                $normalizedTimestamp = if ($entry.timestampUtc -is [System.DateTime]) {
                    $entry.timestampUtc.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                }
                else {
                    [string]$entry.timestampUtc
                }

                $entryForHash = [PSCustomObject]@{
                    entryId       = $entry.entryId
                    timestampUtc  = $normalizedTimestamp
                    sequence      = $entry.sequence
                    previousHash  = $entry.previousHash
                    userId        = $entry.userId
                    processId     = $entry.processId
                    mode          = $entry.mode
                    isElevated    = $entry.isElevated
                    action        = $entry.action
                    target        = $entry.target
                    riskLevel     = $entry.riskLevel
                    previewShown  = $entry.previewShown
                    approvalState = $entry.approvalState
                    result        = $entry.result
                    runId         = $entry.runId
                    executionId   = $entry.executionId
                    details       = $entry.details
                }
                $computedHash = Get-LsdrEntryHash -Entry $entryForHash
                if ($computedHash -ne $entry.entryHash) {
                    $errors.Add("Hash mismatch in $($segment.Name) at sequence $($entry.sequence): entry may be tampered")
                }

                $previousHash = $entry.entryHash
                $expectedSequence = [int]$entry.sequence + 1
                $entriesChecked++
            }
        }
    }

    return [PSCustomObject]@{
        IsValid         = ($errors.Count -eq 0)
        EntriesChecked  = $entriesChecked
        PeriodsChecked  = $periodsChecked
        SegmentsChecked = $segmentsChecked
        Errors          = $errors.ToArray()
    }
}

function Get-LsdrAuditEntries {
    <#
    .SYNOPSIS
        Returns bounded, paginated audit entries across one or all historical audit periods (newest first).
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)]
        [string]$AuditPath,

        [switch]$AllPeriods,

        [ValidateRange(1, 5000)]
        [int]$Limit = 200,

        [ValidateRange(0, 1000000)]
        [int]$Offset = 0,

        [string]$ActionFilter = $null
    )

    $files = @(if ($AllPeriods) {
        Get-LsdrAuditFiles -AuditPath $AuditPath -AllPeriods
    }
    else {
        $month = [System.DateTime]::UtcNow.ToString('yyyy-MM')
        Get-LsdrAuditFiles -AuditPath $AuditPath -Month $month
    })

    if ($files.Count -eq 0) { return @() }

    $results = [System.Collections.Generic.List[object]]::new()
    $skipped = 0
    for ($fIdx = $files.Count - 1; $fIdx -ge 0; $fIdx--) {
        $seg = $files[$fIdx]
        $lines = [System.IO.File]::ReadAllLines($seg.FullName, [System.Text.Encoding]::UTF8)
        for ($i = $lines.Count - 1; $i -ge 0; $i--) {
            if ([string]::IsNullOrWhiteSpace($lines[$i])) { continue }
            $entry = $null
            try { $entry = $lines[$i] | ConvertFrom-Json -ErrorAction Stop }
            catch { continue }
            if ($ActionFilter -and ([string]$entry.action -notlike "*$ActionFilter*")) { continue }
            if ($skipped -lt $Offset) { $skipped++; continue }
            $entry | Add-Member -NotePropertyName auditPeriod -NotePropertyValue $seg.Month -Force
            $entry | Add-Member -NotePropertyName auditSegment -NotePropertyValue $seg.Name -Force
            $results.Add($entry)
            if ($results.Count -ge $Limit) { return $results.ToArray() }
        }
    }

    return $results.ToArray()
}

Export-ModuleMember -Function @(
    'Get-LsdrAuditFiles'
    'Get-LsdrAuditFilePath'
    'Get-LsdrLastAuditEntry'
    'Get-LsdrEntryHash'
    'Write-LsdrAuditEntry'
    'Test-LsdrAuditChain'
    'Get-LsdrAuditEntries'
)
