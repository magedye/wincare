#requires -Version 5.1
<#
.SYNOPSIS
    LSDR Comparison - Two-run comparison and baseline management.
.DESCRIPTION
    Compares findings (by ruleId + targetKey) and numeric metrics (excluding booleans)
    between two runs or against a saved baseline, with size and path safety checks.
#>
Set-StrictMode -Version Latest

function Read-LsdrComparisonRows {
    param(
        [string]$Path,
        [int]$MaxBytes = 16777216
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    if (Get-Command -Name 'Test-LsdrPathSafe' -ErrorAction SilentlyContinue) {
        if (-not (Test-LsdrPathSafe -Path $Path -MustExist)) {
            throw "Unsafe comparison source path: $Path"
        }
    }
    $info = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($info.Length -gt $MaxBytes) {
        throw "Comparison file exceeds byte limit ($($info.Length) > $MaxBytes): $Path"
    }
    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($raw)) { return }
    $document = $raw | ConvertFrom-Json
    # Windows PowerShell emits a JSON array as one pipeline object.
    foreach ($row in $document) {
        if ($null -ne $row) { $row }
    }
}

function Get-LsdrFindingIdentityKey {
    param([Parameter(Mandatory)][object]$Finding)
    $ruleId = if ($null -ne $Finding.PSObject.Properties['ruleId']) { [string]$Finding.ruleId } else { '' }
    $targetKey = if ($null -ne $Finding.PSObject.Properties['targetKey']) { [string]$Finding.targetKey } else { '' }
    if ([string]::IsNullOrWhiteSpace($targetKey)) {
        return $ruleId
    }
    return "$ruleId|$targetKey"
}

function Test-LsdrNumericValue {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value -or $Value -is [bool]) { return $false }
    return (
        $Value -is [byte] -or $Value -is [sbyte] -or
        $Value -is [int16] -or $Value -is [uint16] -or
        $Value -is [int32] -or $Value -is [uint32] -or
        $Value -is [int64] -or $Value -is [uint64] -or
        $Value -is [single] -or $Value -is [double] -or
        $Value -is [decimal]
    )
}

function Compare-LsdrRun {
    <#
    .SYNOPSIS
        Compares two run results by findings (ruleId + targetKey) and metrics.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [string]$BaselineRunPath,

        [Parameter(Mandatory)]
        [string]$CurrentRunPath
    )

    $baselineFindings = @(Read-LsdrComparisonRows -Path (Join-Path $BaselineRunPath 'findings.json'))
    $currentFindings = @(Read-LsdrComparisonRows -Path (Join-Path $CurrentRunPath 'findings.json'))
    $baselineMetrics = @(Read-LsdrComparisonRows -Path (Join-Path $BaselineRunPath 'metrics.json'))
    $currentMetrics = @(Read-LsdrComparisonRows -Path (Join-Path $CurrentRunPath 'metrics.json'))

    $newFindings = [System.Collections.Generic.List[object]]::new()
    $resolvedFindings = [System.Collections.Generic.List[object]]::new()
    $persistentFindings = [System.Collections.Generic.List[object]]::new()

    $baselineKeySet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($f in $baselineFindings) {
        if ($f.status -eq 'Finding') { $null = $baselineKeySet.Add((Get-LsdrFindingIdentityKey -Finding $f)) }
    }
    $currentKeySet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($f in $currentFindings) {
        if ($f.status -eq 'Finding') { $null = $currentKeySet.Add((Get-LsdrFindingIdentityKey -Finding $f)) }
    }

    foreach ($f in $currentFindings) {
        if ($f.status -ne 'Finding') { continue }
        $key = Get-LsdrFindingIdentityKey -Finding $f
        if (-not $baselineKeySet.Contains($key)) {
            $newFindings.Add($f)
        }
        else {
            $persistentFindings.Add($f)
        }
    }

    foreach ($f in $baselineFindings) {
        if ($f.status -ne 'Finding') { continue }
        $key = Get-LsdrFindingIdentityKey -Finding $f
        if (-not $currentKeySet.Contains($key)) {
            $resolvedFindings.Add($f)
        }
    }

    # Index baseline metrics for O(N + M) lookup.
    $baselineMetricMap = @{}
    foreach ($bm in $baselineMetrics) {
        $bKey = "$($bm.metricId)|$($bm.targetKey)"
        if (-not $baselineMetricMap.ContainsKey($bKey)) {
            $baselineMetricMap[$bKey] = $bm
        }
    }

    $metricComparisons = [System.Collections.Generic.List[object]]::new()
    foreach ($cm in $currentMetrics) {
        $key = "$($cm.metricId)|$($cm.targetKey)"
        if ($baselineMetricMap.ContainsKey($key)) {
            $bm = $baselineMetricMap[$key]
            $delta = $null
            if ((Test-LsdrNumericValue -Value $cm.value) -and (Test-LsdrNumericValue -Value $bm.value)) {
                try { $delta = [double]$cm.value - [double]$bm.value } catch { $delta = $null }
            }
            $metricComparisons.Add([PSCustomObject]@{
                metricId      = $cm.metricId
                targetKey     = $cm.targetKey
                name          = $cm.name
                unit          = $cm.unit
                baselineValue = $bm.value
                currentValue  = $cm.value
                delta         = $delta
                status        = 'Compatible'
            })
        }
        else {
            $metricComparisons.Add([PSCustomObject]@{
                metricId      = $cm.metricId
                targetKey     = $cm.targetKey
                name          = $cm.name
                unit          = $cm.unit
                baselineValue = $null
                currentValue  = $cm.value
                delta         = $null
                status        = 'New'
            })
        }
    }

    return [PSCustomObject]@{
        comparedAtUtc      = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        baselineRunPath    = $BaselineRunPath
        currentRunPath     = $CurrentRunPath
        newFindings        = $newFindings.ToArray()
        resolvedFindings   = $resolvedFindings.ToArray()
        persistentFindings = $persistentFindings.ToArray()
        metricComparisons  = $metricComparisons.ToArray()
        summary            = [PSCustomObject]@{
            newCount        = $newFindings.Count
            resolvedCount   = $resolvedFindings.Count
            persistentCount = $persistentFindings.Count
            metricsCompared = $metricComparisons.Count
        }
    }
}

function Save-LsdrBaseline {
    <#
    .SYNOPSIS
        Saves the current run as a named baseline with local path safety validation.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$RunPath,

        [Parameter(Mandatory)]
        [string]$BaselinePath,

        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9_-]+$')]
        [string]$BaselineName
    )

    if (Get-Command -Name 'Test-LsdrPathSafe' -ErrorAction SilentlyContinue) {
        if (-not (Test-LsdrPathSafe -Path $RunPath -MustExist)) {
            throw "Unsafe source run path: $RunPath"
        }
        if (-not (Test-LsdrPathSafe -Path $BaselinePath)) {
            throw "Unsafe baseline root path: $BaselinePath"
        }
    }

    $baselineId = "$BaselineName-$([System.DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss'))"
    $targetDir = Join-Path $BaselinePath $baselineId

    if (-not (Test-Path -LiteralPath $targetDir)) {
        $null = New-Item -ItemType Directory -Path $targetDir -Force
    }

    foreach ($file in @('findings.json', 'metrics.json', 'run.json')) {
        $src = Join-Path $RunPath $file
        if (Test-Path -LiteralPath $src -PathType Leaf) {
            Copy-Item -LiteralPath $src -Destination (Join-Path $targetDir $file) -Force
        }
    }

    return $targetDir
}

Export-ModuleMember -Function @(
    'Compare-LsdrRun'
    'Save-LsdrBaseline'
)
