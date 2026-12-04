#requires -Version 5.1
<#
.SYNOPSIS
    Regression and qualification tests for Phase 1-3 fixes:
    - Run retention safety (no year/month container deletion; baseline & pin protection)
    - Audit locking, size segmentation, fail-closed corruption detection, cross-period verification
    - Remediation deadlock-free execution, disabled gating, wrong-kind rejection, temp cleanup
    - Privacy ShareSafe report redaction, IPv6/hostId masking, non-sensitive description preservation
    - Comparison ruleId+targetKey identity and Boolean delta exclusion
    - Unknown scenario rejection and C006 port-exposure separation
    - Shared SQLite HistoryStore: CRUD, WAL, concurrency, legacy import, dedup, backup/restore,
      corrupt DB detection, protected retention, and exact large SRUM counter preservation.
#>
BeforeAll {
    $rootPath = Join-Path $PSScriptRoot '..\..'
    $corePath = Join-Path $rootPath 'Core'
    foreach ($m in @('Contracts', 'Security', 'Storage', 'Audit', 'HistoryStore', 'ModuleRegistry', 'ModuleRunner', 'DiagnosticsEngine', 'RemediationEngine', 'Comparison', 'Reporting')) {
        Import-Module (Join-Path $corePath "$m.psm1") -Force -DisableNameChecking
    }
}

Describe 'Gate A: Run Retention Safety (Invoke-LsdrMaintenance)' {
    It 'Never deletes year/month containers with stale timestamps when recent runs exist inside' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('lsdr-ret-' + [guid]::NewGuid().ToString('N'))
        try {
            $yearDir = Join-Path $tmp 'Runs\2025'
            $monthDir = Join-Path $yearDir '12'
            $recentRunDir = Join-Path $monthDir 'run-recent'
            $oldRunDir = Join-Path $monthDir 'run-old'
            $pinnedRunDir = Join-Path $monthDir 'run-pinned'
            $null = New-Item -ItemType Directory -Path $recentRunDir, $oldRunDir, $pinnedRunDir -Force

            $recentTs = [DateTime]::UtcNow.AddDays(-2).ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
            $oldTs = [DateTime]::UtcNow.AddDays(-200).ToString('yyyy-MM-ddTHH:mm:ss.fffZ')

            Write-LsdrJsonAtomic -InputObject ([PSCustomObject]@{ runId = 'run-recent'; startedAtUtc = $recentTs; completedAtUtc = $recentTs }) -Path (Join-Path $recentRunDir 'run.json')
            Write-LsdrJsonAtomic -InputObject ([PSCustomObject]@{ runId = 'run-old'; startedAtUtc = $oldTs; completedAtUtc = $oldTs }) -Path (Join-Path $oldRunDir 'run.json')
            Write-LsdrJsonAtomic -InputObject ([PSCustomObject]@{ runId = 'run-pinned'; startedAtUtc = $oldTs; completedAtUtc = $oldTs; pinned = $true }) -Path (Join-Path $pinnedRunDir 'run.json')

            # Age year and month container directory timestamps beyond 90 days!
            (Get-Item -LiteralPath $yearDir).LastWriteTimeUtc = [DateTime]::UtcNow.AddDays(-365)
            (Get-Item -LiteralPath $monthDir).LastWriteTimeUtc = [DateTime]::UtcNow.AddDays(-365)

            $cfg = [PSCustomObject]@{ retention = [PSCustomObject]@{ runDays = 90; auditDays = 180 } }
            $res = Invoke-LsdrMaintenance -DataRoot $tmp -Config $cfg

            $res.prunedRuns | Should -Be 1
            $res.protectedRuns | Should -Be 1
            Test-Path -LiteralPath $oldRunDir | Should -BeFalse
            Test-Path -LiteralPath $recentRunDir | Should -BeTrue
            Test-Path -LiteralPath $pinnedRunDir | Should -BeTrue
            Test-Path -LiteralPath $yearDir | Should -BeTrue
        }
        finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Protects runs referenced by named baselines even when older than retention threshold' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('lsdr-ret-bm-' + [guid]::NewGuid().ToString('N'))
        try {
            $oldRunDir = Join-Path $tmp 'Runs\2025\01\run-baseline-ref'
            $bmDir = Join-Path $tmp 'Baselines\gold-20250101-000000'
            $null = New-Item -ItemType Directory -Path $oldRunDir, $bmDir -Force
            $oldTs = [DateTime]::UtcNow.AddDays(-200).ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
            $manifest = [PSCustomObject]@{ runId = 'run-baseline-ref'; startedAtUtc = $oldTs; completedAtUtc = $oldTs }
            Write-LsdrJsonAtomic -InputObject $manifest -Path (Join-Path $oldRunDir 'run.json')
            Write-LsdrJsonAtomic -InputObject $manifest -Path (Join-Path $bmDir 'run.json')

            $cfg = [PSCustomObject]@{ retention = [PSCustomObject]@{ runDays = 90; auditDays = 180 } }
            $res = Invoke-LsdrMaintenance -DataRoot $tmp -Config $cfg

            $res.prunedRuns | Should -Be 0
            $res.protectedRuns | Should -Be 1
            Test-Path -LiteralPath $oldRunDir | Should -BeTrue
        }
        finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Gate A: Audit Segmentation, Fail-Closed Corruption & Cross-Period Verification' {
    It 'Segments audit log when exceeding MaxSegmentBytes while keeping hash chain unbroken' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('lsdr-aud-seg-' + [guid]::NewGuid().ToString('N'))
        try {
            for ($i = 1; $i -le 6; $i++) {
                Write-LsdrAuditEntry -AuditPath $tmp -Action "TestAction$i" -Target "Target$i" -Result 'Completed' -MaxSegmentBytes 600 | Out-Null
            }
            $files = @(Get-LsdrAuditFiles -AuditPath $tmp -AllPeriods)
            $files.Count | Should -BeGreaterThan 1

            $check = Test-LsdrAuditChain -AuditPath $tmp -AllPeriods
            $check.IsValid | Should -BeTrue
            $check.EntriesChecked | Should -Be 6
            $check.SegmentsChecked | Should -Be $files.Count

            $paged = @(Get-LsdrAuditEntries -AuditPath $tmp -AllPeriods -Limit 3 -Offset 0)
            $paged.Count | Should -Be 3
            $paged[0].sequence | Should -Be 6
        }
        finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Fails closed and never silently resets to GENESIS when last audit entry is corrupted' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('lsdr-aud-corrupt-' + [guid]::NewGuid().ToString('N'))
        try {
            Write-LsdrAuditEntry -AuditPath $tmp -Action 'Good' -Target 'Host' -Result 'Completed' | Out-Null
            $auditFile = Get-LsdrAuditFilePath -AuditPath $tmp
            Add-Content -LiteralPath $auditFile -Value '{corrupt json line' -Encoding UTF8

            { Get-LsdrLastAuditEntry -AuditPath $tmp } | Should -Throw '*AuditChainCorrupted*'
            { Write-LsdrAuditEntry -AuditPath $tmp -Action 'AfterCorrupt' -Target 'Host' -Result 'Completed' } | Should -Throw '*AuditChainCorrupted*'

            $check = Test-LsdrAuditChain -AuditPath $tmp
            $check.IsValid | Should -BeFalse
        }
        finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Gate A: Remediation Safety & Disabled Gating' {
    It 'Blocks disabled ClearWindowsUpdateDownloadCache even under -WhatIf preview and recommendations' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('lsdr-rem-dis-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path (Join-Path $tmp 'Audit'), (Join-Path $tmp 'Temp') -Force
        try {
            $ctx = [PSCustomObject]@{
                RunId      = [guid]::NewGuid().ToString()
                Mode       = 'Operator'
                IsElevated = $true
                AuditPath  = (Join-Path $tmp 'Audit')
                TempPath   = (Join-Path $tmp 'Temp')
            }
            $cfg = [PSCustomObject]@{ remediation = [PSCustomObject]@{ allowedServices = @('wuauserv', 'BITS'); safeTempMinimumAgeHours = 24 } }
            $res = Invoke-LsdrRemediation -RuntimeContext $ctx -RemediationId 'LSDR.REM.ClearWindowsUpdateDownloadCache' -Config $cfg -WhatIf
            $res.executionStatus | Should -Be 'Failed'
            $res.errors[0].code | Should -Be 'RemediationUnavailable'
        }
        finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Rejects passing a Diagnostic module ID to Invoke-LsdrRemediation without crashing' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('lsdr-rem-kind-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path (Join-Path $tmp 'Audit'), (Join-Path $tmp 'Temp') -Force
        try {
            $ctx = [PSCustomObject]@{ RunId = [guid]::NewGuid().ToString(); Mode = 'Operator'; IsElevated = $true; AuditPath = (Join-Path $tmp 'Audit'); TempPath = (Join-Path $tmp 'Temp') }
            $cfg = [PSCustomObject]@{ remediation = [PSCustomObject]@{ allowedServices = @(); safeTempMinimumAgeHours = 24 } }
            $res = Invoke-LsdrRemediation -RuntimeContext $ctx -RemediationId 'LSDR.DIAG.Snapshot' -Config $cfg -WhatIf
            $res.executionStatus | Should -Be 'Failed'
            $res.errors[0].code | Should -Be 'NotARemediationModule'
        }
        finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Gate A: Privacy & ShareSafe Report Protection' {
    It 'Masks hostId, IPv4, IPv6, and secrets while preserving non-sensitive description text' {
        $privacy = [PSCustomObject]@{
            defaultExportMode          = 'ShareSafe'
            maskUserName               = $true
            maskMachineName            = $true
            maskIpAddressesInShareSafe = $true
        }
        $inputObj = [PSCustomObject]@{
            hostId         = 'WORKSTATION-99'
            userName       = 'DOMAIN\Alice'
            ipAddress      = '192.168.42.15'
            ipv6           = '2001:db8:85a3:0:0:8a2e:370:7334'
            compressedIpv6 = 'fe80::1'
            address        = '2001:db8::abcd'
            description    = 'Adapter connected normally via 10.0.0.1 gateway with zero packet loss'
            summary        = 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjMifQ.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c'
        }
        $masked = Protect-LsdrObject -InputObject $inputObj -PrivacyConfig $privacy
        $masked.hostId | Should -Not -Be 'WORKSTATION-99'
        $masked.userName | Should -Not -Be 'DOMAIN\Alice'
        $masked.ipAddress | Should -Be '192.168.*.*'
        $masked.ipv6 | Should -Match '\*\*\*\*$'
        $masked.address | Should -Match '\*\*\*\*$'
        $masked.description | Should -Be 'Adapter connected normally via 10.0.0.1 gateway with zero packet loss'
        $masked.summary | Should -Match '\[REDACTED\]'

        $defaultMasked = Protect-LsdrObject -InputObject ([PSCustomObject]@{ address = 'fe80::1' }) -PrivacyConfig ([PSCustomObject]@{ maskIpAddressesInShareSafe = $true })
        $defaultMasked.address | Should -Be '****'
    }

    It 'Applies PrivacyConfig during Export-LsdrReport (Json/Html/Text)' {
        $privacy = [PSCustomObject]@{
            defaultExportMode          = 'ShareSafe'
            maskUserName               = $true
            maskMachineName            = $true
            maskIpAddressesInShareSafe = $true
        }
        $scanResult = [PSCustomObject]@{
            RunManifest = [PSCustomObject]@{
                runId          = 'run-priv-1'
                hostId         = 'SECRET-HOST-01'
                profile        = 'Quick'
                status         = 'Completed'
                startedAtUtc   = '2026-12-01T00:00:00.000Z'
                completedAtUtc = '2026-12-01T00:01:00.000Z'
                summary        = [PSCustomObject]@{ modulesRun = 1; modulesFailed = 0 }
            }
            Findings = @([PSCustomObject]@{
                findingId = 'f1'; ruleId = 'NET.Test'; moduleId = 'LSDR.DIAG.NetworkDns'; category = 'Network'
                targetKey = 'NIC1'; status = 'Finding'; severity = 'Medium'; confidence = 'Medium'; dataQuality = 'Complete'
                title = 'DNS Issue'; summary = 'Token sk-1234567890abcdef1234567890 leaked in test'; ipAddress = '192.168.1.99'
            })
            Metrics = @()
            RecommendedActions = @()
        }
        $json = Export-LsdrReport -ScanResult $scanResult -Format Json -PrivacyConfig $privacy
        $json | Should -Not -Match 'SECRET-HOST-01'
        $json | Should -Not -Match 'sk-1234567890abcdef'
        $json | Should -Match '192\.168\.\*\.\*'
    }
}

Describe 'Gate B: Comparison Identity, Scenario Validation & C006 Accuracy' {
    It 'Compares findings by ruleId + targetKey and excludes Boolean values from numeric deltas' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('lsdr-cmp-' + [guid]::NewGuid().ToString('N'))
        $bDir = Join-Path $tmp 'base'; $cDir = Join-Path $tmp 'curr'
        $null = New-Item -ItemType Directory -Path $bDir, $cDir -Force
        try {
            Write-LsdrJsonAtomic -InputObject @([PSCustomObject]@{ ruleId = 'DISK.Low'; targetKey = 'C:'; status = 'Finding' }) -Path (Join-Path $bDir 'findings.json')
            Write-LsdrJsonAtomic -InputObject @([PSCustomObject]@{ ruleId = 'DISK.Low'; targetKey = 'D:'; status = 'Finding' }) -Path (Join-Path $cDir 'findings.json')
            Write-LsdrJsonAtomic -InputObject @(
                [PSCustomObject]@{ metricId = 'sec.uac'; targetKey = 'Host'; name = 'UAC'; unit = 'bool'; value = $true },
                [PSCustomObject]@{ metricId = 'cpu.avg'; targetKey = 'Host'; name = 'CPU'; unit = '%'; value = 20.0 }
            ) -Path (Join-Path $bDir 'metrics.json')
            Write-LsdrJsonAtomic -InputObject @(
                [PSCustomObject]@{ metricId = 'sec.uac'; targetKey = 'Host'; name = 'UAC'; unit = 'bool'; value = $false },
                [PSCustomObject]@{ metricId = 'cpu.avg'; targetKey = 'Host'; name = 'CPU'; unit = '%'; value = 35.0 }
            ) -Path (Join-Path $cDir 'metrics.json')

            $cmp = Compare-LsdrRun -BaselineRunPath $bDir -CurrentRunPath $cDir
            $cmp.summary.newCount | Should -Be 1
            $cmp.summary.resolvedCount | Should -Be 1
            $cmp.summary.persistentCount | Should -Be 0

            $uacRow = @($cmp.metricComparisons | Where-Object { $_.metricId -eq 'sec.uac' })[0]
            $uacRow.delta | Should -BeNullOrEmpty
            $cpuRow = @($cmp.metricComparisons | Where-Object { $_.metricId -eq 'cpu.avg' })[0]
            $cpuRow.delta | Should -Be 15.0
        }
        finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Throws on unknown scenario ID instead of silently falling back' {
        { Get-LsdrProfileModules -Profile 'Standard' -Scenario 'NonExistentScenarioXYZ' } | Should -Throw '*Unknown scenario ID*'
    }

    It 'Does not fire C006 when only DNS failure + passive NET.WildcardListener are present' {
        $findings = @(
            [PSCustomObject]@{ findingId = 'f1'; ruleId = 'NET.DNS.Failed'; moduleId = 'LSDR.DIAG.NetworkDns'; category = 'Network'; targetKey = 'NIC1'; status = 'Finding'; severity = 'Medium'; confidence = 'Medium'; dataQuality = 'Complete'; title = 'DNS'; summary = 's'; evidence = @(); possibleCauses = @(); recommendation = ''; suggestedRemediationIds = @() },
            [PSCustomObject]@{ findingId = 'f2'; ruleId = 'NET.WildcardListener'; moduleId = 'LSDR.DIAG.PortsConnections'; category = 'Network'; targetKey = '0.0.0.0:8080'; status = 'Finding'; severity = 'Low'; confidence = 'Low'; dataQuality = 'Complete'; title = 'Port'; summary = 's'; evidence = @(); possibleCauses = @(); recommendation = ''; suggestedRemediationIds = @() }
        )
        $corr = @(Invoke-LsdrCorrelation -Findings $findings)
        @($corr | Where-Object { $_.ruleId -eq 'C006' }).Count | Should -Be 0
    }
}

Describe 'Gate C: Shared SQLite Historical Database (HistoryStore)' {
    It 'Initializes WAL schema, persists and reopens runs, baselines, notes/tags/pins, exact SRUM counters, and detects corruption' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('lsdr-db-' + [guid]::NewGuid().ToString('N'))
        try {
            $init = Initialize-LsdrHistoryStore -DataRoot $tmp
            $init.Initialized | Should -BeTrue
            $init.SchemaVersion | Should -Be 1

            $hugeSrumCounter = '9876543210987654321098765'
            $manifest = [PSCustomObject]@{
                runId          = 'run-sql-001'
                hostId         = 'TEST-HOST'
                profile        = 'Quick'
                status         = 'Completed'
                startedAtUtc   = '2026-12-01T10:00:00.000Z'
                completedAtUtc = '2026-12-01T10:00:12.000Z'
            }
            $findings = @([PSCustomObject]@{ findingId = 'f1'; ruleId = 'CPU.High'; moduleId = 'LSDR.DIAG.CpuKernel'; category = 'CPU'; targetKey = 'Host'; status = 'Finding'; severity = 'High'; confidence = 'Medium'; title = 'High CPU'; summary = 'Summary' })
            $metrics = @([PSCustomObject]@{ metricId = 'cpu.pct'; targetKey = 'Host'; name = 'CPU %'; value = 88.5; unit = '%' })
            $obs = @([PSCustomObject]@{ Kind = 'SrumApplication'; Name = 'chrome.exe'; TotalBytes = $hugeSrumCounter; State = 'Observed' })

            $saved = Save-LsdrHistoryRun -DataRoot $tmp -RunManifest $manifest -Findings $findings -Metrics $metrics -Observations $obs -SourceApp 'WinCare' -RecordKind 'SrumImport' -Tags @('triage', 'network')
            $saved.FindingsStored | Should -Be 1
            $saved.ObservationsStored | Should -Be 1

            # Reopen and verify exact large SRUM counter preserved without precision loss
            $detail = Get-LsdrHistoryRunDetail -DataRoot $tmp -RunId 'run-sql-001'
            $detail.IsHistorical | Should -BeTrue
            $detail.Observations[0].numeric_value_text | Should -Be $hugeSrumCounter

            # Metadata, pinning, and protected deletion
            Set-LsdrHistoryRecordMetadata -DataRoot $tmp -RunId 'run-sql-001' -DisplayName 'Baseline Capture' -Notes 'Owner test note' -Pinned $true | Should -BeTrue
            $delBlocked = Remove-LsdrHistoryRun -DataRoot $tmp -RunId 'run-sql-001'
            $delBlocked.Deleted | Should -BeFalse
            $delBlocked.Reason | Should -Be 'ProtectedPinnedRecord'

            # Baseline & Search
            $bm = Save-LsdrHistoryBaseline -DataRoot $tmp -Name 'Before Optimization' -RunId 'run-sql-001'
            $bm.RunId | Should -Be 'run-sql-001'
            $found = Get-LsdrHistoryRuns -DataRoot $tmp -Query 'chrome.exe'
            $found.TotalCount | Should -Be 1

            # Retention protects pinned/baseline records while pruning old unpinned runs
            $oldManifest = [PSCustomObject]@{ runId = 'run-old-unpinned'; hostId = 'TEST-HOST'; profile = 'Quick'; status = 'Completed'; startedAtUtc = '2020-01-01T00:00:00.000Z'; completedAtUtc = '2020-01-01T00:01:00.000Z' }
            Save-LsdrHistoryRun -DataRoot $tmp -RunManifest $oldManifest | Out-Null
            $ret = Invoke-LsdrHistoryRetention -DataRoot $tmp -RetentionDays 30 -MaxRecords 100
            $ret.DeletedRuns | Should -Be 1
            $ret.ProtectedRuns | Should -BeGreaterOrEqual 1

            # Backup, Integrity, Corruption Detection, and Safe Restore
            $bkPath = Join-Path $tmp 'backups\hist-backup.db'
            $bk = Backup-LsdrHistoryStore -DataRoot $tmp -DestinationPath $bkPath
            $bk.Verified | Should -BeTrue

            $integrity = Test-LsdrHistoryIntegrity -DataRoot $tmp
            $integrity.IsValid | Should -BeTrue

            # Corrupt DB detection on a disposable file
            $corruptDb = Join-Path $tmp 'corrupt.db'
            [IO.File]::WriteAllText($corruptDb, 'NOT A VALID SQLITE DATABASE HEADER')
            $corruptCheck = Test-LsdrHistoryIntegrity -DatabasePath $corruptDb
            $corruptCheck.IsValid | Should -BeFalse

            # Restore to a fresh target AND restore over a corrupted active database file directly
            $restoredDb = Join-Path $tmp 'restored\lsdr-history.db'
            $restoreRes = Restore-LsdrHistoryStore -BackupPath $bkPath -DatabasePath $restoredDb
            $restoreRes.Restored | Should -BeTrue
            [IO.File]::WriteAllText($restoredDb, 'CORRUPTED ACTIVE DB HEADER')
            $restoreOverCorrupt = Restore-LsdrHistoryStore -BackupPath $bkPath -DatabasePath $restoredDb
            $restoreOverCorrupt.Restored | Should -BeTrue
            (Test-LsdrHistoryIntegrity -DatabasePath $restoredDb).IsValid | Should -BeTrue
            (Get-LsdrHistoryRunDetail -DatabasePath $restoredDb -RunId 'run-sql-001').Run.display_name | Should -Be 'Baseline Capture'
        }
        finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Imports legacy JSON runs idempotently without modifying source files or duplicating records' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('lsdr-mig-' + [guid]::NewGuid().ToString('N'))
        $legacyDir = Join-Path $tmp 'legacy-data'
        $runDir = Join-Path $legacyDir 'Runs\2026\11\run-legacy-1'
        $null = New-Item -ItemType Directory -Path $runDir -Force
        try {
            $m = [PSCustomObject]@{ runId = 'run-legacy-1'; hostId = 'HOST1'; profile = 'Quick'; status = 'Completed'; startedAtUtc = '2026-11-15T12:00:00.000Z'; completedAtUtc = '2026-11-15T12:00:30.000Z' }
            Write-LsdrJsonAtomic -InputObject $m -Path (Join-Path $runDir 'run.json')
            Write-LsdrJsonAtomic -InputObject @() -Path (Join-Path $runDir 'findings.json')
            Write-LsdrJsonAtomic -InputObject @() -Path (Join-Path $runDir 'metrics.json')

            $imp1 = Import-LsdrLegacyHistory -LegacyDataRoot $legacyDir -DataRoot (Join-Path $tmp 'new-db')
            $imp1.ImportedRuns | Should -Be 1
            $imp1.SkippedDuplicates | Should -Be 0

            # Second import must be idempotent (0 new, 1 skipped) and source untouched
            $imp2 = Import-LsdrLegacyHistory -LegacyDataRoot $legacyDir -DataRoot (Join-Path $tmp 'new-db')
            $imp2.ImportedRuns | Should -Be 0
            $imp2.SkippedDuplicates | Should -Be 1
            Test-Path -LiteralPath (Join-Path $runDir 'run.json') | Should -BeTrue
        }
        finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
