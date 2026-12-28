# WinCare 2.0.0-rc.4

WinCare `2.0.0-rc.4` is the diagnostic-intelligence and actionability pre-release candidate (unsigned Standard profile; not GA).

- **Diagnostic semantics**: separates cumulative CPU attribution from sampled interval utilization; requires target-aware and time-aligned evidence for correlation rules; prevents seven-day event aggregates from supporting 72-hour temporal claims; prevents pending reboot or unrelated stopped services from implying Windows Update failures.
- **Data quality and provenance**: classifies observed-zero versus unavailable/failed event queries, propagates incomplete data quality to module status, separates product `VERSION` from internal LSDR engine release, and removes obsolete active `0.2.0` metadata.
- **Target-aware disk and recommendations**: limits `ClearSafeTempFiles` to the current-user temp-root volume, provides bounded read-only storage summaries, distinguishes estimated vs observed vs actually reclaimed space, deduplicates recommendations while retaining related findings, and exposes expected benefit/prerequisites/action mode/evidence.
- **Service and crash context**: distinguishes observed stopped services from confirmed failures with dependency/failure-event context; groups application crashes by application, faulting module, exception code, and timestamps.
- **Scope limitations**: elevated remediation, live ETW/watch under Administrator, Signed/AllSigned distribution, Windows 10, Remaining/ServiceQualification targeted scenarios, and GA readiness remain unqualified. This release candidate is a GitHub Pre-release, not GA approval.

---

# WinCare 2.0.0-rc.3 (Historical)

WinCare `2.0.0-rc.3` is the baseline-stabilized RC.3 operational qualification candidate (unpublished, unsigned Standard profile; not GA).

- **Baseline stabilization**: independently accepted baseline merged into `main`; closure report preserved under `Docs/Qualification/`.
- **Retired functionality and assets**: APNI runtime removed with historical evidence archived under `Legacy/APNI/`; inactive Win11Debloat assets/tests archived under `Legacy/Retired-WinCare-Carried-Assets/`.
- **Explicit manifests**: packaged `Packaging/PackageManifest.json` allowlist enforced fail-closed in build and verifier; authoritative `Tests/ActiveTestManifest.json` reconciled with CI.
- **Qualification fixes**: corrected interactive LSDR scan progress signature and test/CI harness defects without weakening timeouts, assertions, thresholds, or security controls.
- **Scope limitations**: elevated remediation, live ETW/watch under Administrator, Signed/AllSigned distribution, Windows 10, Remaining/ServiceQualification targeted scenarios, and GA readiness remain unqualified. Hosted CI qualification applies only to the defined candidate scope.

---

# WinCare 2.0.0-rc.2 (Historical)

WinCare `2.0.0-rc.2` completes the architectural consolidation of WinCare and its internal LSDR diagnostics engine (`Engine/LSDR/`) into one independently buildable Windows PowerShell 5.1 product repository (`magedye/wincare`).

- **Unified Internal Engine Integration**: Eliminated external LSDR ZIP pin dependencies in `Desktop/Engine.psm1`. Packaged builds cryptographically bind their exact build-time engine manifest and verifier SHA-256 hashes (`ExecutionMode = 'Packaged'`), while clean source checkouts use an explicit verified preparation step (`.\Tools\Build-WinCare.ps1 -PrepareDev`, `ExecutionMode = 'SourceDevelopment'`). Both modes enforce fail-closed integrity and tamper verification.
- **Single Authoritative Build & Verification Tooling**: Consolidated product packaging into `Tools/Build-WinCare.ps1` (Standard default, optional Signed profile without generating/installing certificates), added source-to-binary IL/P/Invoke provenance verification for `Lsdr.Sqlite.dll` (`Engine/LSDR/Tools/Build-SqliteAdapter.ps1 -Verify`), and added `Tools/Invoke-WinCareStaticAnalysis.ps1` and `Tools/Test-WinCarePackage.ps1`.
- **Single Version Authority & Bug Fixes**: Derived runtime and package product version exclusively from root `VERSION`; fixed `Desktop/Providers.psm1` (`Configuration/` path resolution for `management`); repaired Windows PowerShell 5.1 compatibility in LSDR tests and `Tests/WinCare.Integration.Tests.ps1`.
- **Mandatory Windows PowerShell 5.1 CI Qualification**: Updated `.github/workflows/ci.yml` to run static analysis, SQLite provenance checks, Pester 5.x suites under Windows PowerShell 5.1, clean-clone Standard package builds, extracted-package smoke tests, and STA WPF desktop qualification.

---

# Historical Release Notes (Pre-Consolidation Lineage)

## WinCare 4.3.0-rc.1

WinCare `4.3.0-rc.1` pins and verifies LSDR `0.3.0-rc.1` (`e12643acc83241621b3637502be89194c2821572`) and introduces integrated reliability, performance, UX, Settings Center, Favorites, and shared local SQLite historical persistence improvements.

- **Critical Reliability & Safety Fixes**: Cross-month and segmented audit/recovery discovery across all active `*.recovery` files and `audit-YYYY-MM.partNNN.jsonl` segments without silent `GENESIS` resets; handle-bound custody file checks (`GetFileInformationByHandleEx`); `ServiceController` disposal; absent Explorer preference restoration (`RestoreToAbsent`); expired action-plan cleanup; GA and RC semantic version validation; and ShareSafe report privacy protection across LSDR report formats.
- **Performance Improvements**: Tamper-aware in-session engine proof reuse for read-only requests (full un-cached verification retained for `Package` and `ActionApply`), faster package/workspace path validation, bounded diagnostic parallelism in LSDR `0.3.0-rc.1` (isolating CPU/Memory modules serially), and faster WPF startup and cached navigation.
- **Shared SQLite Historical Database & History Management**: Shared local SQLite store (`%LOCALAPPDATA%\LSDR\History\lsdr-history.db`) over Windows-native `winsqlite3.dll` (via MIT-licensed `Lsdr.Sqlite.dll`, requiring no external server or third-party DB binary). New **History & data** (`history-data`) workflow supports browsing, search, pinning, archiving, notes/tags, baselines, comparison, legacy JSON/JSONL import, integrity check, backup/restore, and protected retention.
- **Professional WPF Desktop Shell, Settings Center & Favorites**: Light, Dark, and System themes, typography and density tokens, semantic button styling, collapsible/searchable grouped navigation, specialized column profiles per feature, 4 KPI cards, structured human-readable evidence with Raw JSON toggle and Copy, proactive privilege/historical banners, validated 11-category Settings Center (`settings`), and navigation-only Favorites & saved presets (`favorites`).
- **Continuous Integration**: Updated GitHub Actions workflow targeting `main`, covering PSScriptAnalyzer static analysis, WinCare `Integration/` Pester tests (`Tests/WinCare.Integration.Tests.ps1`), and legacy safety checks.

See [desktop coverage](Docs/Unified-UI-Coverage.md) and the [qualification record](Docs/Qualification/WinCare-4.3.0-rc.1.md).

## WinCare 4.2.0-rc.4

Review start, stop, restart and startup mode changes for eligible standalone Local Service registrations. Use an explicitly elevated WinCare session to approve individual service actions. The standard session keeps service actions in review mode. Dependencies and protected services are refused.

Remove eligible standalone current-user AppX registrations and reinstall from the original trusted source outside WinCare. Qualification used a disposable development registration. Store and enterprise removal scenarios and application-data recovery are outside the qualified scope. Cleanup review supports direct TypeScript incremental compiler caches alongside the existing pytest and Python cache formats. Windows customization adds reversible hidden-file visibility and taskbar alignment. Maintenance can flush the host DNS cache through the pinned LSDR engine after explicit approval.

Operational scope applies to the tested Windows 11 workstation and documented target classes. Protected or dependent services, unqualified app packages and cleanup targets, high-risk repairs, unrestricted restoration and credential-vault activation remain restricted. See [management coverage and recovery](Docs/Management-Coverage.md) and the [qualification record](Docs/Qualification/WinCare-4.2.0-rc.4.md).

Standard is the default download. Signed is optional for managed AllSigned hosts with existing publisher trust. Compare the ZIP SHA-256 against `SHA256SUMS.txt`, extract the entire archive and open `Run.bat`. Follow the host's effective Windows PowerShell policy. The GitHub prerelease distributes the exact qualified archives from `4c9b78cea5e3d379f50625ca4a1b2ac9b2d6b0ae`. The embedded `LocalCandidate` field and packaged documentation retain their qualification-time values. The tagged repository includes the final release documentation. Both packages pin the separately executable LSDR `0.2.0-rc.7`.

## WinCare 4.2.0-rc.3

Review and disable a current-user Run registration, then restore its exact original value and type from action history. Enable or disable one eligible current-user scheduled task and recover its earlier enabled state while its definition is unchanged. A separate approval also supports termination of one eligible graphical application.

The applications view supports removal of eligible unmanaged current-user MSI products. Windows customization supports changing and recovering the current-user file-extension preference. Temporary files supports permanent removal of one approved aged current-user temporary file through the pinned LSDR engine in an isolated staging folder.

The candidate is scoped to the tested workstation and targets. Services and additional customization remain subject to their specific qualification and authorization. [Management coverage and recovery](Docs/Management-Coverage.md).

## WinCare 4.2.0-rc.2

Request graceful closure of an eligible application from the shared process inventory. Close requests target one current-user graphical application in the current session and report whether that exact process exited. Forced termination remains preview-only.

Cleanup review includes tagged pytest caches and CPython bytecode with matching source. Confirm reversible quarantine and recovery with a button. An explicit phrase authorizes permanent removal of a single verified custody file on local NTFS. WinCare verifies removal and reports the file's measured allocation before removal. The allocation does not measure the change in volume-wide free space. [Management coverage and recovery](Docs/Management-Coverage.md).

## WinCare 4.2.0-rc.1

The unified desktop adds inspection and governed previews for startup, scheduled tasks, services, installed applications, Explorer preferences and LSDR maintenance. The qualified execution scope is one-file pytest cache quarantine and restoration under an explicitly selected local project. The pinned LSDR 0.2.0-rc.7 engine is unchanged. [Management coverage and recovery](Docs/Management-Coverage.md).

## WinCare 4.1.0-rc.4

The desktop adds health profiles, symptom and Custom module selection, stored diagnostic runs, named baselines and comparisons. Inspector views expose scoped discovery, search, configurable history, process watch, connection investigation and saved report opening. Users can filter and inspect evidence or export the displayed response directly. The pinned LSDR 0.2.0-rc.7 engine corrects persisted comparison under Windows PowerShell 5.1. See [desktop coverage](Docs/Unified-UI-Coverage.md).

## WinCare 4.1.0-rc.3

RC3 makes the Standard profile the default and retains the optional Signed profile. Both profiles pin and verify their matching LSDR 0.2.0-rc.6 package. The signed profile enforces Authenticode and does not fall back to the standard engine. The host Windows PowerShell policy controls whether scripts can run.

The shell and LSDR continue to support read-only investigation. The management catalog is informational. Partial evidence coverage, partial PowerShell 7 AllSigned support in Inspector, unavailable live per-process network byte totals and the existing remediation restrictions remain.
