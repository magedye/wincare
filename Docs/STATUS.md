# LSDR Toolkit - Build Status

Last updated: 2026-12-04. Product version: `0.3.0` (target release candidate `0.3.0-rc.1`).

## Summary of 0.3.0-rc.1 Evolution (from 0.2.0-rc.7)

1. **Critical Safety & Reliability Fixes (Phase 1):**
   - `Core/Storage.psm1`: `Invoke-LsdrMaintenance` now enumerates only validated individual run directories (`Runs\YYYY\MM\<RunId>` containing `run.json`), protects pinned runs and named baselines, and removes empty year/month containers only after confirming emptiness. `Write-LsdrJsonAtomic` uses `[System.IO.File]::Replace` for true atomic replacement.
   - `Core/Audit.psm1`: Added cross-process locking (`audit.lock`), automatic size-based segmentation (`7 MiB` threshold) preserving unbroken monthly hash chains across parts, fail-closed `AuditChainCorrupted` handling (never resetting silently to `GENESIS`), cross-period verification (`Test-LsdrAuditChain -AllPeriods`), and paginated history retrieval (`Get-LsdrAuditEntries`).
   - `Core/RemediationEngine.psm1` & remediation modules: Reused `Invoke-LsdrIsolatedProcess` async stream draining to eliminate redirected stdout/stderr deadlocks (including `RepairSystemFiles/Invoke.ps1`), enforced `Kind -eq 'Remediation'`, `Test-LsdrPathSafe`, `enabled -ne $false` (including previews and recommendations), exact identity matching, StrictMode-safe verification checks, temp-file cleanup in `finally`, temp-root reparse validation in `ClearSafeTempFiles`, and honest failure status on incomplete service restart in `RepairWindowsUpdateServices`.
   - `Core/Security.psm1` & `Core/Reporting.psm1`: Consolidated mandatory secret redaction (zero circular imports), fixed `Protect-LsdrObject` field matching (preserving non-sensitive `description`, masking `hostId` and IPv4/IPv6), wired `PrivacyConfig` / `ShareSafe` across `Console`/`Json`/`Text`/`Html` reports, and added strict HTML CSP.
   - `Core/Comparison.psm1`, `Core/DiagnosticsEngine.psm1`, `Core/Contracts.psm1`, `Core/ModuleRegistry.psm1`, `Core/InspectorRuntime.psm1`, `lsdr.ps1`: `ruleId + targetKey` comparison, Boolean metric delta exclusion, unknown scenario rejection, `C006` port-exposure separation, nested metric/finding validation, trailing separator guard in `Test-LsdrLegacyPath`, `run.json` persistence for saved Inspector queries, CLI `-Action Scenario` parameter overrides, consistent `Get-LsdrCliDataRoot`, nonzero `Doctor` exit on failure, and elimination of all live `.PSObject.Properties.Name -contains` StrictMode traps.
2. **Performance & CI (Phase 2):**
   - Bounded diagnostic parallelism in `Core/ModuleRunner.psm1` (`maxParallelModules: 3`) for independent read-only modules while keeping `CpuKernel` and `MemoryPressure` strictly isolated serially.
   - Fast ancestor-cached SHA-256 verification in `Tools/Test-WindowsInspectorPackage.ps1` and deterministic `ZipArchive` packaging in `Tools/Build-Release.ps1`.
   - GitHub Actions CI workflow (`.github/workflows/ci.yml`), expanded safety gates (`Tests/Safety/LegacyQuarantine.Tests.ps1`), and comprehensive regression suite (`Tests/Unit/Phase1AndHistoryStore.Tests.ps1`).
3. **Shared Embedded SQLite Historical Database (Phase 3):**
   - Qualified OS-native Microsoft-signed `System32\winsqlite3.dll` (`v3.53.4`) wrapped by self-compiled MIT-licensed `Core/Bin/Lsdr.Sqlite.dll` (`Core/Native/LsdrSqlite.cs`, `AnyCPU`, `[DefaultDllImportSearchPaths(DllImportSearchPath.System32)]`).
   - Authoritative shared storage API in `Core/HistoryStore.psm1`: WAL mode, versioned migrations, transactional writes, parameterized queries, exact large SRUM counter preservation, idempotent legacy JSON/JSONL import, integrity verification, online backup/restore (preserving native audit chains and DPAPI custody), relocation, and protected retention.

## Remaining Limitations

- Live state-changing remediation qualification on a disposable Windows VM remains separate; `LSDR.REM.ClearWindowsUpdateDownloadCache` remains `enabled: false`.
- `NetUsageMonitor` remains excluded.
- Hosted GitHub Actions execution is pending remote push/trigger (workflows are defined and locally verified).
