#requires -Version 5.1
<#
.SYNOPSIS
    LSDR HistoryStore - Authoritative shared SQLite historical persistence API.
.DESCRIPTION
    Shared embedded local SQLite database used by both standalone LSDR/Inspector
    and WinCare through a versioned, transactional, parameterized storage API.
    Backed by OS-native System32\winsqlite3.dll via Core\Bin\Lsdr.Sqlite.dll.
    Native JSONL audit chains and DPAPI recovery records remain authoritative;
    SQLite maintains validated indexes and references without ever reviving
    consumed approvals or overwriting native custody files.
#>
Set-StrictMode -Version Latest

foreach ($dep in @('Security', 'Contracts', 'Storage', 'Audit')) {
    $depPath = Join-Path $PSScriptRoot ($dep + '.psm1')
    if (Test-Path -LiteralPath $depPath -PathType Leaf) {
        Import-Module $depPath -ErrorAction Stop
    }
}

$script:HistorySchemaVersion = 1
$script:SqliteAdapterLoaded = $false

function Import-LsdrSqliteAdapter {
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    if ($script:SqliteAdapterLoaded -and ('Lsdr.Sqlite.SqliteConnection' -as [type])) {
        return $true
    }

    $repoRoot = Split-Path $PSScriptRoot -Parent
    $dllPath = Join-Path $PSScriptRoot 'Bin\Lsdr.Sqlite.dll'
    if (-not (Test-LsdrPathSafe -Path $dllPath -ApprovedRoot $repoRoot -MustExist)) {
        throw "SQLite adapter assembly is missing or unsafe: $dllPath"
    }

    $null = [System.Reflection.Assembly]::LoadFrom($dllPath)
    if (-not ('Lsdr.Sqlite.SqliteConnection' -as [type])) {
        throw 'Failed to load Lsdr.Sqlite.SqliteConnection from Core\Bin\Lsdr.Sqlite.dll.'
    }
    $script:SqliteAdapterLoaded = $true
    return $true
}

function Get-LsdrSqliteProviderInfo {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    $null = Import-LsdrSqliteAdapter
    $dllPath = Join-Path $PSScriptRoot 'Bin\Lsdr.Sqlite.dll'
    $winSqlite = Join-Path ([Environment]::SystemDirectory) 'winsqlite3.dll'
    return [PSCustomObject]@{
        ProviderName    = 'Lsdr.Sqlite (winsqlite3.dll)'
        SqliteVersion   = [Lsdr.Sqlite.SqliteConnection]::GetLibraryVersion()
        AdapterPath     = $dllPath
        AdapterSha256   = (Get-FileHash -LiteralPath $dllPath -Algorithm SHA256).Hash.ToLowerInvariant()
        NativeLibrary   = $winSqlite
        SchemaVersion   = $script:HistorySchemaVersion
    }
}

function Get-LsdrHistoryDatabasePath {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null
    )

    if (-not [string]::IsNullOrWhiteSpace($DatabasePath)) {
        $full = [System.IO.Path]::GetFullPath($DatabasePath)
        if (-not (Test-LsdrPathSafe -Path $full)) {
            throw "Unsafe database path: $DatabasePath"
        }
        return $full
    }

    $root = if (-not [string]::IsNullOrWhiteSpace($DataRoot)) {
        [System.IO.Path]::GetFullPath($DataRoot)
    }
    elseif (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        Join-Path $env:LOCALAPPDATA 'LSDR'
    }
    else {
        Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'LSDR'
    }

    if (-not (Test-LsdrPathSafe -Path $root)) {
        throw "Unsafe history data root: $root"
    }
    return (Join-Path (Join-Path $root 'History') 'lsdr-history.db')
}

function Open-LsdrHistoryConnection {
    param(
        [Parameter(Mandatory)][string]$DatabasePath,
        [switch]$ReadOnly
    )

    $null = Import-LsdrSqliteAdapter
    if (-not (Test-LsdrPathSafe -Path $DatabasePath)) {
        throw "Unsafe database path: $DatabasePath"
    }
    $parent = Split-Path $DatabasePath -Parent
    if (-not $ReadOnly -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
        $null = [System.IO.Directory]::CreateDirectory($parent)
    }
    return [Lsdr.Sqlite.SqliteConnection]::new($DatabasePath, [bool]$ReadOnly, 5000)
}

function ConvertFrom-LsdrDbRow {
    param([Parameter(Mandatory)][System.Collections.Generic.Dictionary[string, object]]$Row)
    $ht = [ordered]@{}
    foreach ($kv in $Row.GetEnumerator()) {
        $ht[$kv.Key] = $kv.Value
    }
    return [PSCustomObject]$ht
}

function Initialize-LsdrHistoryStore {
    <#
    .SYNOPSIS
        Initializes the shared SQLite historical database and applies versioned schema migrations.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null
    )

    $dbPath = Get-LsdrHistoryDatabasePath -DataRoot $DataRoot -DatabasePath $DatabasePath
    $conn = Open-LsdrHistoryConnection -DatabasePath $dbPath
    try {
        $conn.BeginImmediate()
        try {
            $null = $conn.ExecuteNonQuery(@'
CREATE TABLE IF NOT EXISTS schema_migrations (
    version INTEGER PRIMARY KEY,
    applied_utc TEXT NOT NULL,
    description TEXT NOT NULL
);
'@, $null)

            $currentVersionObj = $conn.ExecuteScalar('SELECT COALESCE(MAX(version), 0) FROM schema_migrations;', $null)
            $currentVersion = if ($null -ne $currentVersionObj) { [int]$currentVersionObj } else { 0 }

            if ($currentVersion -lt 1) {
                $ddlStatements = @(
@'
CREATE TABLE IF NOT EXISTS runs (
    run_id TEXT PRIMARY KEY,
    source_app TEXT NOT NULL,
    record_kind TEXT NOT NULL,
    view_name TEXT,
    profile TEXT,
    scenario TEXT,
    host_id TEXT NOT NULL,
    observed_utc TEXT NOT NULL,
    completed_utc TEXT,
    status TEXT NOT NULL,
    data_quality TEXT NOT NULL,
    coverage_summary TEXT,
    findings_count INTEGER NOT NULL DEFAULT 0,
    metrics_count INTEGER NOT NULL DEFAULT 0,
    records_count INTEGER NOT NULL DEFAULT 0,
    display_name TEXT,
    notes TEXT,
    tags_json TEXT NOT NULL DEFAULT '[]',
    pinned INTEGER NOT NULL DEFAULT 0,
    archived INTEGER NOT NULL DEFAULT 0,
    source_hash TEXT,
    import_provenance TEXT,
    manifest_json TEXT,
    payload_json TEXT,
    created_utc TEXT NOT NULL,
    updated_utc TEXT NOT NULL
);
'@,
@'
CREATE TABLE IF NOT EXISTS findings (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    run_id TEXT NOT NULL REFERENCES runs(run_id) ON DELETE CASCADE,
    finding_id TEXT,
    rule_id TEXT NOT NULL,
    module_id TEXT,
    category TEXT,
    target_key TEXT,
    status TEXT,
    severity TEXT,
    confidence TEXT,
    title TEXT,
    summary TEXT,
    observed_utc TEXT
);
'@,
@'
CREATE TABLE IF NOT EXISTS metrics (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    run_id TEXT NOT NULL REFERENCES runs(run_id) ON DELETE CASCADE,
    metric_id TEXT NOT NULL,
    target_key TEXT,
    name TEXT,
    value_text TEXT,
    value_num REAL,
    unit TEXT,
    observed_utc TEXT
);
'@,
@'
CREATE TABLE IF NOT EXISTS observations (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    run_id TEXT NOT NULL REFERENCES runs(run_id) ON DELETE CASCADE,
    obs_kind TEXT NOT NULL,
    name TEXT,
    source TEXT,
    state TEXT,
    stable_id TEXT,
    detail TEXT,
    numeric_value_text TEXT,
    attribution_confidence TEXT,
    observed_utc TEXT,
    raw_json TEXT
);
'@,
@'
CREATE TABLE IF NOT EXISTS baselines (
    baseline_id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    run_id TEXT NOT NULL REFERENCES runs(run_id) ON DELETE RESTRICT,
    host_id TEXT,
    scope_key TEXT,
    notes TEXT,
    created_utc TEXT NOT NULL
);
'@,
@'
CREATE TABLE IF NOT EXISTS action_references (
    reference_id TEXT PRIMARY KEY,
    action_id TEXT NOT NULL,
    status TEXT NOT NULL,
    risk_level TEXT,
    approval_state TEXT,
    audit_period TEXT,
    audit_segment TEXT,
    audit_sequence INTEGER,
    entry_hash TEXT,
    recovery_id TEXT,
    recovery_state TEXT,
    observed_utc TEXT NOT NULL,
    summary TEXT
);
'@,
@'
CREATE TABLE IF NOT EXISTS report_metadata (
    report_id TEXT PRIMARY KEY,
    run_id TEXT REFERENCES runs(run_id) ON DELETE SET NULL,
    format TEXT NOT NULL,
    output_path TEXT,
    sha256 TEXT,
    created_utc TEXT NOT NULL
);
'@,
                    'CREATE INDEX IF NOT EXISTS idx_runs_observed ON runs(observed_utc DESC);',
                    'CREATE INDEX IF NOT EXISTS idx_runs_kind_host ON runs(record_kind, host_id, observed_utc DESC);',
                    'CREATE INDEX IF NOT EXISTS idx_runs_flags ON runs(pinned, archived, observed_utc DESC);',
                    'CREATE INDEX IF NOT EXISTS idx_runs_hash ON runs(source_hash);',
                    'CREATE INDEX IF NOT EXISTS idx_findings_run_rule ON findings(run_id, rule_id, target_key);',
                    'CREATE INDEX IF NOT EXISTS idx_metrics_run_id ON metrics(run_id, metric_id);',
                    'CREATE INDEX IF NOT EXISTS idx_obs_run_kind ON observations(run_id, obs_kind);',
                    'CREATE INDEX IF NOT EXISTS idx_obs_name ON observations(obs_kind, name);',
                    'CREATE INDEX IF NOT EXISTS idx_action_refs_period ON action_references(audit_period, observed_utc DESC);',
                    'CREATE INDEX IF NOT EXISTS idx_action_refs_recovery ON action_references(recovery_id, recovery_state);'
                )

                foreach ($stmt in $ddlStatements) {
                    $null = $conn.ExecuteNonQuery($stmt, $null)
                }

                $null = $conn.ExecuteNonQuery(
                    'INSERT INTO schema_migrations(version, applied_utc, description) VALUES(@v, @ts, @desc);',
                    @{ v = 1; ts = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ'); desc = 'Initial LSDR/WinCare shared historical schema' }
                )
            }

            $conn.Commit()
        }
        catch {
            try { $conn.Rollback() } catch { $null = $_ }
            throw
        }

        return [PSCustomObject]@{
            DatabasePath  = $dbPath
            SchemaVersion = $script:HistorySchemaVersion
            SqliteVersion = [Lsdr.Sqlite.SqliteConnection]::GetLibraryVersion()
            Initialized   = $true
        }
    }
    finally {
        $conn.Dispose()
    }
}

function Save-LsdrHistoryRun {
    <#
    .SYNOPSIS
        Transactionally persists a diagnostic, Inspector, SRUM, or WinCare observation run
        with normalized findings, metrics, and observations into the shared SQLite database.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null,
        [Parameter(Mandatory)][PSCustomObject]$RunManifest,
        [object[]]$Findings = @(),
        [object[]]$Metrics = @(),
        [object[]]$Observations = @(),
        [object]$InspectorResult = $null,
        [object]$Payload = $null,
        [string]$SourceApp = 'LSDR',
        [string]$RecordKind = 'DiagnosticScan',
        [string]$ViewName = $null,
        [string]$CoverageSummary = $null,
        [string]$DisplayName = $null,
        [string]$Notes = $null,
        [string[]]$Tags = @(),
        [switch]$Pinned,
        [string]$SourceHash = $null,
        [string]$ImportProvenance = $null
    )

    $init = Initialize-LsdrHistoryStore -DataRoot $DataRoot -DatabasePath $DatabasePath
    $dbPath = $init.DatabasePath
    $nowUtc = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')

    $runId = if ($null -ne $RunManifest.PSObject.Properties['runId'] -and -not [string]::IsNullOrWhiteSpace([string]$RunManifest.runId)) {
        [string]$RunManifest.runId
    } else { [guid]::NewGuid().ToString() }

    $hostId = if ($null -ne $RunManifest.PSObject.Properties['hostId'] -and -not [string]::IsNullOrWhiteSpace([string]$RunManifest.hostId)) {
        [string]$RunManifest.hostId
    } else { $env:COMPUTERNAME }

    $observedUtc = if ($null -ne $RunManifest.PSObject.Properties['startedAtUtc'] -and -not [string]::IsNullOrWhiteSpace([string]$RunManifest.startedAtUtc)) {
        [string]$RunManifest.startedAtUtc
    } else { $nowUtc }

    $completedUtc = if ($null -ne $RunManifest.PSObject.Properties['completedAtUtc'] -and -not [string]::IsNullOrWhiteSpace([string]$RunManifest.completedAtUtc)) {
        [string]$RunManifest.completedAtUtc
    } else { $observedUtc }

    $profileVal = if ($null -ne $RunManifest.PSObject.Properties['profile']) { [string]$RunManifest.profile } else { $null }
    $scenarioVal = if ($null -ne $RunManifest.PSObject.Properties['scenario']) { [string]$RunManifest.scenario } else { $null }
    $statusVal = if ($null -ne $RunManifest.PSObject.Properties['status'] -and -not [string]::IsNullOrWhiteSpace([string]$RunManifest.status)) { [string]$RunManifest.status } else { 'Completed' }
    $qualityVal = if ($null -ne $RunManifest.PSObject.Properties['dataQuality'] -and -not [string]::IsNullOrWhiteSpace([string]$RunManifest.dataQuality)) { [string]$RunManifest.dataQuality } else { 'Complete' }

    $effectiveView = $ViewName
    $effectiveKind = $RecordKind
    $effectiveCoverage = $CoverageSummary
    $effectivePayload = if ($null -ne $Payload) { $Payload } elseif ($null -ne $InspectorResult) { $InspectorResult } else {
        [PSCustomObject]@{ RunManifest = $RunManifest; Findings = @($Findings); Metrics = @($Metrics); Observations = @($Observations) }
    }

    # Extract normalized observations from InspectorResult if provided and Observations not explicitly supplied.
    $obsList = [System.Collections.Generic.List[object]]::new()
    foreach ($o in @($Observations)) {
        if ($null -ne $o) { $obsList.Add($o) }
    }

    if ($null -ne $InspectorResult -and $null -ne $InspectorResult.PSObject.Properties['extensions'] -and
        $null -ne $InspectorResult.extensions -and $null -ne $InspectorResult.extensions.PSObject.Properties['inspector']) {
        $ins = $InspectorResult.extensions.inspector
        if ([string]::IsNullOrWhiteSpace($effectiveView) -and $null -ne $ins.PSObject.Properties['view']) {
            $effectiveView = [string]$ins.view
        }
        if ($effectiveKind -eq 'DiagnosticScan') {
            $effectiveKind = if ($effectiveView -eq 'Srum') { 'SrumImport' } else { "Inspector.$effectiveView" }
        }
        if ($null -ne $InspectorResult.PSObject.Properties['dataQuality']) {
            $qualityVal = [string]$InspectorResult.dataQuality
        }
        if ($null -ne $ins.PSObject.Properties['coverage'] -and [string]::IsNullOrWhiteSpace($effectiveCoverage)) {
            $covParts = @($ins.coverage | ForEach-Object { "$($_.Source)=$($_.Status)" })
            $effectiveCoverage = ($covParts -join '; ')
        }
        if ($obsList.Count -eq 0 -and $null -ne $ins.PSObject.Properties['data'] -and $null -ne $ins.data) {
            $dataObj = $ins.data
            if ($null -ne $dataObj.PSObject.Properties['records']) {
                foreach ($rec in @($dataObj.records | Select-Object -First 2000)) {
                    $obsList.Add($rec)
                }
            }
            if ($null -ne $dataObj.PSObject.Properties['srum'] -and $null -ne $dataObj.srum) {
                $srumObj = $dataObj.srum
                foreach ($bucket in @('Applications', 'Daily', 'Hourly')) {
                    if ($null -ne $srumObj.PSObject.Properties[$bucket] -and $null -ne $srumObj.$bucket) {
                        foreach ($row in @($srumObj.$bucket | Select-Object -First 1000)) {
                            $obsList.Add($row)
                        }
                    }
                }
            }
        }
    }

    # Apply mandatory secret redaction before persisting JSON payloads.
    $redactedManifest = Protect-LsdrObject -InputObject $RunManifest
    $redactedPayload = Protect-LsdrObject -InputObject $effectivePayload
    $manifestJson = $redactedManifest | ConvertTo-Json -Depth 16 -Compress
    $payloadJson = $redactedPayload | ConvertTo-Json -Depth 20 -Compress
    if ([System.Text.Encoding]::UTF8.GetByteCount($payloadJson) -gt 16777216) {
        $payloadJson = ([PSCustomObject]@{ truncated = $true; reason = 'Payload exceeded 16 MiB storage cap'; runId = $runId } | ConvertTo-Json -Compress)
    }

    $tagsJson = if (@($Tags).Count -eq 0) { '[]' } else { ConvertTo-Json -InputObject @($Tags) -Compress }
    $findingsArr = @($Findings | Where-Object { $null -ne $_ })
    $metricsArr = @($Metrics | Where-Object { $null -ne $_ })

    $conn = Open-LsdrHistoryConnection -DatabasePath $dbPath
    try {
        $conn.BeginImmediate()
        try {
            $existing = $conn.ExecuteScalar('SELECT run_id FROM runs WHERE run_id = @id;', @{ id = $runId })
            if ($null -ne $existing) {
                $null = $conn.ExecuteNonQuery(@'
UPDATE runs SET
    source_app = @source_app, record_kind = @record_kind, view_name = @view_name,
    profile = @profile, scenario = @scenario, host_id = @host_id,
    observed_utc = @observed_utc, completed_utc = @completed_utc,
    status = @status, data_quality = @data_quality, coverage_summary = @coverage_summary,
    findings_count = @findings_count, metrics_count = @metrics_count, records_count = @records_count,
    display_name = COALESCE(@display_name, display_name),
    notes = COALESCE(@notes, notes),
    source_hash = COALESCE(@source_hash, source_hash),
    import_provenance = COALESCE(@import_provenance, import_provenance),
    manifest_json = @manifest_json, payload_json = @payload_json, updated_utc = @updated_utc
WHERE run_id = @run_id;
'@, @{
                    run_id            = $runId
                    source_app        = $SourceApp
                    record_kind       = $effectiveKind
                    view_name         = $effectiveView
                    profile           = $profileVal
                    scenario          = $scenarioVal
                    host_id           = $hostId
                    observed_utc      = $observedUtc
                    completed_utc     = $completedUtc
                    status            = $statusVal
                    data_quality      = $qualityVal
                    coverage_summary  = $effectiveCoverage
                    findings_count    = $findingsArr.Count
                    metrics_count     = $metricsArr.Count
                    records_count     = $obsList.Count
                    display_name      = $DisplayName
                    notes             = $Notes
                    source_hash       = $SourceHash
                    import_provenance = $ImportProvenance
                    manifest_json     = $manifestJson
                    payload_json      = $payloadJson
                    updated_utc       = $nowUtc
                })
                $null = $conn.ExecuteNonQuery('DELETE FROM findings WHERE run_id = @id;', @{ id = $runId })
                $null = $conn.ExecuteNonQuery('DELETE FROM metrics WHERE run_id = @id;', @{ id = $runId })
                $null = $conn.ExecuteNonQuery('DELETE FROM observations WHERE run_id = @id;', @{ id = $runId })
            }
            else {
                $null = $conn.ExecuteNonQuery(@'
INSERT INTO runs (
    run_id, source_app, record_kind, view_name, profile, scenario, host_id,
    observed_utc, completed_utc, status, data_quality, coverage_summary,
    findings_count, metrics_count, records_count, display_name, notes, tags_json,
    pinned, archived, source_hash, import_provenance, manifest_json, payload_json,
    created_utc, updated_utc
) VALUES (
    @run_id, @source_app, @record_kind, @view_name, @profile, @scenario, @host_id,
    @observed_utc, @completed_utc, @status, @data_quality, @coverage_summary,
    @findings_count, @metrics_count, @records_count, @display_name, @notes, @tags_json,
    @pinned, 0, @source_hash, @import_provenance, @manifest_json, @payload_json,
    @created_utc, @updated_utc
);
'@, @{
                    run_id            = $runId
                    source_app        = $SourceApp
                    record_kind       = $effectiveKind
                    view_name         = $effectiveView
                    profile           = $profileVal
                    scenario          = $scenarioVal
                    host_id           = $hostId
                    observed_utc      = $observedUtc
                    completed_utc     = $completedUtc
                    status            = $statusVal
                    data_quality      = $qualityVal
                    coverage_summary  = $effectiveCoverage
                    findings_count    = $findingsArr.Count
                    metrics_count     = $metricsArr.Count
                    records_count     = $obsList.Count
                    display_name      = $DisplayName
                    notes             = $Notes
                    tags_json         = $tagsJson
                    pinned            = if ($Pinned) { 1 } else { 0 }
                    source_hash       = $SourceHash
                    import_provenance = $ImportProvenance
                    manifest_json     = $manifestJson
                    payload_json      = $payloadJson
                    created_utc       = $nowUtc
                    updated_utc       = $nowUtc
                })
            }

            foreach ($f in $findingsArr) {
                $rf = Protect-LsdrObject -InputObject $f
                $null = $conn.ExecuteNonQuery(@'
INSERT INTO findings (run_id, finding_id, rule_id, module_id, category, target_key, status, severity, confidence, title, summary, observed_utc)
VALUES (@run_id, @finding_id, @rule_id, @module_id, @category, @target_key, @status, @severity, @confidence, @title, @summary, @observed_utc);
'@, @{
                    run_id       = $runId
                    finding_id   = if ($null -ne $rf.PSObject.Properties['findingId']) { [string]$rf.findingId } else { $null }
                    rule_id      = if ($null -ne $rf.PSObject.Properties['ruleId']) { [string]$rf.ruleId } else { 'UNKNOWN' }
                    module_id    = if ($null -ne $rf.PSObject.Properties['moduleId']) { [string]$rf.moduleId } else { $null }
                    category     = if ($null -ne $rf.PSObject.Properties['category']) { [string]$rf.category } else { $null }
                    target_key   = if ($null -ne $rf.PSObject.Properties['targetKey']) { [string]$rf.targetKey } else { $null }
                    status       = if ($null -ne $rf.PSObject.Properties['status']) { [string]$rf.status } else { $null }
                    severity     = if ($null -ne $rf.PSObject.Properties['severity']) { [string]$rf.severity } else { $null }
                    confidence   = if ($null -ne $rf.PSObject.Properties['confidence']) { [string]$rf.confidence } else { $null }
                    title        = if ($null -ne $rf.PSObject.Properties['title']) { [string]$rf.title } else { $null }
                    summary      = if ($null -ne $rf.PSObject.Properties['summary']) { [string]$rf.summary } else { $null }
                    observed_utc = $observedUtc
                })
            }

            foreach ($m in $metricsArr) {
                $valObj = if ($null -ne $m.PSObject.Properties['value']) { $m.value } else { $null }
                $valText = if ($null -ne $valObj) { [string]$valObj } else { $null }
                $valNum = $null
                if ($null -ne $valObj -and $valObj -isnot [bool] -and ($valObj -is [int] -or $valObj -is [long] -or $valObj -is [double] -or $valObj -is [single] -or $valObj -is [decimal])) {
                    $valNum = [double]$valObj
                }
                $null = $conn.ExecuteNonQuery(@'
INSERT INTO metrics (run_id, metric_id, target_key, name, value_text, value_num, unit, observed_utc)
VALUES (@run_id, @metric_id, @target_key, @name, @value_text, @value_num, @unit, @observed_utc);
'@, @{
                    run_id       = $runId
                    metric_id    = if ($null -ne $m.PSObject.Properties['metricId']) { [string]$m.metricId } else { 'UNKNOWN' }
                    target_key   = if ($null -ne $m.PSObject.Properties['targetKey']) { [string]$m.targetKey } else { $null }
                    name         = if ($null -ne $m.PSObject.Properties['name']) { [string]$m.name } else { $null }
                    value_text   = $valText
                    value_num    = $valNum
                    unit         = if ($null -ne $m.PSObject.Properties['unit']) { [string]$m.unit } else { $null }
                    observed_utc = $observedUtc
                })
            }

            foreach ($obs in $obsList) {
                $ro = Protect-LsdrObject -InputObject $obs
                $oKind = if ($null -ne $ro.PSObject.Properties['Kind'] -and $ro.Kind) { [string]$ro.Kind } else { $effectiveKind }
                $oName = $null
                foreach ($nk in @('Name', 'DisplayName', 'Application', 'App', 'Project', 'Terminal', 'Id', 'RecordId')) {
                    if ($null -ne $ro.PSObject.Properties[$nk] -and -not [string]::IsNullOrWhiteSpace([string]$ro.$nk)) { $oName = [string]$ro.$nk; break }
                }
                $oSource = if ($null -ne $ro.PSObject.Properties['Source']) { [string]$ro.Source } else { $SourceApp }
                $oState = if ($null -ne $ro.PSObject.Properties['State']) { [string]$ro.State } elseif ($null -ne $ro.PSObject.Properties['Status']) { [string]$ro.Status } else { $null }
                $oStable = if ($null -ne $ro.PSObject.Properties['Id']) { [string]$ro.Id } elseif ($null -ne $ro.PSObject.Properties['RecordId']) { [string]$ro.RecordId } else { $null }
                $oDetail = if ($null -ne $ro.PSObject.Properties['Detail']) { [string]$ro.Detail } else { $null }
                $oNumText = $null
                if ($null -ne $ro.PSObject.Properties['TotalBytes']) { $oNumText = [string]$ro.TotalBytes }
                elseif ($null -ne $ro.PSObject.Properties['SentBytes'] -and $null -ne $ro.PSObject.Properties['ReceivedBytes']) { $oNumText = "$($ro.SentBytes)|$($ro.ReceivedBytes)" }
                elseif ($null -ne $ro.PSObject.Properties['ObservedBytes']) { $oNumText = [string]$ro.ObservedBytes }
                $oConf = if ($null -ne $ro.PSObject.Properties['Confidence']) { [string]$ro.Confidence } elseif ($null -ne $ro.PSObject.Properties['Attribution']) { [string]$ro.Attribution } else { $null }
                $oRaw = $ro | ConvertTo-Json -Depth 10 -Compress
                $null = $conn.ExecuteNonQuery(@'
INSERT INTO observations (run_id, obs_kind, name, source, state, stable_id, detail, numeric_value_text, attribution_confidence, observed_utc, raw_json)
VALUES (@run_id, @obs_kind, @name, @source, @state, @stable_id, @detail, @numeric_value_text, @attribution_confidence, @observed_utc, @raw_json);
'@, @{
                    run_id                 = $runId
                    obs_kind               = $oKind
                    name                   = $oName
                    source                 = $oSource
                    state                  = $oState
                    stable_id              = $oStable
                    detail                 = $oDetail
                    numeric_value_text     = $oNumText
                    attribution_confidence = $oConf
                    observed_utc           = $observedUtc
                    raw_json               = $oRaw
                })
            }

            $conn.Commit()
        }
        catch {
            try { $conn.Rollback() } catch { $null = $_ }
            throw
        }

        return [PSCustomObject]@{
            RunId             = $runId
            DatabasePath      = $dbPath
            FindingsStored    = $findingsArr.Count
            MetricsStored     = $metricsArr.Count
            ObservationsStored = $obsList.Count
            SavedAtUtc        = $nowUtc
        }
    }
    finally {
        $conn.Dispose()
    }
}

function Get-LsdrHistoryRuns {
    <#
    .SYNOPSIS
        Queries indexed historical runs with filtering, search, sorting, and pagination.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null,
        [string]$RecordKind = $null,
        [string]$SourceApp = $null,
        [string]$HostId = $null,
        [string]$Query = $null,
        [string]$Tag = $null,
        [string]$FromUtc = $null,
        [string]$ToUtc = $null,
        [switch]$PinnedOnly,
        [switch]$IncludeArchived,
        [ValidateSet('ObservedDesc', 'ObservedAsc', 'KindAsc', 'FindingsDesc')][string]$SortBy = 'ObservedDesc',
        [ValidateRange(1, 500)][int]$Limit = 50,
        [ValidateRange(0, 1000000)][int]$Offset = 0
    )

    $dbPath = Get-LsdrHistoryDatabasePath -DataRoot $DataRoot -DatabasePath $DatabasePath
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) {
        return [PSCustomObject]@{ TotalCount = 0; Limit = $Limit; Offset = $Offset; Items = @() }
    }

    $null = Initialize-LsdrHistoryStore -DatabasePath $dbPath
    $where = [System.Collections.Generic.List[string]]::new()
    $params = @{}

    if (-not $IncludeArchived) { $where.Add('archived = 0') }
    if ($PinnedOnly) { $where.Add('pinned = 1') }
    if (-not [string]::IsNullOrWhiteSpace($RecordKind)) { $where.Add('record_kind = @record_kind'); $params['record_kind'] = $RecordKind }
    if (-not [string]::IsNullOrWhiteSpace($SourceApp)) { $where.Add('source_app = @source_app'); $params['source_app'] = $SourceApp }
    if (-not [string]::IsNullOrWhiteSpace($HostId)) { $where.Add('host_id = @host_id'); $params['host_id'] = $HostId }
    if (-not [string]::IsNullOrWhiteSpace($FromUtc)) { $where.Add('observed_utc >= @from_utc'); $params['from_utc'] = $FromUtc }
    if (-not [string]::IsNullOrWhiteSpace($ToUtc)) { $where.Add('observed_utc <= @to_utc'); $params['to_utc'] = $ToUtc }
    if (-not [string]::IsNullOrWhiteSpace($Tag)) { $where.Add('tags_json LIKE @tag_like'); $params['tag_like'] = '%"' + $Tag.Replace('%', '').Replace('_', '') + '"%' }
    if (-not [string]::IsNullOrWhiteSpace($Query)) {
        $where.Add('(run_id LIKE @q OR COALESCE(display_name, '''') LIKE @q OR COALESCE(notes, '''') LIKE @q OR COALESCE(profile, '''') LIKE @q OR COALESCE(scenario, '''') LIKE @q OR COALESCE(view_name, '''') LIKE @q OR record_kind LIKE @q OR host_id LIKE @q OR EXISTS (SELECT 1 FROM findings f WHERE f.run_id = runs.run_id AND (f.rule_id LIKE @q OR f.title LIKE @q OR COALESCE(f.target_key, '''') LIKE @q)) OR EXISTS (SELECT 1 FROM observations o WHERE o.run_id = runs.run_id AND (COALESCE(o.name, '''') LIKE @q OR COALESCE(o.detail, '''') LIKE @q)))')
        $params['q'] = '%' + $Query.Trim() + '%'
    }

    $whereClause = if ($where.Count -gt 0) { 'WHERE ' + ($where -join ' AND ') } else { '' }
    $orderClause = switch ($SortBy) {
        'ObservedAsc'  { 'ORDER BY observed_utc ASC' }
        'KindAsc'      { 'ORDER BY record_kind ASC, observed_utc DESC' }
        'FindingsDesc' { 'ORDER BY findings_count DESC, observed_utc DESC' }
        default        { 'ORDER BY pinned DESC, observed_utc DESC' }
    }

    $conn = Open-LsdrHistoryConnection -DatabasePath $dbPath -ReadOnly
    try {
        $total = [int]$conn.ExecuteScalar("SELECT COUNT(*) FROM runs $whereClause;", $params)
        $queryParams = $params.Clone()
        $queryParams['limit'] = $Limit
        $queryParams['offset'] = $Offset
        $rows = $conn.Query(@"
SELECT run_id, source_app, record_kind, view_name, profile, scenario, host_id,
       observed_utc, completed_utc, status, data_quality, coverage_summary,
       findings_count, metrics_count, records_count, display_name, notes,
       tags_json, pinned, archived, source_hash, import_provenance, created_utc, updated_utc
FROM runs
$whereClause
$orderClause
LIMIT @limit OFFSET @offset;
"@, $queryParams)

        $items = [System.Collections.Generic.List[object]]::new()
        foreach ($r in $rows) {
            $obj = ConvertFrom-LsdrDbRow -Row $r
            $obj | Add-Member -NotePropertyName IsPinned -NotePropertyValue ([bool]([int]$obj.pinned -ne 0))
            $obj | Add-Member -NotePropertyName IsArchived -NotePropertyValue ([bool]([int]$obj.archived -ne 0))
            $items.Add($obj)
        }
        return [PSCustomObject]@{
            TotalCount = $total
            Limit      = $Limit
            Offset     = $Offset
            Items      = $items.ToArray()
        }
    }
    finally {
        $conn.Dispose()
    }
}

function Get-LsdrHistoryRunDetail {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null,
        [Parameter(Mandatory)][string]$RunId
    )

    $dbPath = Get-LsdrHistoryDatabasePath -DataRoot $DataRoot -DatabasePath $DatabasePath
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) { return $null }

    $conn = Open-LsdrHistoryConnection -DatabasePath $dbPath -ReadOnly
    try {
        $rows = $conn.Query('SELECT * FROM runs WHERE run_id = @id;', @{ id = $RunId })
        if ($rows.Count -eq 0) { return $null }
        $run = ConvertFrom-LsdrDbRow -Row $rows[0]
        $findings = @($conn.Query('SELECT * FROM findings WHERE run_id = @id ORDER BY id;', @{ id = $RunId }) | ForEach-Object { ConvertFrom-LsdrDbRow $_ })
        $metrics = @($conn.Query('SELECT * FROM metrics WHERE run_id = @id ORDER BY id;', @{ id = $RunId }) | ForEach-Object { ConvertFrom-LsdrDbRow $_ })
        $observations = @($conn.Query('SELECT * FROM observations WHERE run_id = @id ORDER BY id LIMIT 2000;', @{ id = $RunId }) | ForEach-Object { ConvertFrom-LsdrDbRow $_ })

        $jsonArgs = @{ ErrorAction = 'Stop' }
        if ((Get-Command ConvertFrom-Json).Parameters.ContainsKey('DateKind')) { $jsonArgs['DateKind'] = 'String' }
        $manifestObj = if (-not [string]::IsNullOrWhiteSpace([string]$run.manifest_json)) { $run.manifest_json | ConvertFrom-Json @jsonArgs } else { $null }
        $payloadObj = if (-not [string]::IsNullOrWhiteSpace([string]$run.payload_json)) { $run.payload_json | ConvertFrom-Json @jsonArgs } else { $null }

        return [PSCustomObject]@{
            Run          = $run
            Manifest     = $manifestObj
            Payload      = $payloadObj
            Findings     = $findings
            Metrics      = $metrics
            Observations = $observations
            IsHistorical = $true
        }
    }
    finally {
        $conn.Dispose()
    }
}

function Set-LsdrHistoryRecordMetadata {
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([bool])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null,
        [Parameter(Mandatory)][string]$RunId,
        [string]$DisplayName = $null,
        [string]$Notes = $null,
        [string[]]$Tags = $null,
        [Nullable[bool]]$Pinned = $null,
        [Nullable[bool]]$Archived = $null
    )

    if (-not $PSCmdlet.ShouldProcess($RunId, 'Update historical record metadata')) {
        return $false
    }

    $init = Initialize-LsdrHistoryStore -DataRoot $DataRoot -DatabasePath $DatabasePath
    $sets = [System.Collections.Generic.List[string]]::new()
    $params = @{ id = $RunId; updated = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ') }
    $sets.Add('updated_utc = @updated')

    if ($PSBoundParameters.ContainsKey('DisplayName')) { $sets.Add('display_name = @dn'); $params['dn'] = $DisplayName }
    if ($PSBoundParameters.ContainsKey('Notes')) { $sets.Add('notes = @notes'); $params['notes'] = $Notes }
    if ($PSBoundParameters.ContainsKey('Tags')) {
        $sets.Add('tags_json = @tags')
        $params['tags'] = if ($null -eq $Tags -or $Tags.Count -eq 0) { '[]' } else { ConvertTo-Json -InputObject @($Tags) -Compress }
    }
    if ($null -ne $Pinned) { $sets.Add('pinned = @pinned'); $params['pinned'] = if ($Pinned) { 1 } else { 0 } }
    if ($null -ne $Archived) { $sets.Add('archived = @archived'); $params['archived'] = if ($Archived) { 1 } else { 0 } }

    $conn = Open-LsdrHistoryConnection -DatabasePath $init.DatabasePath
    try {
        $conn.BeginImmediate()
        try {
            $changed = $conn.ExecuteNonQuery("UPDATE runs SET $($sets -join ', ') WHERE run_id = @id;", $params)
            $conn.Commit()
            return ($changed -gt 0)
        }
        catch {
            try { $conn.Rollback() } catch { $null = $_ }
            throw
        }
    }
    finally {
        $conn.Dispose()
    }
}

function Remove-LsdrHistoryRun {
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([PSCustomObject])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null,
        [Parameter(Mandatory)][string]$RunId
    )

    $dbPath = Get-LsdrHistoryDatabasePath -DataRoot $DataRoot -DatabasePath $DatabasePath
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) {
        return [PSCustomObject]@{ Deleted = $false; Reason = 'DatabaseNotFound' }
    }

    $conn = Open-LsdrHistoryConnection -DatabasePath $dbPath
    try {
        $rows = $conn.Query('SELECT pinned FROM runs WHERE run_id = @id;', @{ id = $RunId })
        if ($rows.Count -eq 0) { return [PSCustomObject]@{ Deleted = $false; Reason = 'NotFound' } }
        if ([int]$rows[0]['pinned'] -ne 0) {
            return [PSCustomObject]@{ Deleted = $false; Reason = 'ProtectedPinnedRecord' }
        }
        $baselineRef = [int]$conn.ExecuteScalar('SELECT COUNT(*) FROM baselines WHERE run_id = @id;', @{ id = $RunId })
        if ($baselineRef -gt 0) {
            return [PSCustomObject]@{ Deleted = $false; Reason = 'ReferencedByBaseline' }
        }
        if ($PSCmdlet.ShouldProcess($RunId, 'Delete historical run record')) {
            $conn.BeginImmediate()
            try {
                $deleted = $conn.ExecuteNonQuery('DELETE FROM runs WHERE run_id = @id;', @{ id = $RunId })
                $conn.Commit()
                return [PSCustomObject]@{ Deleted = ($deleted -gt 0); Reason = if ($deleted -gt 0) { 'Deleted' } else { 'NotFound' } }
            }
            catch {
                try { $conn.Rollback() } catch { $null = $_ }
                throw
            }
        }
        return [PSCustomObject]@{ Deleted = $false; Reason = 'WhatIf' }
    }
    finally {
        $conn.Dispose()
    }
}

function Save-LsdrHistoryBaseline {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null,
        [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9 _.-]{1,80}$')][string]$Name,
        [Parameter(Mandatory)][string]$RunId,
        [string]$Notes = $null
    )

    $init = Initialize-LsdrHistoryStore -DataRoot $DataRoot -DatabasePath $DatabasePath
    $conn = Open-LsdrHistoryConnection -DatabasePath $init.DatabasePath
    try {
        $runRows = $conn.Query('SELECT host_id, record_kind, profile, scenario FROM runs WHERE run_id = @id;', @{ id = $RunId })
        if ($runRows.Count -eq 0) { throw "Cannot create baseline: run '$RunId' was not found in historical store." }
        $r = $runRows[0]
        $baselineId = [guid]::NewGuid().ToString('N')
        $scopeKey = "$($r['record_kind'])|$($r['profile'])|$($r['scenario'])"
        $nowUtc = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')

        $conn.BeginImmediate()
        try {
            $null = $conn.ExecuteNonQuery(@'
INSERT INTO baselines (baseline_id, name, run_id, host_id, scope_key, notes, created_utc)
VALUES (@bid, @name, @rid, @host, @scope, @notes, @ts);
'@, @{ bid = $baselineId; name = $Name.Trim(); rid = $RunId; host = [string]$r['host_id']; scope = $scopeKey; notes = $Notes; ts = $nowUtc })
            $null = $conn.ExecuteNonQuery('UPDATE runs SET pinned = 1, updated_utc = @ts WHERE run_id = @rid;', @{ ts = $nowUtc; rid = $RunId })
            $conn.Commit()
        }
        catch {
            try { $conn.Rollback() } catch { $null = $_ }
            throw
        }

        return [PSCustomObject]@{ BaselineId = $baselineId; Name = $Name.Trim(); RunId = $RunId; ScopeKey = $scopeKey; CreatedUtc = $nowUtc }
    }
    finally {
        $conn.Dispose()
    }
}

function Get-LsdrHistoryBaselines {
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null
    )

    $dbPath = Get-LsdrHistoryDatabasePath -DataRoot $DataRoot -DatabasePath $DatabasePath
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) { return @() }
    $conn = Open-LsdrHistoryConnection -DatabasePath $dbPath -ReadOnly
    try {
        $rows = $conn.Query(@'
SELECT b.baseline_id, b.name, b.run_id, b.host_id, b.scope_key, b.notes, b.created_utc,
       r.observed_utc, r.record_kind, r.profile, r.status, r.findings_count
FROM baselines b
JOIN runs r ON r.run_id = b.run_id
ORDER BY b.created_utc DESC;
'@, $null)
        return @($rows | ForEach-Object { ConvertFrom-LsdrDbRow $_ })
    }
    finally {
        $conn.Dispose()
    }
}

function Register-LsdrHistoryActionReference {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null,
        [Parameter(Mandatory)][string]$ReferenceId,
        [Parameter(Mandatory)][string]$ActionId,
        [Parameter(Mandatory)][string]$Status,
        [string]$RiskLevel = 'None',
        [string]$ApprovalState = 'None',
        [string]$AuditPeriod = $null,
        [string]$AuditSegment = $null,
        [int]$AuditSequence = 0,
        [string]$EntryHash = $null,
        [string]$RecoveryId = $null,
        [string]$RecoveryState = $null,
        [string]$ObservedUtc = $null,
        [string]$Summary = $null
    )

    $init = Initialize-LsdrHistoryStore -DataRoot $DataRoot -DatabasePath $DatabasePath
    $ts = if ([string]::IsNullOrWhiteSpace($ObservedUtc)) { [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ') } else { $ObservedUtc }
    $conn = Open-LsdrHistoryConnection -DatabasePath $init.DatabasePath
    try {
        $conn.BeginImmediate()
        try {
            $null = $conn.ExecuteNonQuery(@'
INSERT INTO action_references (
    reference_id, action_id, status, risk_level, approval_state,
    audit_period, audit_segment, audit_sequence, entry_hash,
    recovery_id, recovery_state, observed_utc, summary
) VALUES (
    @ref_id, @action_id, @status, @risk, @approval,
    @period, @segment, @seq, @hash, @rec_id, @rec_state, @ts, @summary
)
ON CONFLICT(reference_id) DO UPDATE SET
    status = excluded.status,
    recovery_id = COALESCE(excluded.recovery_id, action_references.recovery_id),
    recovery_state = COALESCE(excluded.recovery_state, action_references.recovery_state),
    entry_hash = COALESCE(excluded.entry_hash, action_references.entry_hash),
    summary = COALESCE(excluded.summary, action_references.summary);
'@, @{
                ref_id    = $ReferenceId
                action_id = $ActionId
                status    = $Status
                risk      = $RiskLevel
                approval  = $ApprovalState
                period    = $AuditPeriod
                segment   = $AuditSegment
                seq       = $AuditSequence
                hash      = $EntryHash
                rec_id    = $RecoveryId
                rec_state = $RecoveryState
                ts        = $ts
                summary   = $Summary
            })
            $conn.Commit()
            return $true
        }
        catch {
            try { $conn.Rollback() } catch { $null = $_ }
            throw
        }
    }
    finally {
        $conn.Dispose()
    }
}

function Get-LsdrHistoryActionReferences {
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null,
        [switch]$ActiveRecoveryOnly,
        [ValidateRange(1, 500)][int]$Limit = 200,
        [ValidateRange(0, 1000000)][int]$Offset = 0
    )

    $dbPath = Get-LsdrHistoryDatabasePath -DataRoot $DataRoot -DatabasePath $DatabasePath
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) { return @() }
    $where = if ($ActiveRecoveryOnly) { "WHERE recovery_state = 'Active'" } else { '' }
    $conn = Open-LsdrHistoryConnection -DatabasePath $dbPath -ReadOnly
    try {
        $rows = $conn.Query("SELECT * FROM action_references $where ORDER BY observed_utc DESC LIMIT @limit OFFSET @offset;", @{ limit = $Limit; offset = $Offset })
        return @($rows | ForEach-Object { ConvertFrom-LsdrDbRow $_ })
    }
    finally {
        $conn.Dispose()
    }
}

function Register-LsdrHistoryReportMetadata {
    [CmdletBinding()]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null,
        [string]$RunId = $null,
        [Parameter(Mandatory)][string]$Format,
        [string]$OutputPath = $null,
        [string]$Sha256 = $null
    )

    $init = Initialize-LsdrHistoryStore -DataRoot $DataRoot -DatabasePath $DatabasePath
    $conn = Open-LsdrHistoryConnection -DatabasePath $init.DatabasePath
    try {
        $conn.BeginImmediate()
        try {
            $null = $conn.ExecuteNonQuery(@'
INSERT INTO report_metadata (report_id, run_id, format, output_path, sha256, created_utc)
VALUES (@id, @rid, @fmt, @path, @sha, @ts);
'@, @{
                id   = [guid]::NewGuid().ToString('N')
                rid  = $RunId
                fmt  = $Format
                path = $OutputPath
                sha  = $Sha256
                ts   = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
            })
            $conn.Commit()
        }
        catch {
            try { $conn.Rollback() } catch { $null = $_ }
            throw
        }
    }
    finally {
        $conn.Dispose()
    }
}

function Get-LsdrProtectedHistoryRunIds {
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null
    )

    $dbPath = Get-LsdrHistoryDatabasePath -DataRoot $DataRoot -DatabasePath $DatabasePath
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) { return @() }
    $conn = Open-LsdrHistoryConnection -DatabasePath $dbPath -ReadOnly
    try {
        $rows = $conn.Query('SELECT run_id FROM runs WHERE pinned = 1 UNION SELECT run_id FROM baselines;', $null)
        return @($rows | ForEach-Object { [string]$_['run_id'] })
    }
    finally {
        $conn.Dispose()
    }
}

function Import-LsdrLegacyHistory {
    <#
    .SYNOPSIS
        Idempotently imports existing LSDR/WinCare JSON runs, baselines, and audit action references
        without modifying or deleting original source files.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$LegacyDataRoot,
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null,
        [string]$SourceApp = 'LSDR.LegacyImport'
    )

    $legacyFull = [System.IO.Path]::GetFullPath($LegacyDataRoot)
    if (-not (Test-LsdrPathSafe -Path $legacyFull -MustExist)) {
        throw "Unsafe or missing legacy data root: $LegacyDataRoot"
    }

    $init = Initialize-LsdrHistoryStore -DataRoot $DataRoot -DatabasePath $DatabasePath
    $dbPath = $init.DatabasePath
    $importedRuns = 0
    $skippedDuplicates = 0
    $importedBaselines = 0
    $importedActions = 0
    $errors = [System.Collections.Generic.List[string]]::new()

    $conn = Open-LsdrHistoryConnection -DatabasePath $dbPath -ReadOnly
    $existingHashes = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $existingIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    try {
        foreach ($r in $conn.Query('SELECT run_id, source_hash FROM runs;', $null)) {
            $null = $existingIds.Add([string]$r['run_id'])
            if ($null -ne $r['source_hash'] -and -not [string]::IsNullOrWhiteSpace([string]$r['source_hash'])) {
                $null = $existingHashes.Add([string]$r['source_hash'])
            }
        }
    }
    finally {
        $conn.Dispose()
    }

    $runsRoot = Join-Path $legacyFull 'Runs'
    if (Test-Path -LiteralPath $runsRoot -PathType Container) {
        foreach ($manifestFile in @(Get-ChildItem -LiteralPath $runsRoot -Filter 'run.json' -File -Recurse -ErrorAction SilentlyContinue)) {
            if (-not (Test-LsdrPathSafe -Path $manifestFile.FullName -ApprovedRoot $legacyFull -MustExist)) { continue }
            try {
                $hash = (Get-FileHash -LiteralPath $manifestFile.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
                $manifest = [System.IO.File]::ReadAllText($manifestFile.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
                $rid = if ($null -ne $manifest.PSObject.Properties['runId']) { [string]$manifest.runId } else { Split-Path (Split-Path $manifestFile.FullName -Parent) -Leaf }
                if ($existingIds.Contains($rid) -or $existingHashes.Contains($hash)) {
                    $skippedDuplicates++
                    continue
                }
                $runDir = Split-Path $manifestFile.FullName -Parent
                $findingsPath = Join-Path $runDir 'findings.json'
                $metricsPath = Join-Path $runDir 'metrics.json'
                $findings = if (Test-Path -LiteralPath $findingsPath -PathType Leaf) { @(([System.IO.File]::ReadAllText($findingsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)) } else { @() }
                $metrics = if (Test-Path -LiteralPath $metricsPath -PathType Leaf) { @(([System.IO.File]::ReadAllText($metricsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)) } else { @() }
                $null = Save-LsdrHistoryRun -DatabasePath $dbPath -RunManifest $manifest -Findings $findings -Metrics $metrics `
                    -SourceApp $SourceApp -SourceHash $hash -ImportProvenance "LegacyRun:$($manifestFile.Name)"
                $null = $existingIds.Add($rid)
                $null = $existingHashes.Add($hash)
                $importedRuns++
            }
            catch {
                $errors.Add("Run import failed ($($manifestFile.FullName)): $($_.Exception.Message)")
            }
        }
    }

    $baselinesRoot = Join-Path $legacyFull 'Baselines'
    if (Test-Path -LiteralPath $baselinesRoot -PathType Container) {
        foreach ($bmFile in @(Get-ChildItem -LiteralPath $baselinesRoot -Filter 'run.json' -File -Recurse -ErrorAction SilentlyContinue)) {
            if (-not (Test-LsdrPathSafe -Path $bmFile.FullName -ApprovedRoot $legacyFull -MustExist)) { continue }
            try {
                $bmDir = Split-Path $bmFile.FullName -Parent
                $bmName = Split-Path $bmDir -Leaf
                $manifest = [System.IO.File]::ReadAllText($bmFile.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
                $rid = if ($null -ne $manifest.PSObject.Properties['runId']) { [string]$manifest.runId } else { $bmName }
                if (-not $existingIds.Contains($rid)) {
                    $fPath = Join-Path $bmDir 'findings.json'
                    $mPath = Join-Path $bmDir 'metrics.json'
                    $findings = if (Test-Path -LiteralPath $fPath -PathType Leaf) { @(([System.IO.File]::ReadAllText($fPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)) } else { @() }
                    $metrics = if (Test-Path -LiteralPath $mPath -PathType Leaf) { @(([System.IO.File]::ReadAllText($mPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)) } else { @() }
                    $null = Save-LsdrHistoryRun -DatabasePath $dbPath -RunManifest $manifest -Findings $findings -Metrics $metrics -SourceApp $SourceApp -Pinned -ImportProvenance "LegacyBaseline:$bmName"
                    $null = $existingIds.Add($rid)
                }
                $existingB = @(Get-LsdrHistoryBaselines -DatabasePath $dbPath | Where-Object { $_.run_id -eq $rid -and $_.name -eq $bmName })
                if ($existingB.Count -eq 0) {
                    $null = Save-LsdrHistoryBaseline -DatabasePath $dbPath -Name $bmName -RunId $rid -Notes 'Imported from legacy baseline directory'
                    $importedBaselines++
                }
            }
            catch {
                $errors.Add("Baseline import failed ($($bmFile.FullName)): $($_.Exception.Message)")
            }
        }
    }

    foreach ($auditFolder in @((Join-Path $legacyFull 'Audit'), $legacyFull)) {
        if (-not (Test-Path -LiteralPath $auditFolder -PathType Container)) { continue }
        $entries = @(Get-LsdrAuditEntries -AuditPath $auditFolder -AllPeriods -Limit 2000)
        foreach ($entry in $entries) {
            try {
                $refId = if ($null -ne $entry.PSObject.Properties['entryId'] -and $entry.entryId) { [string]$entry.entryId } else { [string]$entry.entryHash }
                $null = Register-LsdrHistoryActionReference -DatabasePath $dbPath -ReferenceId $refId `
                    -ActionId ([string]$entry.action) -Status ([string]$entry.result) `
                    -RiskLevel ([string]$entry.riskLevel) -ApprovalState ([string]$entry.approvalState) `
                    -AuditPeriod ([string]$entry.auditPeriod) -AuditSegment ([string]$entry.auditSegment) `
                    -AuditSequence ([int]$entry.sequence) -EntryHash ([string]$entry.entryHash) `
                    -ObservedUtc ([string]$entry.timestampUtc) -Summary ([string]$entry.target)
                $importedActions++
            }
            catch { $null = $_ }
        }
    }

    return [PSCustomObject]@{
        DatabasePath      = $dbPath
        ImportedRuns      = $importedRuns
        SkippedDuplicates = $skippedDuplicates
        ImportedBaselines = $importedBaselines
        ImportedActions   = $importedActions
        Errors            = $errors.ToArray()
    }
}

function Test-LsdrHistoryIntegrity {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null
    )

    $dbPath = Get-LsdrHistoryDatabasePath -DataRoot $DataRoot -DatabasePath $DatabasePath
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) {
        return [PSCustomObject]@{ IsValid = $false; DatabasePath = $dbPath; IntegrityCheck = 'Missing'; ForeignKeyIssues = 0; SchemaVersion = 0; Errors = @('Database file does not exist.') }
    }

    try {
        $conn = Open-LsdrHistoryConnection -DatabasePath $dbPath -ReadOnly
        try {
            $icRows = $conn.Query('PRAGMA integrity_check;', $null)
            $icText = ($icRows | ForEach-Object { [string]$_.Values[0] }) -join '; '
            $fkRows = $conn.Query('PRAGMA foreign_key_check;', $null)
            $ver = [int]$conn.ExecuteScalar('SELECT COALESCE(MAX(version), 0) FROM schema_migrations;', $null)
            $ok = ($icText -eq 'ok' -and $fkRows.Count -eq 0 -and $ver -ge 1)
            return [PSCustomObject]@{
                IsValid          = $ok
                DatabasePath     = $dbPath
                IntegrityCheck   = $icText
                ForeignKeyIssues = $fkRows.Count
                SchemaVersion    = $ver
                SqliteVersion    = [Lsdr.Sqlite.SqliteConnection]::GetLibraryVersion()
                Errors           = if ($ok) { @() } else { @("IntegrityCheck=$icText; ForeignKeyIssues=$($fkRows.Count); SchemaVersion=$ver") }
            }
        }
        finally {
            $conn.Dispose()
        }
    }
    catch {
        return [PSCustomObject]@{
            IsValid          = $false
            DatabasePath     = $dbPath
            IntegrityCheck   = 'CorruptedOrUnreadable'
            ForeignKeyIssues = -1
            SchemaVersion    = 0
            Errors           = @($_.Exception.Message)
        }
    }
}

function Backup-LsdrHistoryStore {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null,
        [Parameter(Mandatory)][string]$DestinationPath
    )

    $dbPath = Get-LsdrHistoryDatabasePath -DataRoot $DataRoot -DatabasePath $DatabasePath
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) {
        throw "History database does not exist: $dbPath"
    }
    $destFull = [System.IO.Path]::GetFullPath($DestinationPath)
    if (-not (Test-LsdrPathSafe -Path $destFull)) {
        throw "Unsafe backup destination path: $DestinationPath"
    }
    $destDir = Split-Path $destFull -Parent
    if (-not (Test-Path -LiteralPath $destDir -PathType Container)) {
        $null = [System.IO.Directory]::CreateDirectory($destDir)
    }

    $tempDest = "$destFull.tmp-$([guid]::NewGuid().ToString('N'))"
    $conn = Open-LsdrHistoryConnection -DatabasePath $dbPath
    try {
        $conn.BackupTo($tempDest)
    }
    finally {
        $conn.Dispose()
    }

    $verify = Test-LsdrHistoryIntegrity -DatabasePath $tempDest
    if (-not $verify.IsValid) {
        Remove-Item -LiteralPath $tempDest -Force -ErrorAction SilentlyContinue
        throw "Backup verification failed: $($verify.Errors -join '; ')"
    }

    if (Test-Path -LiteralPath $destFull -PathType Leaf) {
        [System.IO.File]::Replace($tempDest, $destFull, [NullString]::Value)
    }
    else {
        [System.IO.File]::Move($tempDest, $destFull)
    }

    $hash = (Get-FileHash -LiteralPath $destFull -Algorithm SHA256).Hash.ToLowerInvariant()
    $metaPath = "$destFull.sha256.json"
    $meta = [PSCustomObject]@{
        schemaVersion = '1.0'
        backupFile    = [System.IO.Path]::GetFileName($destFull)
        sha256        = $hash
        sizeBytes     = (Get-Item -LiteralPath $destFull).Length
        createdAtUtc  = [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        scopeNotice   = 'Historical SQLite database backup only. Native audit chains and DPAPI recovery custody files are managed separately.'
    }
    Write-LsdrJsonAtomic -InputObject $meta -Path $metaPath -Depth 6

    return [PSCustomObject]@{
        BackupPath   = $destFull
        MetadataPath = $metaPath
        Sha256       = $hash
        SizeBytes    = $meta.sizeBytes
        Verified     = $true
    }
}

function Restore-LsdrHistoryStore {
    <#
    .SYNOPSIS
        Safely restores a verified SQLite history backup without touching native audit chains
        or reviving consumed DPAPI action approvals / native recovery records.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$BackupPath,
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null
    )

    $srcFull = [System.IO.Path]::GetFullPath($BackupPath)
    if (-not (Test-LsdrPathSafe -Path $srcFull -MustExist)) {
        throw "Unsafe or missing backup path: $BackupPath"
    }

    $metaPath = "$srcFull.sha256.json"
    if (Test-Path -LiteralPath $metaPath -PathType Leaf) {
        $meta = [System.IO.File]::ReadAllText($metaPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
        $actualHash = (Get-FileHash -LiteralPath $srcFull -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actualHash -ne ([string]$meta.sha256).ToLowerInvariant()) {
            throw 'Backup SHA-256 verification failed. Restore aborted.'
        }
    }

    $check = Test-LsdrHistoryIntegrity -DatabasePath $srcFull
    if (-not $check.IsValid) {
        throw "Backup failed SQLite integrity verification: $($check.Errors -join '; ')"
    }

    $targetDb = Get-LsdrHistoryDatabasePath -DataRoot $DataRoot -DatabasePath $DatabasePath
    $preRestoreBackup = $null
    if ($PSCmdlet.ShouldProcess($targetDb, 'Restore historical SQLite database from verified backup')) {
        if (Test-Path -LiteralPath $targetDb -PathType Leaf) {
            $preRestoreBackup = "$targetDb.pre-restore-$([System.DateTime]::UtcNow.ToString('yyyyMMddHHmmss')).bak"
            $existingCheck = Test-LsdrHistoryIntegrity -DatabasePath $targetDb
            if ($existingCheck.IsValid) {
                $null = Backup-LsdrHistoryStore -DatabasePath $targetDb -DestinationPath $preRestoreBackup
            }
            else {
                # Archive corrupt/unreadable DB raw so restore can recover instead of aborting!
                Copy-Item -LiteralPath $targetDb -Destination $preRestoreBackup -Force
            }
        }
        $targetDir = Split-Path $targetDb -Parent
        if (-not (Test-Path -LiteralPath $targetDir -PathType Container)) {
            $null = [System.IO.Directory]::CreateDirectory($targetDir)
        }
        $staged = "$targetDb.restore-$([guid]::NewGuid().ToString('N'))"
        try {
            Copy-Item -LiteralPath $srcFull -Destination $staged -Force
            if (Test-Path -LiteralPath $targetDb -PathType Leaf) {
                [System.IO.File]::Replace($staged, $targetDb, [NullString]::Value)
            }
            else {
                [System.IO.File]::Move($staged, $targetDb)
            }
            # Remove stale WAL/SHM sidecars after atomic replacement so reopened DB sees clean restored pages.
            foreach ($sidecar in @("$targetDb-wal", "$targetDb-shm")) {
                if (Test-Path -LiteralPath $sidecar -PathType Leaf) {
                    Remove-Item -LiteralPath $sidecar -Force -ErrorAction Stop
                }
            }

            $postCheck = Test-LsdrHistoryIntegrity -DatabasePath $targetDb
            if (-not $postCheck.IsValid) {
                throw "Restored database failed post-restore integrity check: $($postCheck.Errors -join '; ')"
            }
        }
        catch {
            if ($preRestoreBackup -and (Test-Path -LiteralPath $preRestoreBackup -PathType Leaf)) {
                try { Copy-Item -LiteralPath $preRestoreBackup -Destination $targetDb -Force } catch { $null = $_ }
            }
            throw
        }
        finally {
            if (Test-Path -LiteralPath $staged -PathType Leaf) {
                Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue
            }
        }
        return [PSCustomObject]@{
            Restored         = $true
            DatabasePath     = $targetDb
            PreRestoreBackup = $preRestoreBackup
            IntegrityValid   = $true
            Notice           = 'Historical SQLite records restored. Native audit chains and DPAPI approvals/recovery custody were preserved untouched.'
        }
    }
    return [PSCustomObject]@{ Restored = $false; DatabasePath = $targetDb; IntegrityValid = $true }
}

function Move-LsdrHistoryStore {
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$SourceDatabasePath,
        [Parameter(Mandatory)][string]$DestinationDatabasePath
    )

    $src = [System.IO.Path]::GetFullPath($SourceDatabasePath)
    $dst = [System.IO.Path]::GetFullPath($DestinationDatabasePath)
    if (-not (Test-LsdrPathSafe -Path $src -MustExist) -or -not (Test-LsdrPathSafe -Path $dst)) {
        throw 'Source or destination database path failed local path safety validation.'
    }
    if ($PSCmdlet.ShouldProcess($dst, "Relocate history database from $src")) {
        $bk = Backup-LsdrHistoryStore -DatabasePath $src -DestinationPath $dst
        return [PSCustomObject]@{
            Relocated   = $true
            Source      = $src
            Destination = $dst
            Sha256      = $bk.Sha256
            Verified    = $bk.Verified
        }
    }
    return [PSCustomObject]@{ Relocated = $false; Source = $src; Destination = $dst }
}

function Invoke-LsdrHistoryRetention {
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([PSCustomObject])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null,
        [ValidateRange(1, 3650)][int]$RetentionDays = 90,
        [ValidateRange(10, 100000)][int]$MaxRecords = 5000
    )

    $dbPath = Get-LsdrHistoryDatabasePath -DataRoot $DataRoot -DatabasePath $DatabasePath
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) {
        return [PSCustomObject]@{ DeletedRuns = 0; ProtectedRuns = 0; DatabasePath = $dbPath }
    }

    $cutoff = [System.DateTime]::UtcNow.AddDays(-$RetentionDays).ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    $conn = Open-LsdrHistoryConnection -DatabasePath $dbPath
    try {
        $protectedCount = [int]$conn.ExecuteScalar('SELECT COUNT(*) FROM runs WHERE pinned = 1 OR run_id IN (SELECT run_id FROM baselines);', $null)
        $deleted = 0
        if ($PSCmdlet.ShouldProcess($dbPath, "Apply retention policy ($RetentionDays days, max $MaxRecords unprotected records)")) {
            $conn.BeginImmediate()
            try {
                $deleted += $conn.ExecuteNonQuery(@'
DELETE FROM runs
WHERE pinned = 0
  AND run_id NOT IN (SELECT run_id FROM baselines)
  AND observed_utc < @cutoff;
'@, @{ cutoff = $cutoff })

                $deleted += $conn.ExecuteNonQuery(@'
DELETE FROM runs
WHERE run_id IN (
    SELECT run_id FROM runs
    WHERE pinned = 0
      AND run_id NOT IN (SELECT run_id FROM baselines)
    ORDER BY observed_utc DESC
    LIMIT -1 OFFSET @max_rec
);
'@, @{ max_rec = $MaxRecords })

                $conn.Commit()
            }
            catch {
                try { $conn.Rollback() } catch { $null = $_ }
                throw
            }
            $null = $conn.ExecuteNonQuery('PRAGMA wal_checkpoint(TRUNCATE);', $null)
        }

        return [PSCustomObject]@{
            DeletedRuns   = $deleted
            ProtectedRuns = $protectedCount
            DatabasePath  = $dbPath
        }
    }
    finally {
        $conn.Dispose()
    }
}

function Get-LsdrHistoryStats {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [string]$DataRoot = $null,
        [string]$DatabasePath = $null
    )

    $dbPath = Get-LsdrHistoryDatabasePath -DataRoot $DataRoot -DatabasePath $DatabasePath
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) {
        return [PSCustomObject]@{
            Exists           = $false
            DatabasePath     = $dbPath
            SizeBytes        = [long]0
            RunsCount        = 0
            PinnedCount      = 0
            ArchivedCount    = 0
            FindingsCount    = 0
            MetricsCount     = 0
            ObservationsCount = 0
            BaselinesCount   = 0
            ActionRefsCount  = 0
            OldestUtc        = $null
            NewestUtc        = $null
        }
    }

    $dbLen = (Get-Item -LiteralPath $dbPath -Force).Length
    $walLen = if (Test-Path -LiteralPath "$dbPath-wal" -PathType Leaf) { (Get-Item -LiteralPath "$dbPath-wal" -Force).Length } else { 0L }
    $conn = Open-LsdrHistoryConnection -DatabasePath $dbPath -ReadOnly
    try {
        return [PSCustomObject]@{
            Exists            = $true
            DatabasePath      = $dbPath
            SizeBytes         = [long]($dbLen + $walLen)
            DatabaseBytes     = [long]$dbLen
            WalBytes          = [long]$walLen
            RunsCount         = [int]$conn.ExecuteScalar('SELECT COUNT(*) FROM runs;', $null)
            PinnedCount       = [int]$conn.ExecuteScalar('SELECT COUNT(*) FROM runs WHERE pinned = 1;', $null)
            ArchivedCount     = [int]$conn.ExecuteScalar('SELECT COUNT(*) FROM runs WHERE archived = 1;', $null)
            FindingsCount     = [int]$conn.ExecuteScalar('SELECT COUNT(*) FROM findings;', $null)
            MetricsCount      = [int]$conn.ExecuteScalar('SELECT COUNT(*) FROM metrics;', $null)
            ObservationsCount = [int]$conn.ExecuteScalar('SELECT COUNT(*) FROM observations;', $null)
            BaselinesCount    = [int]$conn.ExecuteScalar('SELECT COUNT(*) FROM baselines;', $null)
            ActionRefsCount   = [int]$conn.ExecuteScalar('SELECT COUNT(*) FROM action_references;', $null)
            OldestUtc         = $conn.ExecuteScalar('SELECT MIN(observed_utc) FROM runs;', $null)
            NewestUtc         = $conn.ExecuteScalar('SELECT MAX(observed_utc) FROM runs;', $null)
            SqliteVersion     = [Lsdr.Sqlite.SqliteConnection]::GetLibraryVersion()
            SchemaVersion     = [int]$conn.ExecuteScalar('SELECT COALESCE(MAX(version), 0) FROM schema_migrations;', $null)
        }
    }
    finally {
        $conn.Dispose()
    }
}

Export-ModuleMember -Function @(
    'Import-LsdrSqliteAdapter'
    'Get-LsdrSqliteProviderInfo'
    'Get-LsdrHistoryDatabasePath'
    'Initialize-LsdrHistoryStore'
    'Save-LsdrHistoryRun'
    'Get-LsdrHistoryRuns'
    'Get-LsdrHistoryRunDetail'
    'Set-LsdrHistoryRecordMetadata'
    'Remove-LsdrHistoryRun'
    'Save-LsdrHistoryBaseline'
    'Get-LsdrHistoryBaselines'
    'Register-LsdrHistoryActionReference'
    'Get-LsdrHistoryActionReferences'
    'Register-LsdrHistoryReportMetadata'
    'Get-LsdrProtectedHistoryRunIds'
    'Import-LsdrLegacyHistory'
    'Test-LsdrHistoryIntegrity'
    'Backup-LsdrHistoryStore'
    'Restore-LsdrHistoryStore'
    'Move-LsdrHistoryStore'
    'Invoke-LsdrHistoryRetention'
    'Get-LsdrHistoryStats'
)
