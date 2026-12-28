# WinCare v2 Changelog

## [2.0.0-rc.4] - Diagnostic Intelligence & Actionability

Diagnostic accuracy, evidence fidelity, and actionability improvements based on owner-side execution findings, published as a pre-release candidate (unsigned Standard profile; not GA).

- **Release identity**: `VERSION` advanced to `2.0.0-rc.4`; historical `2.0.0-rc.3` and `2.0.0-rc.2` tags and qualification records preserved unchanged.
- **CPU semantics**: Cumulative process CPU share (`KernelModeTime + UserModeTime` over process lifetime) is now explicitly separated from sampled interval process utilization; `PROC.HighCpu` is a neutral lifetime-attribution observation and no longer infers runaway behavior from cumulative share.
- **Correlation evidence**: C005/C007/C008/C009/C010 require target-aware, time-aligned evidence; seven-day event aggregates no longer support 72-hour temporal claims, pending reboot/unrelated stopped services no longer imply update failures, and correlation findings carry assertion type, source identifiers, observation windows, and propagated data quality.
- **Data quality**: Event-log and Windows Update collectors distinguish observed-zero queries from access-denied/unsupported/failed queries; unavailable values are reported as `Unknown` and module status reflects incomplete metrics.
- **Provenance**: Runtime product version resolves authoritative `VERSION` (`2.0.0-rc.4`) while reporting internal LSDR engine release `0.3.0` separately; obsolete `0.2.0` active metadata removed.
- **Disk and recommendations**: Target-aware `ClearSafeTempFiles` recommendations are limited to the current-user temp-root volume, with read-only bounded storage summaries, estimated-vs-observed-vs-actual space distinctions, deduplicated recommendations retaining related findings, and enriched expected benefit/prerequisites/verification fields.
- **Service and crash context**: Stopped-service findings distinguish observed state from confirmed failure and include startup/application/dependency/failure-event context; application crashes are grouped by application, faulting module, exception code, and timestamps.
- **Presentation and verification**: CLI and Desktop evidence views expose data quality, assertion type, and enriched recommendation fields; sanitized regression coverage added under `Engine/LSDR/Tests/Unit/DiagnosticIntelligence.Tests.ps1`.

### Historical Version Lineage Preserved
- WinCare `2.0.0-rc.3` (qualified candidate at `b9526cb`; annotated tag `v2.0.0-rc.3`; local candidate records retained)
- WinCare `2.0.0-rc.2` (published prerelease tag `v2.0.0-rc.2` at `5bc7547`; local consolidated candidate records retained)
- WinCare `4.2.0-rc.4`
- WinCare `4.3.0-rc.1`
- LSDR `0.2.0-rc.7`
- LSDR `0.3.0-rc.2`

## [2.0.0-rc.3] - Baseline Stabilization & Operational Qualification

Consolidates the independently accepted baseline stabilization and prepares the bounded RC.3 operational qualification candidate.

- **Release identity**: `VERSION` advanced to `2.0.0-rc.3`; historical `2.0.0-rc.2` tags and qualification records preserved unchanged.
- **Retired functionality removal**: APNI runtime modules/routes removed from active execution; historical APNI evidence archived under `Legacy/APNI/`.
- **Repository hygiene**: obsolete Win11Debloat assets/tests archived under `Legacy/Retired-WinCare-Carried-Assets/`; active test inventory recorded in `Tests/ActiveTestManifest.json`.
- **Packaging integrity**: explicit packaged `Packaging/PackageManifest.json` allowlist with fail-closed forbidden-path enforcement in build and package verifier; historical qualification records excluded from package payload.
- **Verification fixes**: corrected interactive `lsdr.ps1` progress callback signature, test-harness sequencing/assertion defects, and CI wrapper exit-code capture; all changes preserve timeouts, assertions, security controls, and thresholds.
- **CI qualification**: hosted Windows CI runs static analysis, PS 5.1/PS 7 suites, Inspector tests, extracted-package harnesses (Desktop, Preferences, History, Interop, Candidate, Unified Desktop, Management), and deterministic double-build verification.

### Historical Version Lineage Preserved
- WinCare `2.0.0-rc.2` (published prerelease tag `v2.0.0-rc.2` at `5bc7547`; local consolidated candidate records retained)
- WinCare `4.2.0-rc.4`
- WinCare `4.3.0-rc.1`
- LSDR `0.2.0-rc.7`
- LSDR `0.3.0-rc.2`

## [2.0.0-rc.2] - Architectural Consolidation & Integration Hardening

Consolidates WinCare 4.x and LSDR 0.x into one coherent, independently buildable Windows PowerShell 5.1 product repository (`magedye/wincare`).

### Architectural & Engineering Highlights
- **Single Product Version Authority**: Root `VERSION` (`2.0.0-rc.2`) is the sole authoritative product version read at runtime and build time (`Get-WinCareProductVersion`); removed duplicate hardcoded product versions from `Desktop/Features.psd1` and build/CI scripts.
- **Explicit Source-Development vs. Packaged Engine Integrity**: Replaced legacy external LSDR ZIP pins in `Desktop/Engine.psm1` with build-time cryptographic binding for `Packaged` builds and an explicit, verified `.wincare-dev` preparation workflow (`Tools/Build-WinCare.ps1 -PrepareDev`) for `SourceDevelopment`, preserving fail-closed tamper detection (including runtime `.json`, `.psm1`, extra-file, and manifest tampering) across both modes.
- **Single Authoritative Build Entry Point**: Replaced `Tools/Build-WinCareCandidate.ps1` with `Tools/Build-WinCare.ps1`, coordinating internal LSDR preparation, `Lsdr.Sqlite.dll` IL/P/Invoke provenance verification (`Build-SqliteAdapter.ps1 -Verify`), deterministic ZIP packaging, `WINCARE-MANIFEST.json`, and consistent `.manifest.json` build receipts exposing both `artifact` and `zipFileName`.
- **Verification & Tooling Alignment**: Added `Tools/Invoke-WinCareStaticAnalysis.ps1` and `Tools/Test-WinCarePackage.ps1`; repaired `Desktop/Providers.psm1` (`Configuration/` path), `Tests/WinCare.Integration.Tests.ps1` (`Desktop/` path and strengthened tamper tests), and Windows PowerShell 5.1 compatibility in LSDR unit/contract tests; aligned CI (`.github/workflows/ci.yml`) to run mandatory qualification under Windows PowerShell 5.1 + Pester 5.x with clean-clone build, extracted-package smoke tests, and STA WPF verification.
- **Documentation & Governance Alignment**: Aligned `README.md`, `RELEASE-NOTES.md`, `.github/CONTRIBUTING.md`, and `NOTICE.md` with verified interfaces while preserving historical qualification records and upstream attribution.

### Historical Version Lineage Preserved
- WinCare `4.2.0-rc.4` (previous published prerelease)
- WinCare `4.3.0-rc.1` (previous local candidate)
- LSDR `0.2.0-rc.7` (previous published prerelease)
- LSDR `0.3.0-rc.2` (previous standalone engine candidate)

All previous version identifiers remain preserved in original Git history, tags, and release artifacts.
