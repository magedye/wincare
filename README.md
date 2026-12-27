# WinCare v2

Local-first Windows system diagnostics, investigation, maintenance, and historical-data management.

[![Build](https://img.shields.io/github/actions/workflow/status/magedye/wincare/ci.yml?branch=main)](https://github.com/magedye/wincare/actions)
[![Version](https://img.shields.io/badge/version-2.0.0--rc.2-blue)](VERSION)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)

## Overview

WinCare v2 is a unified Windows management, diagnostics, investigation, maintenance, and historical-data-management product. It consolidates **WinCare 4.x** (desktop shell and automation interface) and **LSDR 0.x** (internal diagnostics engine) into one authoritative source repository (`magedye/wincare`) with one authoritative product version (`VERSION`, currently `2.0.0-rc.2`).

The product is **local-first**, **read-only by default**, and targets **Windows PowerShell 5.1**. There is no resident service, no network dependency, and no persistent background monitoring.

## Main Capabilities

| Capability | Description |
|------------|-------------|
| System diagnostics | Health profiles (`Quick`, `Standard`, `Full`, `Custom`), symptom scenarios, correlation rules (`C001`–`C010`) |
| Windows Inspector | Structured automation interface for local discovery, search, watch, ports, SRUM, and reporting |
| Process investigation | Process trees, relationships, startup entries, services, scheduled tasks |
| Network investigation | Interfaces, routes, connections, DNS, offline SRUM CSV imports |
| Resource analysis | CPU, memory, disk, SMART, storage, and workspace analysis |
| Historical data management | Shared SQLite history, search, filter, pin, annotate, baseline, compare, archive, backup, restore |
| Governed remediation | Action preview, single-use expiring approval, execution, post-verification, audit chain, DPAPI recovery custody |
| Settings and favorites | Global and per-feature preferences, pinned features, saved view presets |
| Reporting | HTML, JSON, CSV, text reports; mandatory secret redaction and ShareSafe masking |

## Supported Windows Environments

- Windows 11 (qualified on Windows 11 builds 26100/26200). Windows 10 is not yet qualified.
- Windows PowerShell 5.1 (`powershell.exe`) - **mandatory runtime**
- PowerShell 7 (`pwsh.exe`) - supplementary compatibility verified for LSDR engine suites

## Runtime and Build Prerequisites

- Windows PowerShell 5.1 (`powershell.exe`)
- .NET Framework 4.x (built-in Windows WPF, `ZipArchive`, and `csc.exe` for SQLite adapter provenance verification)
- Pester 5.x (`5.5.0`–`5.9.x`, for test execution)
- PSScriptAnalyzer (for static analysis)
- Git (for clean-tree build provenance)

## Execution Models: Source Development vs. Packaged Product

WinCare enforces fail-closed engine integrity verification in **both** execution modes without disabling tamper detection or accepting arbitrary manifests:

- **Source-development mode (`SourceDevelopment`)**: In a Git source checkout, `Engine/LSDR/` contains engine source, tests, and quarantined references. Run `.\Tools\Build-WinCare.ps1 -PrepareDev` once (and after any engine source changes) to build and verify a clean runtime engine into the gitignored `.wincare-dev\Engine\LSDR` directory with an integrity pin at `.wincare-dev\engine-pin.json`.
- **Packaged-product mode (`Packaged`)**: `.\Tools\Build-WinCare.ps1 -OutputDirectory <fresh-dir>` builds the internal engine from `Engine/LSDR/`, verifies `Lsdr.Sqlite.dll` provenance, binds the exact engine manifest/verifier SHA-256 hashes and source commit into the packaged `Desktop/Engine.psm1`, and emits `WinCare-<version>-<Profile>.zip` plus `WinCare-<version>-<Profile>.manifest.json`. Packaged builds ignore `.wincare-dev/` completely and operate independently of any source checkout.

## Distribution Profiles

### Standard Distribution (default)

`WinCare-2.0.0-rc.2-Standard.zip` — unsigned scripts verified by SHA-256 (`WINCARE-MANIFEST.json` and `Engine/LSDR/PACKAGE-MANIFEST.json`). No signing certificate is required.

### Optional Signed Distribution

`WinCare-2.0.0-rc.2-Signed.zip` — built only when an explicit `-DistributionProfile Signed -SignerThumbprint <40-hex>` is supplied using an already available local Code Signing certificate. Enforces Authenticode verification and AllSigned readiness without generating, installing, or modifying certificates or host trust stores.

## Launch Instructions

### From a Clean Source Clone (Windows PowerShell 5.1)

```powershell
# 1. Clone the repository
git clone https://github.com/magedye/wincare.git
cd wincare

# 2. Prepare the verified local development engine (.wincare-dev/)
.\Tools\Build-WinCare.ps1 -PrepareDev

# 3. Run unified static analysis and PS 5.1 parse gate
.\Tools\Invoke-WinCareStaticAnalysis.ps1

# 4. Run active WinCare and LSDR tests (Pester 5.x under Windows PowerShell 5.1)
# The authoritative active test inventory is Tests\ActiveTestManifest.json.
Import-Module Pester -MinimumVersion 5.5.0 -MaximumVersion 5.999.999 -Force
Invoke-Pester -Path .\Tests\WinCare.Integration.Tests.ps1, .\Tests\TestSuiteSafety.Tests.ps1, .\Tests\BaselineStabilization.Tests.ps1
Invoke-Pester -Path .\Engine\LSDR\Tests\Unit, .\Engine\LSDR\Tests\Contract, .\Engine\LSDR\Tests\Safety
.\Engine\LSDR\Tests\Inspector\Run-Tests.ps1

# 5. Launch the WPF desktop console (STA Windows PowerShell 5.1)
.\Run.bat
# or directly in STA Windows PowerShell 5.1:
.\WinCare.ps1
```

### Building and Verifying the Standard Package

```powershell
# Build from a clean checkout to an output directory outside the repository
.\Tools\Build-WinCare.ps1 -OutputDirectory C:\Temp\wincare-build -LocalCandidate

# Extract and verify integrity independently of the source checkout
Expand-Archive -LiteralPath C:\Temp\wincare-build\WinCare-2.0.0-rc.2-Standard.zip -DestinationPath C:\Temp\wincare-app
.\Tools\Test-WinCarePackage.ps1 -PackageRoot C:\Temp\wincare-app -ExpectedProfile Standard
```

### From an Extracted Package

1. Verify the ZIP SHA-256 against the release checksum or `.manifest.json` receipt.
2. Extract `WinCare-2.0.0-rc.2-Standard.zip` to a local directory.
3. Run `.\Tools\Test-WinCarePackage.ps1 -PackageRoot . -ExpectedProfile Standard` to verify package and engine integrity.
4. Launch the WPF desktop console with `.\Run.bat` (or `.\WinCare.ps1` in STA Windows PowerShell 5.1), or run bounded CLI automation queries with `.\WinCare.ps1 -Feature <id>`. No source checkout is required.

## CLI and Automation Usage (`WinCare.ps1`)

Run all commands under Windows PowerShell 5.1 (`powershell.exe`):

```powershell
# List all registered WinCare features (JSON)
.\WinCare.ps1 -ListFeatures

# Verify internal engine integrity and execution binding
.\WinCare.ps1 -Feature package

# Check host readiness, permissions, and evidence sources
.\WinCare.ps1 -Feature readiness

# Read-only system health summary
.\WinCare.ps1 -Feature system

# Read-only LSDR health scan (Quick profile)
.\WinCare.ps1 -Feature diagnostics -Options @{ Profile = 'Quick' }

# Symptom scenario diagnostics
.\WinCare.ps1 -Feature scenario -InputValue SlowComputer

# Browse shared SQLite history
.\WinCare.ps1 -Feature history-data -Options @{ Operation = 'List' }

# Review management catalog (read-only)
.\WinCare.ps1 -Feature management

# Preview a governed remediation action (no system changes)
.\WinCare.ps1 -Feature action-preview -InputValue 'LSDR.REM.ClearDnsCache'
```

## Direct Internal LSDR Engine Invocation

The internal LSDR engine remains independently invocable for programmatic/CLI use via `Engine/LSDR/lsdr.ps1` (in source checkout or extracted package):

```powershell
.\Engine\LSDR\lsdr.ps1 -Action Doctor
.\Engine\LSDR\lsdr.ps1 -Action Scan -Profile Quick -Mode ReadOnly
.\Engine\LSDR\lsdr.ps1 -Action Scenario -Scenario SlowComputer
.\Engine\LSDR\lsdr.ps1 -Action Remediate -RemediationId LSDR.REM.ClearDnsCache -WhatIf
```

## Desktop Workflows

- **Dashboard**: Guided workflow bar (`Understand -> Diagnose -> Investigate -> Review Evidence -> Decide -> Act -> Verify -> Compare`), verified engine status, privilege/mode posture, real-evidence visual meters, and recent historical runs — with truthful 10-state KPI cards (`Not scanned`, `Collecting`, `Completed`, `Partial`, `Unavailable`, `Unsupported`, `Failed`, `Cancelled`, `Timed out`, `Historical`)
- **Health diagnostics & Symptom scenarios**: `Quick` / `Standard` / `Full` / `Custom` profiles, module coverage & finding breakdown meters, actionable fact-vs-hypothesis evidence formatting, and one-click navigation from findings to the relevant investigation view
- **Processes, Startup, Services, Tasks, Network, Projects, SRUM**: Focused read-only investigation views with fast row filtering and specialized column templates
- **Settings**: 11 validated preference categories with consistent Light, Dark, and System theming across all controls (including dropdowns, checkboxes, expanders, tables, and sidebar navigation)
- **Favorites**: Pinned features and saved view presets restoring both text and kind filters (navigation-only; never triggers automatic collection or mutations)
- **History & Data**: Shared SQLite history browsing, search, filter, pin, annotate, baseline, compare, archive, backup, restore, retention
- **Governed Management**: Proactive privilege and scope banners, explicit preview, 5-minute single-use approval with exact phrase, post-execution verification, hash-chained audit, DPAPI-protected recovery custody

## Historical Data Storage & Protection

- Shared SQLite database: `%LOCALAPPDATA%\LSDR\History\lsdr-history.db` (overridable via `-DataPath` in LSDR CLI)
- WinCare preferences, audit custody, and recovery records: `%LOCALAPPDATA%\WinCare\`
- Backups use SQLite's consistent backup mechanism; restore creates a verified pre-restore backup first and never overwrites native audit or DPAPI recovery custody
- Mandatory secret redaction cannot be disabled in preferences; ShareSafe masking protects exported reports

## Security Model

- Fail-closed SHA-256 verification of engine manifests, verifier scripts, and runtime files
- SHA-256 verification establishes package content integrity against the pinned manifest; it is not publisher authenticity. Authenticode publisher authentication is an optional Signed-profile control requiring a trusted certificate
- Trusted module discovery without executing module code
- `Lsdr.Sqlite.dll` source-to-binary IL and P/Invoke (`System32\winsqlite3.dll`) provenance verified by `.\Engine\LSDR\Tools\Build-SqliteAdapter.ps1 -Verify`
- Host execution policy preserved; WinCare never runs `Set-ExecutionPolicy`, never installs certificates, never modifies trust stores, and never removes Mark-of-the-Web markers
- No `Invoke-Expression`, no encoded commands, no credential-vault workflows

## Repository Structure

| Directory / File | Purpose |
|------------------|---------|
| `Desktop/` | WPF presentation layer, request orchestration, engine verification, settings, history, governed management |
| `Engine/LSDR/` | Internal LSDR diagnostics & investigation engine (`Core/`, `Modules/`, `Profiles/`, `Rules/`, `Schemas/`, `Tools/`, `Tests/`) |
| `Configuration/` | Feature and application catalogs (`Apps.json`, `Features.json`, `DefaultSettings.json`) |
| `Packaging/` | Explicit release Package Manifest allowlist (separate from Feature Catalog and Active Test Manifest) |
| `Tools/` | Unified build (`Build-WinCare.ps1`), static analysis (`Invoke-WinCareStaticAnalysis.ps1`), package verifier (`Test-WinCarePackage.ps1`) |
| `Tests/` | Active WinCare integration, safety, baseline, candidate, and STA WPF qualification scripts plus `ActiveTestManifest.json` |
| `Docs/` | Coverage matrices, current candidate status, and preserved historical qualification records |
| `Legacy/` | Excluded historical material: upstream Win11Debloat reference, retired carried assets, and the retired APNI archive |
| `WinCare.ps1` / `Run.bat` | Product CLI/GUI entry point and Windows PowerShell 5.1 STA launcher |
| `VERSION` | Single authoritative product version (`2.0.0-rc.2`) |

## Contribution Guidance

See [AGENTS.md](AGENTS.md) and [.github/CONTRIBUTING.md](.github/CONTRIBUTING.md).

## Licensing

MIT License for owner-controlled code. See [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md) for attribution and third-party notices (including `Engine/LSDR/LICENSE`, `Engine/LSDR/NOTICE.md`, and upstream Raphire/Win11Debloat attribution).

## Transition from Previous Releases

WinCare v2 consolidates WinCare 4.x and LSDR 0.x under one product version line (`2.0.0-rc.2`). Previous version identifiers (`4.2.0-rc.4`, `4.3.0-rc.1`, `0.2.0-rc.7`, `0.3.0-rc.2`) remain preserved in Git history, tags, and historical records.
