# WinCare v2 Changelog

## [2.0.0-rc.2] — Architectural Consolidation & Integration Hardening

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
