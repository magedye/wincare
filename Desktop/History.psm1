#requires -Version 5.1
<#
.SYNOPSIS
    WinCare History & Data Management bridge over LSDR's shared SQLite HistoryStore.
.DESCRIPTION
    Provides bounded, indexed browsing, searching, filtering, reopening, comparison,
    baseline management, tagging/pinning/archiving/deletion, legacy JSON import,
    integrity checks, online backup/restore, relocation, and retention maintenance.
    Historical records never grant direct authorization for live state-changing actions.
#>
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'Settings.psm1') -DisableNameChecking -ErrorAction Stop

function Import-WinCareHistoryEngine {
    param([Parameter(Mandatory)][object]$Proof)
    foreach ($name in @('Security', 'Contracts', 'Storage', 'Audit', 'HistoryStore')) {
        Import-Module (Join-Path $Proof.Root "Core/$name.psm1") -DisableNameChecking -ErrorAction Stop
    }
}

function Get-WinCareEffectiveHistoryDbPath {
    param([string]$OverrideDbPath = $null)
    if (-not [string]::IsNullOrWhiteSpace($OverrideDbPath)) { return $OverrideDbPath }
    $prefs = Get-WinCarePreferences
    return ([string]$prefs.dataStorage.databasePath)
}

function Save-WinCareObservationToHistory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Proof,
        [Parameter(Mandatory)][string]$FeatureId,
        [Parameter(Mandatory)][object]$Response,
        [string]$DatabasePath = $null
    )

    $prefs = Get-WinCarePreferences
    if (-not $prefs.dataStorage.autoSaveHistory) { return $null }
    if ($null -eq $Response -or $null -eq $Response.result) { return $null }
    if ($FeatureId -in @('package', 'history', 'settings', 'favorites', 'action-preview', 'action-apply', 'action-history', 'diagnostic-catalog', 'management', 'open-snapshot', 'compare')) {
        return $null
    }

    Import-WinCareHistoryEngine -Proof $Proof
    $db = Get-WinCareEffectiveHistoryDbPath -OverrideDbPath $DatabasePath
    $packet = $Response.result
    $nowUtc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')

    # Case 1: LSDR Scan result (Diagnostics / Scenario)
    if ($null -ne $packet.PSObject.Properties['scan'] -and $null -ne $packet.scan) {
        $scan = $packet.scan
        return (Save-LsdrHistoryRun -DatabasePath $db -RunManifest $scan.RunManifest `
            -Findings @($scan.Findings) -Metrics @($scan.Metrics) -SourceApp 'WinCare' -RecordKind 'DiagnosticScan' -ViewName $FeatureId)
    }

    # Case 2: Inspector result
    if ($null -ne $packet.PSObject.Properties['extensions'] -and $null -ne $packet.extensions) {
        $runId = if ($null -ne $packet.PSObject.Properties['runId'] -and $packet.runId) { [string]$packet.runId } else { [guid]::NewGuid().ToString() }
        $completed = if ($null -ne $packet.PSObject.Properties['completedAtUtc']) { [string]$packet.completedAtUtc } else { $nowUtc }
        $started = if ($null -ne $packet.PSObject.Properties['startedAtUtc']) { [string]$packet.startedAtUtc } else { $completed }
        $manifest = [PSCustomObject]@{
            runId          = $runId
            hostId         = $env:COMPUTERNAME
            profile        = $FeatureId
            status         = [string]$packet.executionStatus
            dataQuality    = [string]$packet.dataQuality
            startedAtUtc   = $started
            completedAtUtc = $completed
        }
        return (Save-LsdrHistoryRun -DatabasePath $db -RunManifest $manifest `
            -Findings @($packet.findings) -Metrics @($packet.metrics) -InspectorResult $packet -SourceApp 'WinCare' -ViewName $FeatureId)
    }

    # Case 3: Native WinCare provider (system, applications, workspace, startup, tasks, services, settings, project-packages)
    if ($null -ne $packet.PSObject.Properties['records']) {
        $runId = [guid]::NewGuid().ToString()
        $completed = if ($null -ne $packet.PSObject.Properties['completedAtUtc']) { [string]$packet.completedAtUtc } else { $nowUtc }
        $covSummary = if ($null -ne $packet.PSObject.Properties['coverage']) {
            (@($packet.coverage | ForEach-Object { "$($_.Source)=$($_.Status)" }) -join '; ')
        } else { $null }
        $manifest = [PSCustomObject]@{
            runId          = $runId
            hostId         = $env:COMPUTERNAME
            profile        = $FeatureId
            status         = [string]$Response.status
            dataQuality    = if ($null -ne $packet.PSObject.Properties['dataQuality']) { [string]$packet.dataQuality } else { 'Complete' }
            startedAtUtc   = $completed
            completedAtUtc = $completed
        }
        return (Save-LsdrHistoryRun -DatabasePath $db -RunManifest $manifest `
            -Observations @($packet.records) -Payload $packet -SourceApp 'WinCare' -RecordKind "WinCare.$FeatureId" -ViewName $FeatureId -CoverageSummary $covSummary)
    }
    return $null
}

function Invoke-WinCareHistoryOperation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Proof,
        [string]$Operation = 'List',
        [string]$InputValue = '',
        [string]$OtherInput = '',
        [hashtable]$Options = @{},
        [string]$DatabasePath = $null
    )

    Import-WinCareHistoryEngine -Proof $Proof
    $db = Get-WinCareEffectiveHistoryDbPath -OverrideDbPath $DatabasePath
    $null = Initialize-LsdrHistoryStore -DatabasePath $db

    switch ($Operation) {
        'List' {
            $qParams = @{ DatabasePath = $db; Limit = 100; Offset = 0 }
            if ($Options.ContainsKey('Query') -and -not [string]::IsNullOrWhiteSpace([string]$Options.Query)) { $qParams['Query'] = [string]$Options.Query }
            if ($Options.ContainsKey('RecordKind') -and [string]$Options.RecordKind -ne 'All') { $qParams['RecordKind'] = [string]$Options.RecordKind }
            if ($Options.ContainsKey('PinnedOnly') -and [string]$Options.PinnedOnly -eq 'Yes') { $qParams['PinnedOnly'] = $true }
            if ($Options.ContainsKey('IncludeArchived') -and [string]$Options.IncludeArchived -eq 'Yes') { $qParams['IncludeArchived'] = $true }
            if ($Options.ContainsKey('Limit')) { $qParams['Limit'] = [int]$Options.Limit }
            if ($Options.ContainsKey('Offset')) { $qParams['Offset'] = [int]$Options.Offset }

            $res = Get-LsdrHistoryRuns @qParams
            $stats = Get-LsdrHistoryStats -DatabasePath $db
            $baselines = @(Get-LsdrHistoryBaselines -DatabasePath $db)

            $rows = [System.Collections.Generic.List[object]]::new()
            $rows.Add([PSCustomObject]@{
                Kind   = 'Database summary'
                Name   = "Shared History DB (SQLite $($stats.SqliteVersion))"
                Source = 'HistoryStore'
                State  = if ($stats.Exists) { 'Healthy' } else { 'New' }
                Detail = "Runs: $($stats.RunsCount) | Pinned: $($stats.PinnedCount) | Baselines: $($stats.BaselinesCount) | Size: $([Math]::Round($stats.SizeBytes / 1KB, 1)) KB"
                Id     = 'db-summary'
                Evidence = $stats
            })
            foreach ($item in @($res.Items)) {
                $label = if (-not [string]::IsNullOrWhiteSpace([string]$item.display_name)) { [string]$item.display_name } else { "$($item.record_kind) ($($item.profile))" }
                $flags = @()
                if ($item.IsPinned) { $flags += 'Pinned' }
                if ($item.IsArchived) { $flags += 'Archived' }
                $flagText = if ($flags.Count -gt 0) { ' [' + ($flags -join ', ') + ']' } else { '' }
                $rows.Add([PSCustomObject]@{
                    Kind       = 'Historical run'
                    Name       = "$label$flagText"
                    Source     = [string]$item.source_app
                    State      = [string]$item.status
                    Detail     = "$($item.observed_utc) | Findings: $($item.findings_count) | Metrics: $($item.metrics_count) | Records: $($item.records_count)"
                    Id         = [string]$item.run_id
                    ObservedUtc = [string]$item.observed_utc
                    RecordKind = [string]$item.record_kind
                    IsPinned   = $item.IsPinned
                    IsArchived = $item.IsArchived
                    IsHistorical = $true
                    Evidence   = $item
                })
            }
            foreach ($bm in $baselines) {
                $rows.Add([PSCustomObject]@{
                    Kind       = 'Named baseline'
                    Name       = [string]$bm.name
                    Source     = 'HistoryStore'
                    State      = 'Protected'
                    Detail     = "Run $($bm.run_id) | Created $($bm.created_utc) | Scope $($bm.scope_key)"
                    Id         = [string]$bm.run_id
                    BaselineId = [string]$bm.baseline_id
                    IsHistorical = $true
                    Evidence   = $bm
                })
            }
            return [PSCustomObject]@{ status = 'Completed'; records = $rows.ToArray(); totalCount = $res.TotalCount; stats = $stats }
        }
        'Open' {
            if ([string]::IsNullOrWhiteSpace($InputValue)) { throw 'Select a historical run ID to open.' }
            $detail = Get-LsdrHistoryRunDetail -DatabasePath $db -RunId $InputValue.Trim()
            if ($null -eq $detail) { throw 'Selected historical run was not found.' }
            $rows = [System.Collections.Generic.List[object]]::new()
            $rows.Add([PSCustomObject]@{
                Kind         = 'Historical snapshot'
                Name         = "Saved observation ($($detail.Run.record_kind))"
                Source       = [string]$detail.Run.source_app
                State        = [string]$detail.Run.status
                Detail       = "Observed: $($detail.Run.observed_utc) | Quality: $($detail.Run.data_quality) | Historical read-only record (never authorizes live mutations)."
                Id           = [string]$detail.Run.run_id
                IsHistorical = $true
                Evidence     = $detail.Run
            })
            foreach ($f in @($detail.Findings)) {
                $rows.Add([PSCustomObject]@{ Kind = 'Historical finding'; Name = [string]$f.title; Source = [string]$f.module_id; State = [string]$f.severity; Detail = [string]$f.summary; IsHistorical = $true; Evidence = $f })
            }
            foreach ($m in @($detail.Metrics)) {
                $rows.Add([PSCustomObject]@{ Kind = 'Historical metric'; Name = [string]$m.name; Source = 'HistoryStore'; State = 'Recorded'; Detail = "$($m.value_text) $($m.unit)"; IsHistorical = $true; Evidence = $m })
            }
            foreach ($o in @($detail.Observations)) {
                $rows.Add([PSCustomObject]@{ Kind = [string]$o.obs_kind; Name = [string]$o.name; Source = [string]$o.source; State = [string]$o.state; Detail = if ($o.detail) { [string]$o.detail } else { [string]$o.numeric_value_text }; IsHistorical = $true; Evidence = $o })
            }
            return [PSCustomObject]@{ status = 'Completed'; records = $rows.ToArray(); detail = $detail }
        }
        'Compare' {
            if ([string]::IsNullOrWhiteSpace($InputValue) -or [string]::IsNullOrWhiteSpace($OtherInput)) {
                throw 'Select two historical runs to compare.'
            }
            $before = Get-LsdrHistoryRunDetail -DatabasePath $db -RunId $InputValue.Trim()
            $after = Get-LsdrHistoryRunDetail -DatabasePath $db -RunId $OtherInput.Trim()
            if ($null -eq $before -or $null -eq $after) { throw 'One or both selected historical runs were not found.' }
            if ($before.Run.record_kind -cne $after.Run.record_kind) {
                throw "Incompatible historical comparison: '$($before.Run.record_kind)' vs '$($after.Run.record_kind)'."
            }
            $rows = [System.Collections.Generic.List[object]]::new()
            $rows.Add([PSCustomObject]@{
                Kind   = 'Historical comparison'
                Name   = "$($before.Run.record_kind): $($before.Run.observed_utc) -> $($after.Run.observed_utc)"
                Source = 'HistoryStore'
                State  = 'Compatible'
                Detail = "Before findings: $($before.Findings.Count), After: $($after.Findings.Count) | Before observations: $($before.Observations.Count), After: $($after.Observations.Count)"
                Evidence = [PSCustomObject]@{ BeforeRunId = $before.Run.run_id; AfterRunId = $after.Run.run_id; Kind = $before.Run.record_kind }
            })
            # Compare findings by rule_id + target_key
            $bKeys = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($f in @($before.Findings)) { $null = $bKeys.Add("$($f.rule_id)|$($f.target_key)") }
            $aKeys = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($f in @($after.Findings)) { $null = $aKeys.Add("$($f.rule_id)|$($f.target_key)") }
            foreach ($f in @($after.Findings)) {
                $k = "$($f.rule_id)|$($f.target_key)"
                $chg = if ($bKeys.Contains($k)) { 'Persistent' } else { 'New' }
                $rows.Add([PSCustomObject]@{ Kind = "Finding ($chg)"; Name = [string]$f.title; Source = [string]$f.rule_id; State = $chg; Detail = [string]$f.summary; Evidence = $f })
            }
            foreach ($f in @($before.Findings)) {
                $k = "$($f.rule_id)|$($f.target_key)"
                if (-not $aKeys.Contains($k)) {
                    $rows.Add([PSCustomObject]@{ Kind = 'Finding (Resolved)'; Name = [string]$f.title; Source = [string]$f.rule_id; State = 'Resolved'; Detail = [string]$f.summary; Evidence = $f })
                }
            }
            # Compare numeric metrics
            $bmMap = @{}
            foreach ($m in @($before.Metrics)) { $bmMap["$($m.metric_id)|$($m.target_key)"] = $m }
            foreach ($m in @($after.Metrics)) {
                $mk = "$($m.metric_id)|$($m.target_key)"
                if ($bmMap.ContainsKey($mk) -and $null -ne $m.value_num -and $null -ne $bmMap[$mk].value_num) {
                    $delta = [Math]::Round(([double]$m.value_num - [double]$bmMap[$mk].value_num), 4)
                    if ($delta -ne 0) {
                        $rows.Add([PSCustomObject]@{ Kind = 'Metric delta'; Name = [string]$m.name; Source = [string]$m.metric_id; State = if ($delta -gt 0) { "+$delta" } else { "$delta" }; Detail = "$($bmMap[$mk].value_text) -> $($m.value_text) $($m.unit)"; Evidence = [PSCustomObject]@{ Before = $bmMap[$mk]; After = $m; Delta = $delta } })
                    }
                }
            }
            # Compare observations by obs_kind + name
            $bObs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($o in @($before.Observations)) { $null = $bObs.Add("$($o.obs_kind)|$($o.name)") }
            $aObs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($o in @($after.Observations)) { $null = $aObs.Add("$($o.obs_kind)|$($o.name)") }
            foreach ($o in @($after.Observations | Select-Object -First 200)) {
                if (-not $bObs.Contains("$($o.obs_kind)|$($o.name)")) {
                    $rows.Add([PSCustomObject]@{ Kind = 'Observation added'; Name = [string]$o.name; Source = [string]$o.obs_kind; State = 'Added'; Detail = [string]$o.detail; Evidence = $o })
                }
            }
            foreach ($o in @($before.Observations | Select-Object -First 200)) {
                if (-not $aObs.Contains("$($o.obs_kind)|$($o.name)")) {
                    $rows.Add([PSCustomObject]@{ Kind = 'Observation removed'; Name = [string]$o.name; Source = [string]$o.obs_kind; State = 'Removed'; Detail = [string]$o.detail; Evidence = $o })
                }
            }
            return [PSCustomObject]@{ status = 'Completed'; records = $rows.ToArray() }
        }
        'Pin' {
            $ok = Set-LsdrHistoryRecordMetadata -DatabasePath $db -RunId $InputValue.Trim() -Pinned $true -Confirm:$false
            return [PSCustomObject]@{ status = if ($ok) { 'Completed' } else { 'Failed' }; records = @([PSCustomObject]@{ Kind = 'History metadata'; Name = $InputValue.Trim(); Source = 'HistoryStore'; State = if ($ok) { 'Pinned' } else { 'NotFound' }; Detail = 'Record pinned and protected from retention deletion.' }) }
        }
        'Unpin' {
            $ok = Set-LsdrHistoryRecordMetadata -DatabasePath $db -RunId $InputValue.Trim() -Pinned $false -Confirm:$false
            return [PSCustomObject]@{ status = if ($ok) { 'Completed' } else { 'Failed' }; records = @([PSCustomObject]@{ Kind = 'History metadata'; Name = $InputValue.Trim(); Source = 'HistoryStore'; State = if ($ok) { 'Unpinned' } else { 'NotFound' }; Detail = 'Record unpinned.' }) }
        }
        'Archive' {
            $ok = Set-LsdrHistoryRecordMetadata -DatabasePath $db -RunId $InputValue.Trim() -Archived $true -Confirm:$false
            return [PSCustomObject]@{ status = if ($ok) { 'Completed' } else { 'Failed' }; records = @([PSCustomObject]@{ Kind = 'History metadata'; Name = $InputValue.Trim(); Source = 'HistoryStore'; State = if ($ok) { 'Archived' } else { 'NotFound' }; Detail = 'Record archived.' }) }
        }
        'Unarchive' {
            $ok = Set-LsdrHistoryRecordMetadata -DatabasePath $db -RunId $InputValue.Trim() -Archived $false -Confirm:$false
            return [PSCustomObject]@{ status = if ($ok) { 'Completed' } else { 'Failed' }; records = @([PSCustomObject]@{ Kind = 'History metadata'; Name = $InputValue.Trim(); Source = 'HistoryStore'; State = if ($ok) { 'Active' } else { 'NotFound' }; Detail = 'Record restored from archive.' }) }
        }
        'Annotate' {
            $p = @{ DatabasePath = $db; RunId = $InputValue.Trim(); Confirm = $false }
            if ($Options.ContainsKey('DisplayName')) { $p['DisplayName'] = [string]$Options.DisplayName }
            if ($Options.ContainsKey('Notes')) { $p['Notes'] = [string]$Options.Notes }
            if ($Options.ContainsKey('Tags')) { $p['Tags'] = @(([string]$Options.Tags).Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
            $ok = Set-LsdrHistoryRecordMetadata @p
            return [PSCustomObject]@{ status = if ($ok) { 'Completed' } else { 'Failed' }; records = @([PSCustomObject]@{ Kind = 'History metadata'; Name = $InputValue.Trim(); Source = 'HistoryStore'; State = if ($ok) { 'Updated' } else { 'NotFound' }; Detail = 'Record name, notes, or tags updated.' }) }
        }
        'Baseline' {
            $bmName = if ([string]::IsNullOrWhiteSpace($OtherInput)) { 'Baseline-' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmm') } else { $OtherInput.Trim() }
            $bm = Save-LsdrHistoryBaseline -DatabasePath $db -Name $bmName -RunId $InputValue.Trim()
            return [PSCustomObject]@{ status = 'Completed'; records = @([PSCustomObject]@{ Kind = 'Named baseline'; Name = $bm.Name; Source = 'HistoryStore'; State = 'Saved'; Detail = "Baseline saved and pinned for run $($bm.RunId)."; Evidence = $bm }) }
        }
        'Delete' {
            $del = Remove-LsdrHistoryRun -DatabasePath $db -RunId $InputValue.Trim() -Confirm:$false
            return [PSCustomObject]@{ status = if ($del.Deleted) { 'Completed' } else { 'Blocked' }; records = @([PSCustomObject]@{ Kind = 'History deletion'; Name = $InputValue.Trim(); Source = 'HistoryStore'; State = $del.Reason; Detail = if ($del.Deleted) { 'Historical record permanently removed from database.' } else { "Deletion refused: $($del.Reason)." } }) }
        }
        'Integrity' {
            $ic = Test-LsdrHistoryIntegrity -DatabasePath $db
            return [PSCustomObject]@{ status = if ($ic.IsValid) { 'Completed' } else { 'Failed' }; records = @([PSCustomObject]@{ Kind = 'Database integrity'; Name = $ic.DatabasePath; Source = 'SQLite'; State = $ic.IntegrityCheck; Detail = "Valid=$($ic.IsValid) | Schema v$($ic.SchemaVersion) | FK issues=$($ic.ForeignKeyIssues)"; Evidence = $ic }) }
        }
        'Backup' {
            $prefs = Get-WinCarePreferences
            $dest = if (-not [string]::IsNullOrWhiteSpace($InputValue)) { $InputValue } else { Join-Path $prefs.dataStorage.backupDirectory ("lsdr-history-" + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss') + '.db') }
            $bk = Backup-LsdrHistoryStore -DatabasePath $db -DestinationPath $dest
            return [PSCustomObject]@{ status = 'Completed'; records = @([PSCustomObject]@{ Kind = 'Database backup'; Name = [IO.Path]::GetFileName($bk.BackupPath); Source = 'HistoryStore'; State = 'Verified'; Detail = "SHA-256: $($bk.Sha256) | Size: $($bk.SizeBytes) bytes. Historical DB backup only (native audit/recovery custody stored separately)."; Evidence = $bk }) }
        }
        'Restore' {
            if ([string]::IsNullOrWhiteSpace($InputValue)) { throw 'Select a verified SQLite backup file to restore.' }
            $rs = Restore-LsdrHistoryStore -BackupPath $InputValue -DatabasePath $db -Confirm:$false
            return [PSCustomObject]@{ status = 'Completed'; records = @([PSCustomObject]@{ Kind = 'Database restore'; Name = $rs.DatabasePath; Source = 'HistoryStore'; State = 'Restored'; Detail = $rs.Notice; Evidence = $rs }) }
        }
        'ImportLegacy' {
            $sources = @()
            if (-not [string]::IsNullOrWhiteSpace($InputValue)) {
                $sources = @($InputValue)
            }
            else {
                $local = Get-WinCareLocalAppDataPath
                foreach ($cand in @((Join-Path $local 'LSDR'), (Join-Path $local 'WinCare\LSDR'), (Join-Path $local 'WinCare\Actions-v1'))) {
                    if (Test-Path -LiteralPath $cand -PathType Container) { $sources += $cand }
                }
            }
            $rows = [System.Collections.Generic.List[object]]::new()
            foreach ($src in $sources) {
                $imp = Import-LsdrLegacyHistory -LegacyDataRoot $src -DatabasePath $db -SourceApp 'WinCare.LegacyImport'
                $rows.Add([PSCustomObject]@{ Kind = 'Legacy import'; Name = $src; Source = 'HistoryStore'; State = 'Completed'; Detail = "Imported runs: $($imp.ImportedRuns), Skipped duplicates: $($imp.SkippedDuplicates), Baselines: $($imp.ImportedBaselines), Actions: $($imp.ImportedActions). Original files preserved."; Evidence = $imp })
            }
            return [PSCustomObject]@{ status = 'Completed'; records = $rows.ToArray() }
        }
        'Retention' {
            $prefs = Get-WinCarePreferences
            $ret = Invoke-LsdrHistoryRetention -DatabasePath $db -RetentionDays ([int]$prefs.dataStorage.retentionDays) -MaxRecords ([int]$prefs.dataStorage.maxUnprotectedRuns) -Confirm:$false
            return [PSCustomObject]@{ status = 'Completed'; records = @([PSCustomObject]@{ Kind = 'History retention'; Name = $db; Source = 'HistoryStore'; State = 'Completed'; Detail = "Pruned $($ret.DeletedRuns) unprotected run(s); preserved $($ret.ProtectedRuns) pinned/baseline run(s)."; Evidence = $ret }) }
        }
        default { throw "Unsupported history operation: $Operation" }
    }
}

Export-ModuleMember -Function Get-WinCareEffectiveHistoryDbPath,Save-WinCareObservationToHistory,Invoke-WinCareHistoryOperation
