#requires -Version 5.1
<#
.SYNOPSIS
    D04 - Disk Latency and Reliability diagnostic module.
.DESCRIPTION
    Reports capacity and latency, bounded read-only volume storage summaries,
    and target-aware remediation guidance. Never deletes or modifies files.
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
$moduleId = 'LSDR.DIAG.DiskHealth'
$moduleVersion = '1.0.0'

$thresholds = $inputData.thresholds
$medFreePct = 15; $highFreePct = 8; $medFreeGB = 20; $highFreeGB = 10; $medLatMs = 50; $highLatMs = 100
if ($thresholds -and ($null -ne $thresholds.PSObject.Properties['disk'])) {
    $d = $thresholds.disk
    if (($null -ne $d.PSObject.Properties['mediumFreePercent'])) { $medFreePct = $d.mediumFreePercent }
    if (($null -ne $d.PSObject.Properties['highFreePercent'])) { $highFreePct = $d.highFreePercent }
    if (($null -ne $d.PSObject.Properties['mediumFreeGB'])) { $medFreeGB = $d.mediumFreeGB }
    if (($null -ne $d.PSObject.Properties['highFreeGB'])) { $highFreeGB = $d.highFreeGB }
    if (($null -ne $d.PSObject.Properties['mediumLatencyMs'])) { $medLatMs = $d.mediumLatencyMs }
    if (($null -ne $d.PSObject.Properties['highLatencyMs'])) { $highLatMs = $d.highLatencyMs }
}
$quickMode = $false
if (($null -ne $inputData.PSObject.Properties['parameters']) -and $null -ne $inputData.parameters) {
    if ($null -ne $inputData.parameters.PSObject.Properties['quickMode']) { $quickMode = [bool]$inputData.parameters.quickMode }
}
$safeTempMinimumAgeHours = 24
if ($null -ne $inputData.PSObject.Properties['safeTempMinimumAgeHours'] -and $inputData.safeTempMinimumAgeHours) {
    $safeTempMinimumAgeHours = [Math]::Max(1, [int]$inputData.safeTempMinimumAgeHours)
}

$metrics = [System.Collections.Generic.List[object]]::new()
$findings = [System.Collections.Generic.List[object]]::new()
$warnings = [System.Collections.Generic.List[object]]::new()
$errors = [System.Collections.Generic.List[object]]::new()
$dataQuality = 'Complete'

function Get-LsdrSafeRelativePath {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$FullName)

    $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\')
    $full = [System.IO.Path]::GetFullPath($FullName)
    $relative = if ($full.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        $full.Substring($rootFull.Length).TrimStart('\')
    }
    else { [System.IO.Path]::GetFileName($full) }
    if ([string]::IsNullOrWhiteSpace($relative)) { return '(root)' }
    $segments = $relative.Split([char[]]@('\', '/'), [System.StringSplitOptions]::RemoveEmptyEntries)
    for ($i = 0; $i -lt $segments.Count; $i++) {
        if ($i + 1 -lt $segments.Count -and $segments[$i] -ieq 'Users') {
            $next = $segments[$i + 1]
            if ($next -inotmatch '^(Public|Default|Default User|All Users|WDAGUtilityAccount)$') {
                $segments[$i + 1] = '<user>'
                $i++
            }
        }
        elseif ($segments[$i] -imatch '^(Administrator|Default|Public)$' -and $i -gt 0 -and $segments[$i - 1] -ieq 'Users') {
            $null = $segments[$i]
        }
    }
    return ($segments -join '\')
}

function Get-LsdrVolumeStorageSummary {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$Drive,
        [int]$MaxEntries = 3000,
        [int]$MaxMilliseconds = 1500,
        [int]$MaxDepth = 3
    )

    $root = if ($Drive.EndsWith('\')) { $Drive } else { "$Drive\" }
    $summary = [PSCustomObject]@{
        drive = $Drive; root = $root; coverage = 'Complete'; dataQuality = 'Complete'; truncated = $false
        visitedEntries = 0; fileCount = 0; directoryCount = 0; observedBytes = 0L
        skippedAccessDenied = 0; skippedReparse = 0; depthLimited = $false
        elapsedMs = 0; maxEntries = $MaxEntries; maxMilliseconds = $MaxMilliseconds; maxDepth = $MaxDepth
        observationClass = 'ObservedReadOnly'
        topDirectories = @(); largestFiles = @()
        categories = [PSCustomObject]@{ virtualMachineStorage = [PSCustomObject]@{ files = 0; bytes = 0L }; developmentArtifacts = [PSCustomObject]@{ files = 0; bytes = 0L }; applicationCaches = [PSCustomObject]@{ files = 0; bytes = 0L } }
    }
    if (-not (Test-Path -LiteralPath $root -PathType Container)) {
        $summary.coverage = 'Unavailable'; $summary.dataQuality = 'Unavailable'; $summary.truncated = $true
        return $summary
    }

    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    $topMap = @{}
    $largest = [System.Collections.Generic.List[object]]::new()
    $queue = [System.Collections.Generic.Queue[object]]::new()
    $queue.Enqueue([PSCustomObject]@{ path = $root; depth = 0 })
    $vmExtensions = @('.vmdk', '.vhd', '.vhdx', '.vdi', '.qcow2', '.ova', '.ovf', '.vmx', '.vmsn', '.vmss', '.nvram')
    $devDirNames = @('node_modules', '.venv', 'venv', '__pycache__', '.pytest_cache', '.git', '.cache', 'target', 'dist', 'build', 'obj', 'bin', '.gradle', '.nuget', '.m2', 'packages')
    $visited = 0
    $stop = $false

    while ($queue.Count -gt 0 -and -not $stop) {
        if ($visited -ge $MaxEntries -or $stopwatch.ElapsedMilliseconds -ge $MaxMilliseconds) {
            $summary.truncated = $true
            break
        }
        $item = $queue.Dequeue()
        $dirInfo = $null
        try { $dirInfo = [System.IO.DirectoryInfo]::new($item.path) } catch { $summary.skippedAccessDenied++; continue }
        if (-not $dirInfo.Exists) { continue }
        $isRoot = ($item.depth -eq 0)
        if (-not $isRoot -and (($dirInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
            $summary.skippedReparse++
            continue
        }
        $visited++
        $summary.directoryCount++
        try {
            foreach ($file in $dirInfo.EnumerateFiles()) {
                if ($visited -ge $MaxEntries -or $stopwatch.ElapsedMilliseconds -ge $MaxMilliseconds) { $summary.truncated = $true; $stop = $true; break }
                if (($file.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { $summary.skippedReparse++; $visited++; continue }
                $visited++
                $summary.visitedEntries = $visited
                $summary.fileCount++
                $length = [long]$file.Length
                $summary.observedBytes += $length
                $relative = Get-LsdrSafeRelativePath -Root $root -FullName $file.FullName
                $parts = $relative.Split('\')
                $top = if ($parts.Count -gt 1) { $parts[0] } else { '(root files)' }
                if (-not $topMap.ContainsKey($top)) { $topMap[$top] = [PSCustomObject]@{ name = $top; files = 0; observedBytes = 0L } }
                $topMap[$top].files++
                $topMap[$top].observedBytes += $length

                $ext = $file.Extension.ToLowerInvariant()
                if ($vmExtensions -contains $ext) {
                    $summary.categories.virtualMachineStorage.files++
                    $summary.categories.virtualMachineStorage.bytes += $length
                }
                $hasDevSegment = $false
                foreach ($seg in $parts) { if ($seg -iin $devDirNames) { $hasDevSegment = $true; break } }
                if ($hasDevSegment) {
                    $summary.categories.developmentArtifacts.files++
                    $summary.categories.developmentArtifacts.bytes += $length
                }
                $lowerRelative = $relative.ToLowerInvariant()
                if ($lowerRelative -match '(^|\\)temp\\|appdata\\local\\temp\\|softwaredistribution\\download\\|inetcache\\|\\cache\\|microsoft\\windows\\inetcache') {
                    $summary.categories.applicationCaches.files++
                    $summary.categories.applicationCaches.bytes += $length
                }
                $largest.Add([PSCustomObject]@{ relativePath = $relative; sizeBytes = $length; topDirectory = $top })
            }
        }
        catch [System.UnauthorizedAccessException] {
            $summary.skippedAccessDenied++
        }
        catch {
            $summary.skippedAccessDenied++
        }
        if ($stop) { break }
        if ($item.depth -ge $MaxDepth) {
            try {
                foreach ($sub in $dirInfo.EnumerateDirectories()) {
                    if (($sub.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { $summary.skippedReparse++ } else { $summary.depthLimited = $true }
                }
            }
            catch { $summary.skippedAccessDenied++ }
            continue
        }
        try {
            foreach ($subDir in $dirInfo.EnumerateDirectories()) {
                if (($subDir.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { $summary.skippedReparse++; continue }
                $queue.Enqueue([PSCustomObject]@{ path = $subDir.FullName; depth = $item.depth + 1 })
            }
        }
        catch [System.UnauthorizedAccessException] { $summary.skippedAccessDenied++ }
        catch { $summary.skippedAccessDenied++ }
    }

    $stopwatch.Stop()
    $summary.visitedEntries = $visited
    $summary.elapsedMs = [int]$stopwatch.ElapsedMilliseconds
    $summary.topDirectories = @($topMap.Values | Sort-Object @{ Expression = { $_.observedBytes }; Descending = $true } | Select-Object -First 10 | ForEach-Object {
            [PSCustomObject]@{ name = $_.name; files = $_.files; observedBytes = [long]$_.observedBytes; observedMB = [math]::Round($_.observedBytes / 1MB, 1) }
        })
    $summary.largestFiles = @($largest | Sort-Object sizeBytes -Descending | Select-Object -First 10 | ForEach-Object {
            [PSCustomObject]@{ relativePath = $_.relativePath; sizeBytes = [long]$_.sizeBytes; sizeMB = [math]::Round($_.sizeBytes / 1MB, 1); topDirectory = $_.topDirectory }
        })
    if ($summary.truncated -or $summary.depthLimited -or $summary.skippedAccessDenied -gt 0) {
        $summary.coverage = 'Limited'
        $summary.dataQuality = 'Partial'
    }
    return $summary
}

function Get-LsdrSafeTempReclaimEstimate {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [AllowNull()][string]$TempRoot,
        [int]$MinAgeHours = 24,
        [int]$MaxFiles = 5000,
        [int]$MaxMilliseconds = 1500
    )

    $result = [PSCustomObject]@{
        root = $TempRoot; minAgeHours = $MinAgeHours; observationClass = 'EstimatedBeforeRemediation'
        estimatedReclaimableBytes = 0L; estimatedReclaimableFileCount = 0
        truncated = $false; dataQuality = 'Complete'; elapsedMs = 0; method = 'Read-only sum of eligible files older than minimum age under %TEMP%; no files deleted'
    }
    if ([string]::IsNullOrWhiteSpace($TempRoot)) { $result.dataQuality = 'Unavailable'; $result.truncated = $true; return $result }
    $rootFull = [System.IO.Path]::GetFullPath($TempRoot)
    if (-not (Test-Path -LiteralPath $rootFull -PathType Container)) { $result.dataQuality = 'Unavailable'; $result.truncated = $true; return $result }
    try {
        $driveRoot = [System.IO.Path]::GetPathRoot($rootFull)
        if ([System.IO.DriveInfo]::new($driveRoot).DriveType -eq [System.IO.DriveType]::Network) { $result.dataQuality = 'Unavailable'; $result.truncated = $true; return $result }
        $rootItem = Get-Item -LiteralPath $rootFull -Force -ErrorAction Stop
        if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { $result.dataQuality = 'Unavailable'; $result.truncated = $true; return $result }
    }
    catch { $result.dataQuality = 'Unavailable'; $result.truncated = $true; return $result }

    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    $cutoff = $startedAtUtc.AddHours(-$MinAgeHours)
    $queue = [System.Collections.Generic.Queue[string]]::new()
    $queue.Enqueue($rootFull)
    $seen = 0
    $bytes = 0L
    $eligible = 0
    while ($queue.Count -gt 0) {
        if ($seen -ge $MaxFiles -or $stopwatch.ElapsedMilliseconds -ge $MaxMilliseconds) { $result.truncated = $true; break }
        $current = $queue.Dequeue()
        $dirInfo = $null
        try { $dirInfo = [System.IO.DirectoryInfo]::new($current) } catch { continue }
        if (-not $dirInfo.Exists) { continue }
        try {
            foreach ($file in $dirInfo.EnumerateFiles()) {
                if ($seen -ge $MaxFiles -or $stopwatch.ElapsedMilliseconds -ge $MaxMilliseconds) { $result.truncated = $true; break }
                if (($file.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                $seen++
                if ($file.LastWriteTimeUtc -lt $cutoff) {
                    $eligible++
                    $bytes += [long]$file.Length
                }
            }
            foreach ($sub in $dirInfo.EnumerateDirectories()) {
                if (($sub.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                $queue.Enqueue($sub.FullName)
            }
        }
        catch { $null = $_.Exception }
        if ($result.truncated) { break }
    }
    $stopwatch.Stop()
    $result.elapsedMs = [int]$stopwatch.ElapsedMilliseconds
    $result.estimatedReclaimableBytes = [long]$bytes
    $result.estimatedReclaimableFileCount = $eligible
    if ($result.truncated) { $result.dataQuality = 'Partial' }
    return $result
}

try {
    $tempRoot = $null
    $tempRootVolume = $null
    try {
        $tempRoot = [System.IO.Path]::GetFullPath($env:TEMP)
        $tempRootVolume = [System.IO.Path]::GetPathRoot($tempRoot).TrimEnd('\')
    }
    catch {
        $tempRoot = $null
        $tempRootVolume = $null
    }
    $tempEstimate = $null

    $disks = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DriveType=3"
    foreach ($disk in $disks) {
        $sizeGB = [math]::Round($disk.Size / 1GB, 1)
        $freeGB = [math]::Round($disk.FreeSpace / 1GB, 1)
        $freePct = if ($disk.Size -gt 0) { [math]::Round(($disk.FreeSpace / $disk.Size) * 100, 1) } else { 0 }

        $metrics.Add([PSCustomObject]@{ metricId = "disk.capacity.free.gb.$($disk.DeviceID)"; name = "Free Space $($disk.DeviceID)"; value = $freeGB; unit = 'GB'; aggregation = 'Instant'; targetKey = $disk.DeviceID; dataQuality = 'Complete'; sampleStartUtc = $null; sampleEndUtc = $null; referenceRange = $null; sensitivity = 'Low' })
        $metrics.Add([PSCustomObject]@{ metricId = "disk.capacity.free.percent.$($disk.DeviceID)"; name = "Free % $($disk.DeviceID)"; value = $freePct; unit = 'Percent'; aggregation = 'Instant'; targetKey = $disk.DeviceID; dataQuality = 'Complete'; sampleStartUtc = $null; sampleEndUtc = $null; referenceRange = $null; sensitivity = 'Low' })

        $capacitySeverity = $null
        if ($freePct -le $highFreePct -or $freeGB -le $highFreeGB) { $capacitySeverity = 'High' }
        elseif ($freePct -le $medFreePct -or $freeGB -le $medFreeGB) { $capacitySeverity = 'Medium' }
        if ($null -eq $capacitySeverity) { continue }

        $isTempVolume = ($null -ne $tempRootVolume -and ($disk.DeviceID.TrimEnd('\') -ieq $tempRootVolume))
        $storageSummary = $null
        $summaryText = 'Storage summary not requested in quick mode.'
        if (-not $quickMode) {
            $storageSummary = Get-LsdrVolumeStorageSummary -Drive $disk.DeviceID -MaxEntries 3000 -MaxMilliseconds 1500 -MaxDepth 3
            $topDirsText = @($storageSummary.topDirectories | Select-Object -First 3 | ForEach-Object { "$($_.name) ($($_.observedMB) MB observed in $($_.files) files)" }) -join ', '
            $catParts = @(
                "VM storage=$($storageSummary.categories.virtualMachineStorage.files) files/$([math]::Round($storageSummary.categories.virtualMachineStorage.bytes / 1GB, 2)) GB"
                "dev artifacts=$($storageSummary.categories.developmentArtifacts.files) files/$([math]::Round($storageSummary.categories.developmentArtifacts.bytes / 1GB, 2)) GB"
                "app caches/temp=$($storageSummary.categories.applicationCaches.files) files/$([math]::Round($storageSummary.categories.applicationCaches.bytes / 1GB, 2)) GB"
            ) -join '; '
            $summaryText = "Read-only observed summary ($($storageSummary.coverage); $($storageSummary.visitedEntries) entries bounded at $($storageSummary.maxEntries) entries/$($storageSummary.maxMilliseconds) ms): top directories: $(if ($topDirsText) { $topDirsText } else { 'none measured' }); categories: $catParts"
            $metrics.Add([PSCustomObject]@{
                    metricId = "disk.volume.storage.summary.$($disk.DeviceID)"; name = "Storage Summary $($disk.DeviceID)"
                    value = ($storageSummary | ConvertTo-Json -Depth 8 -Compress); unit = 'List'; aggregation = 'State'; targetKey = $disk.DeviceID
                    dataQuality = $storageSummary.dataQuality; sampleStartUtc = $null; sampleEndUtc = $startedAtStr
                    referenceRange = $null; sensitivity = 'Moderate'
                    extensions = [PSCustomObject]@{
                        observationClass = 'ObservedReadOnly'; coverage = $storageSummary.coverage
                        truncated = $storageSummary.truncated; depthLimited = $storageSummary.depthLimited
                        visitedEntries = $storageSummary.visitedEntries; elapsedMs = $storageSummary.elapsedMs
                        maxEntries = $storageSummary.maxEntries; maxMilliseconds = $storageSummary.maxMilliseconds
                        skippedAccessDenied = $storageSummary.skippedAccessDenied; skippedReparse = $storageSummary.skippedReparse
                    }
                })
            if ($storageSummary.dataQuality -ne 'Complete') { $dataQuality = 'Partial' }
            if ($storageSummary.coverage -notin @('Complete', 'Limited')) { $dataQuality = 'Partial' }
        }

        $estimatedBytes = $null
        $estimatedFiles = $null
        if ($isTempVolume) {
            if ($null -eq $tempEstimate) {
                $tempEstimate = Get-LsdrSafeTempReclaimEstimate -TempRoot $tempRoot -MinAgeHours $safeTempMinimumAgeHours
            }
            $estimatedBytes = [long]$tempEstimate.estimatedReclaimableBytes
            $estimatedFiles = [int]$tempEstimate.estimatedReclaimableFileCount
            if ($tempEstimate.dataQuality -ne 'Complete') { $dataQuality = 'Partial' }
        }
        $estimatedMB = if ($null -ne $estimatedBytes) { [math]::Round(([double]$estimatedBytes / 1MB), 1) } else { $null }

        $suggested = @()
        $recommendation = ''
        if ($isTempVolume) {
            $suggested = @('LSDR.REM.ClearSafeTempFiles')
            $recommendation = "Drive $($disk.DeviceID) has $freeGB GB observed free. Estimated reclaimable space from current-user temp ($tempRoot) for files older than ${safeTempMinimumAgeHours}h: $estimatedMB MB (estimate only; no files were deleted and actual reclaimed space can differ). Clearing safe temp files affects only volume $tempRootVolume; review storage summaries for other volumes separately."
        }
        else {
            $suggested = @()
            $recommendation = "Drive $($disk.DeviceID) has $freeGB GB observed free. Current-user temp cleanup affects only $tempRootVolume and cannot reclaim space on $($disk.DeviceID). Review the read-only storage summary for the affected volume (top directories, large files, VM storage, development artifacts) and choose a volume-specific manual action."
        }

        $evidenceList = [System.Collections.Generic.List[object]]::new()
        $evidenceList.Add([PSCustomObject]@{ evidenceType = 'Metric'; source = $moduleId; label = 'Free Space'; value = $freeGB; unit = 'GB'; targetKey = $disk.DeviceID; observedAtUtc = $startedAtStr; summary = "$freeGB GB observed free of $sizeGB GB ($freePct%)"; sensitivity = 'Low' })
        if ($null -ne $storageSummary) {
            $evidenceList.Add([PSCustomObject]@{ evidenceType = 'File'; source = $moduleId; label = 'Storage Summary (Read-Only)'; value = $storageSummary.visitedEntries; unit = 'Entries'; targetKey = $disk.DeviceID; observedAtUtc = $startedAtStr; summary = $summaryText; sensitivity = 'Moderate' })
        }
        if ($isTempVolume -and $null -ne $estimatedBytes) {
            $evidenceList.Add([PSCustomObject]@{ evidenceType = 'File'; source = $moduleId; label = 'Estimated Reclaimable Temp Space'; value = $estimatedMB; unit = 'MB'; targetKey = $disk.DeviceID; observedAtUtc = $startedAtStr; summary = "Estimated (not reclaimed): $estimatedMB MB across $estimatedFiles eligible file(s) under $tempRoot older than ${safeTempMinimumAgeHours}h; $($tempEstimate.method)"; sensitivity = 'Moderate' })
        }

        $possibleCauses = @('User data growth', 'Application caches or temporary files', 'Large files')
        if ($null -ne $storageSummary) {
            if ($storageSummary.categories.virtualMachineStorage.files -gt 0) { $possibleCauses += 'Virtual-machine storage files observed on the volume' }
            if ($storageSummary.categories.developmentArtifacts.files -gt 0) { $possibleCauses += 'Development artifacts observed on the volume' }
            if ($storageSummary.categories.applicationCaches.files -gt 0) { $possibleCauses += 'Application cache or temporary files observed on the volume' }
        }

        $extensions = [PSCustomObject]@{
            assertionType = 'Direct observation'
            affectedVolume = $disk.DeviceID
            affectedPath = if ($isTempVolume) { $tempRoot } else { "$($disk.DeviceID)\" }
            remediationCanAffectVolume = [bool]$isTempVolume
            tempRootPath = $tempRoot
            tempRootVolume = $tempRootVolume
            isTempRootVolume = [bool]$isTempVolume
            observationClasses = 'Observed free space; Estimated reclaimable temp space; Observed read-only storage summary'
            estimatedReclaimableBytes = $estimatedBytes
            estimatedReclaimableMB = $estimatedMB
            estimatedReclaimableFileCount = $estimatedFiles
            estimatedReclaimableMethod = if ($isTempVolume) { $tempEstimate.method } else { $null }
            estimatedReclaimableDataQuality = if ($isTempVolume) { $tempEstimate.dataQuality } else { $null }
            actuallyReclaimedBytes = $null
            storageSummary = $storageSummary
        }

        if ($capacitySeverity -eq 'High') {
            $findings.Add([PSCustomObject]@{
                    findingId = [guid]::NewGuid().ToString(); ruleId = 'DISK.Capacity.High'
                    moduleId = $moduleId; category = 'Disk'; targetKey = $disk.DeviceID
                    status = 'Finding'; severity = 'High'; confidence = 'High'
                    dataQuality = if ($null -ne $storageSummary -and $storageSummary.dataQuality -ne 'Complete') { 'Partial' } else { 'Complete' }
                    title = "Critically low disk space on $($disk.DeviceID)"
                    summary = "Drive $($disk.DeviceID) has $freeGB GB observed free ($freePct%). System stability and updates may be affected."
                    evidence = $evidenceList.ToArray()
                    possibleCauses = $possibleCauses; likelyCause = $null
                    temporalContext = $null; recommendation = $recommendation
                    suggestedRemediationIds = $suggested; references = @()
                    extensions = $extensions
                })
        }
        else {
            $findings.Add([PSCustomObject]@{
                    findingId = [guid]::NewGuid().ToString(); ruleId = 'DISK.Capacity.Medium'
                    moduleId = $moduleId; category = 'Disk'; targetKey = $disk.DeviceID
                    status = 'Finding'; severity = 'Medium'; confidence = 'High'
                    dataQuality = if ($null -ne $storageSummary -and $storageSummary.dataQuality -ne 'Complete') { 'Partial' } else { 'Complete' }
                    title = "Low disk space on $($disk.DeviceID)"
                    summary = "Drive $($disk.DeviceID) has $freeGB GB observed free ($freePct%)."
                    evidence = $evidenceList.ToArray()
                    possibleCauses = $possibleCauses; likelyCause = $null
                    temporalContext = $null; recommendation = $recommendation
                    suggestedRemediationIds = $suggested; references = @()
                    extensions = $extensions
                })
        }
    }

    # Disk latency (quick sample)
    try {
        $latCounter = Get-Counter -Counter '\PhysicalDisk(_Total)\Avg. Disk sec/Read' -SampleInterval 1 -MaxSamples 3 -ErrorAction Stop
        $avgLatMs = [math]::Round(($latCounter.CounterSamples | ForEach-Object { $_.CookedValue * 1000 } | Measure-Object -Average).Average, 1)
        $metrics.Add([PSCustomObject]@{ metricId = 'disk.latency.read.ms'; name = 'Avg Read Latency'; value = $avgLatMs; unit = 'Milliseconds'; aggregation = 'Average'; targetKey = 'Host'; dataQuality = 'Complete'; sampleStartUtc = $null; sampleEndUtc = $null; referenceRange = $null; sensitivity = 'Low' })

        if ($avgLatMs -ge $highLatMs) {
            $findings.Add([PSCustomObject]@{
                    findingId = [guid]::NewGuid().ToString(); ruleId = 'DISK.Latency.High'
                    moduleId = $moduleId; category = 'Disk'; targetKey = 'Host'
                    status = 'Finding'; severity = 'High'; confidence = 'Medium'
                    dataQuality = 'Complete'; title = 'High disk read latency detected'
                    summary = "Average read latency is $avgLatMs ms (threshold: $highLatMs ms). Storage performance is degraded."
                    evidence = @([PSCustomObject]@{ evidenceType = 'Counter'; source = $moduleId; label = 'Read Latency'; value = $avgLatMs; unit = 'ms'; targetKey = 'Host'; observedAtUtc = $startedAtStr; summary = "Avg: $avgLatMs ms"; sensitivity = 'Low'; counterPath = '\PhysicalDisk(_Total)\Avg. Disk sec/Read' })
                    possibleCauses = @('Failing drive', 'High I/O contention', 'Fragmented HDD', 'Paging pressure'); likelyCause = $null
                    temporalContext = $null; recommendation = 'Check for I/O-heavy processes and drive health events.'
                    suggestedRemediationIds = @(); references = @()
                    extensions = [PSCustomObject]@{ assertionType = 'Direct observation' }
                })
        }
        elseif ($avgLatMs -ge $medLatMs) {
            $findings.Add([PSCustomObject]@{
                    findingId = [guid]::NewGuid().ToString(); ruleId = 'DISK.Latency.Medium'
                    moduleId = $moduleId; category = 'Disk'; targetKey = 'Host'
                    status = 'Finding'; severity = 'Medium'; confidence = 'Low'
                    dataQuality = 'Complete'; title = 'Elevated disk read latency detected'
                    summary = "Average read latency is $avgLatMs ms (medium threshold: $medLatMs ms)."
                    evidence = @([PSCustomObject]@{ evidenceType = 'Counter'; source = $moduleId; label = 'Read Latency'; value = $avgLatMs; unit = 'ms'; targetKey = 'Host'; observedAtUtc = $startedAtStr; summary = "Avg: $avgLatMs ms"; sensitivity = 'Low'; counterPath = '\PhysicalDisk(_Total)\Avg. Disk sec/Read' })
                    possibleCauses = @('Background I/O activity', 'Fragmented HDD', 'Aging drive'); likelyCause = $null
                    temporalContext = $null; recommendation = 'Monitor for sustained elevated latency or correlate with reported slowness.'
                    suggestedRemediationIds = @(); references = @()
                    extensions = [PSCustomObject]@{ assertionType = 'Direct observation' }
                })
        }
    }
    catch {
        $dataQuality = 'Partial'
        $warnings.Add([PSCustomObject]@{ code = 'DiskCounterUnavailable'; message = 'Could not read disk latency counters' })
        $metrics.Add([PSCustomObject]@{ metricId = 'disk.latency.read.ms'; name = 'Avg Read Latency'; value = 'Unknown'; unit = 'Milliseconds'; aggregation = 'Average'; targetKey = 'Host'; dataQuality = 'Unavailable'; sampleStartUtc = $null; sampleEndUtc = $null; referenceRange = $null; sensitivity = 'Low' })
    }
}
catch {
    $dataQuality = 'Partial'
    $errors.Add([PSCustomObject]@{ code = 'DiskError'; message = $_.Exception.Message })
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
