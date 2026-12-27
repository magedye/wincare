# Contributing to WinCare

Thank you for your interest in contributing to **WinCare v2** (`magedye/wincare`), the local-first Windows PowerShell 5.1 graphical and automation product with its integrated internal **LSDR** diagnostics engine (`Engine/LSDR/`).

## Repository and Runtime Standards

- **Target branch**: `main`.
- **Mandatory runtime**: Windows PowerShell 5.1 (`powershell.exe`). Avoid PowerShell 7-only syntax or APIs (including 3-argument `Join-Path`) in product code and mandatory test suites.
- **Version authority**: `VERSION` at the repository root is the single source of truth for the product version. Do not hardcode product version strings in scripts or manifests.
- **Language**: English-only product-generated UI, CLI outputs, reports, identifiers, and engineering documentation.
- **Execution policy**: Never add execution-policy bypass flags, automatic certificate installation, trust-store edits, or Mark-of-the-Web removal.
- **Safety boundaries**: Preserve fail-closed SHA-256 package/file verification, trusted module registration, central authorization for state-changing actions, DPAPI recovery custody, and mandatory secret redaction. Never access credentials or activate credential vault workflows.

## Local Development and Verification (Windows PowerShell 5.1)

1. Prepare the verified local development engine from a clean clone:

```powershell
.\Tools\Build-WinCare.ps1 -PrepareDev
```

2. Run the unified static-analysis and PS 5.1 parser gate (must be zero errors):

```powershell
.\Tools\Invoke-WinCareStaticAnalysis.ps1
```

3. Verify `Lsdr.Sqlite.dll` source-to-binary provenance:

```powershell
.\Engine\LSDR\Tools\Build-SqliteAdapter.ps1 -Verify
```

4. Run the active Pester 5.x test suites under Windows PowerShell 5.1:

```powershell
# Tests/ActiveTestManifest.json is the authoritative active test inventory.
Import-Module Pester -MinimumVersion 5.5.0 -MaximumVersion 5.999.999 -Force
Invoke-Pester -Path .\Tests\WinCare.Integration.Tests.ps1, .\Tests\TestSuiteSafety.Tests.ps1, .\Tests\BaselineStabilization.Tests.ps1
Invoke-Pester -Path .\Engine\LSDR\Tests\Unit, .\Engine\LSDR\Tests\Contract, .\Engine\LSDR\Tests\Safety
.\Engine\LSDR\Tests\Inspector\Run-Tests.ps1
```

5. Build and verify a local Standard package to a fresh directory outside the checkout:

```powershell
.\Tools\Build-WinCare.ps1 -OutputDirectory 'C:\Temp\wincare-build' -DistributionProfile Standard -LocalCandidate
```

## Pull Request Expectations

- Keep changes focused and preserve backward compatibility for existing CLI feature IDs and automation contracts.
- Add targeted Pester regression tests for bug fixes and new behaviors without mutating host workstation state.
- Distinguish local qualification results from hosted GitHub Actions CI execution.
