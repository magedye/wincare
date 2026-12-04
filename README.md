# WinCare v2

Local-first Windows system diagnostics, investigation, maintenance, and historical-data management.

[![Build](https://img.shields.io/github/actions/workflow/status/magedye/wincare/ci.yml?branch=main)](https://github.com/magedye/wincare/actions)
[![Version](https://img.shields.io/badge/version-2.0.0-blue)](VERSION)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)

## Overview

WinCare v2 is a unified Windows management, diagnostics, investigation, maintenance, and historical-data-management product. It consolidates **WinCare 4.x** (desktop shell and automation interface) and **LSDR 0.x** (internal diagnostics engine) into one authoritative source repository.

The product is **local-first**, **read-only by default**, and targets **Windows PowerShell 5.1**. There is no resident service, no network dependency, and no persistent background monitoring.

## Main Capabilities

| Capability | Description |
|------------|-------------|
| System diagnostics | Health profiles, symptom scenarios, correlation rules (C001–C010) |
| Windows Inspector | Structured automation interface for local discovery and reporting |
| Process investigation | Process trees, relationships, startup entries, services, scheduled tasks |
| Network investigation | Interfaces, routes, connections, DNS, offline SRUM imports |
| Resource analysis | CPU, memory, disk, SMART, storage analysis |
| Historical data management | SQLite history, search, filter, pin, annotate, baseline, compare, archive, backup, restore |
| Governed remediation | Action preview, approval, execution, audit, recovery |
| Settings and favorites | Global and per-feature preferences, pinned features, saved presets |
| Reporting | HTML, JSON, CSV, text reports; ShareSafe masking |

## Supported Windows Environments

- Windows 10 and Windows 11 (current and recent builds)
- Windows PowerShell 5.1 (mandatory runtime)
- PowerShell 7 compatibility verified where supported

## Runtime and Build Prerequisites

- Windows PowerShell 5.1 (`powershell.exe`)
- Pester 5.x (for test execution)
- PSScriptAnalyzer (for static analysis)
- .NET Framework (for WPF and ZipArchive)

## Download

### Standard Distribution (default)

Download `WinCare-2.0.0-Standard.zip` from the [Releases](https://github.com/magedye/wincare/releases) page. No signing certificate required.

### Optional Signed Distribution

Download `WinCare-2.0.0-Signed.zip` for managed environments requiring Authenticode and AllSigned qualification. Signing resources must be separately available.

## Launch Instructions

### From Source

```powershell
# Clone the repository
git clone https://github.com/magedye/wincare.git
cd wincare

# Validate prerequisites
.\Tools\Invoke-LsdrStaticAnalysis.ps1

# Run tests
Invoke-Pester -Path .\Tests

# Build the product
.\Tools\Build-Release.ps1 -ReleaseCandidate 2.0.0

# Run WinCare (read-only by default)
.\WinCare.ps1 -Action Doctor
.\WinCare.ps1 -Action Scan -Profile Quick -Mode ReadOnly
.\WinCare.ps1 -Action Scenario -Scenario SlowComputer
```

### From Extracted Package

1. Extract `WinCare-2.0.0-Standard.zip` to a local directory.
2. Run `.\WinCare.ps1 -Action Doctor` from the extracted directory.
3. No source tree required.

### Desktop GUI

The WPF desktop console launches from `WinCare.ps1` or `Run.bat`. Use `-Action Scan -Profile Quick -Mode ReadOnly` for a read-only health scan.

## Desktop Workflows

- **Scan**: Run a diagnostic profile (Quick / Standard / Full / Custom)
- **Scenario**: Diagnose a symptom scenario (e.g., SlowComputer)
- **Settings**: Configure appearance, display, diagnostics, reports, storage, security
- **Favorites**: Pin features, save view presets
- **Historical Data**: Browse, search, filter, pin, annotate, baseline, compare, archive, backup, restore
- **Management**: Process closure, startup changes, service management, cleanup, quarantine, recovery

## CLI and Automation Usage

```powershell
# Doctor / readiness check
.\WinCare.ps1 -Action Doctor

# Read-only scan
.\WinCare.ps1 -Action Scan -Profile Quick -Mode ReadOnly

# History
.\WinCare.ps1 -Action History

# Report for a specific run
.\WinCare.ps1 -Action Report -RunId <RunId>

# Maintenance (retention policy)
.\WinCare.ps1 -Action Maintenance

# Preview a remediation action (WhatIf)
.\WinCare.ps1 -Action Remediate -RemediationId LSDR.REM.ClearDnsCache -WhatIf
```

## Internal Engine Execution

The LSDR engine runs independently as `Engine/LSDR/lsdr.ps1`:

```powershell
.\Engine\LSDR\lsdr.ps1 -Action Doctor
.\Engine\LSDR\lsdr.ps1 -Action Scan -Profile Quick -Mode ReadOnly
```

## Settings

- **Global preferences**: theme, font size, density, time format, startup page
- **Per-feature settings**: default health profile, export format, output directory
- **Display settings**: default view mode (Structured / Compact / Detailed), max display rows (50–5000)
- **Data storage**: retention days, auto-save history, backup directory, protection of baselines
- **Security**: privilege banners, approval confirmation, mandatory secret redaction

## Favorites

Pin frequently used features and save view presets with filter and kind. Favorites open without automatically collecting data.

## Historical Data Management

Shared SQLite database under `%LOCALAPPDATA%\LSDR\History\lsdr-history.db`:

- Browse, search, filter historical runs
- Pin and protect important records
- Annotate with display names, notes, tags
- Save named baselines for comparison
- Compare two runs or baselines
- Archive and unarchive records
- Delete eligible records (pinned and baseline records protected)
- Backup and restore the database
- Retention policy and integrity checks

## Database Location

- LSDR: `%LOCALAPPDATA%\LSDR\History\lsdr-history.db`
- WinCare: `%LOCALAPPDATA%\WinCare\LSDR\History\lsdr-history.db` (shared)

Override with `-DataPath` on the command line.

## Data Protection

- No credentials, keys, tokens, or secure strings serialized
- ShareSafe masking in reports
- Audit chain: hash-chained audit records
- Recovery custody: protected recovery records for rollback
- SQLite backups use consistent snapshot method

## Backup and Restoration

- Backup the SQLite database using SQLite's consistent backup mechanism
- Restore creates a verified pre-restore backup (`.bak`) first
- Pinned and baseline records are protected from deletion
- Retention policy manages historical record lifecycle

## Governed Management and Recovery

- Every state-changing action requires preview and explicit approval
- Approvals expire after five minutes; single-use within the window
- Exact approval phrase required; wrong phrase rejected
- Consumed approvals cannot be reused
- Expired plans require fresh preview
- All actions audited; recovery records enable rollback

## Security Model

- Standard build: unsigned scripts, no project certificate required
- Signed build: Authenticode + AllSigned qualification, explicit profile
- Host execution policy preserved; never bypassed or modified
- No execution-policy changes, no remoting, no download-and-execute
- No plaintext credentials; no credential-vault workflows

## Qualification Boundaries

- Windows PowerShell 5.1 mandatory; GUI tests require STA apartment
- Local qualification on disposable targets only; never against owner's production settings
- No "Production Ready" claim without disposable Windows VM evidence
- Standard qualification: unit, contract, integration, safety, security, performance tests

## Architecture Overview

```
WinCare v2
├── Desktop/           # WPF presentation layer
├── Engine/LSDR/       # Internal diagnostics engine
├── Configuration/     # Apps, features, language settings
├── Tests/             # Unit, contract, integration tests
├── Tools/             # Build, static analysis, signing tools
├── Docs/              # Documentation
├── Legacy/Win11Debloat/ # Upstream reference (preserved)
├── WinCare.ps1        # CLI entry point
├── Run.bat            # Batch launcher
└── VERSION            # Product version (2.0.0)
```

## Repository Structure

| Directory | Contents |
|-----------|----------|
| `Desktop/` | WPF desktop application, settings, history, management |
| `Engine/LSDR/` | LSDR diagnostics engine (Core, Modules, Profiles, Rules, etc.) |
| `Configuration/` | Application and feature configuration (Apps, Features, Languages) |
| `Tests/` | Test suites (unit, contract, integration, GUI) |
| `Tools/` | Build, static analysis, packaging tools |
| `Docs/` | Documentation |
| `Legacy/Win11Debloat/` | Upstream Win11Debloat reference (preserved) |
| `.github/workflows/` | CI pipeline |

## Clean Clone Instructions

```powershell
# Fresh clone
git clone https://github.com/magedye/wincare.git D:\APP\WinCare
cd D:\APP\WinCare

# Build
.\Tools\Build-Release.ps1 -ReleaseCandidate 2.0.0

# Test
Invoke-Pester -Path .\Tests

# Run
.\WinCare.ps1 -Action Doctor
```

The fresh clone must build, test, package, and execute independently of any previous development paths.

## Build and Test Commands

```powershell
# Static analysis (must be error-free)
.\Tools\Invoke-LsdrStaticAnalysis.ps1

# All tests
Invoke-Pester -Path .\Tests

# Build release package
.\Tools\Build-Release.ps1 -ReleaseCandidate 2.0.0

# Build from clean tree (records commit SHA)
.\Tools\Build-Release.ps1
```

## Contribution Guidance

- Follow the engineering instructions in `AGENTS.md`
- Windows PowerShell 5.1 syntax only; no PS7-only operators
- `Set-StrictMode -Version Latest`; no global mutable state
- Approved `Verb-Noun` names; `[CmdletBinding()]`; typed parameters
- No `Invoke-Expression`, no encoded commands, no execution-policy bypass
- No generic "Fix All" or auto-fix features
- English-only runtime output
- All changes verified against acceptance criteria before commit

## Licensing

MIT License for owner-controlled code. Third-party notices preserved in `NOTICE.md`.

Upstream attribution:
- WinCare 4.x: original WinCare contributors
- LSDR 0.x: original LSDR contributors
- Win11Debloat: Raphire (MIT License) — preserved under `Legacy/Win11Debloat/`

## Transition from Previous Releases

WinCare v2 replaces WinCare 4.x and LSDR 0.x. Previous version identifiers (4.2.0-rc.4, 4.3.0-rc.1, 0.2.0-rc.7, 0.3.0-rc.2) remain in original Git history, tags, and release artifacts. The transition is an intentional owner-approved version reset. Version comparisons must not reject this migration as an unsupported downgrade.
