# Contributing to WinCare

Thank you for your interest in contributing to **WinCare** (`magedye/wincare`), the local-first Windows PowerShell 5.1 graphical and automation shell backed by the pinned **LSDR Toolkit** engine.

## Repository and Runtime Standards

- **Target branch**: `main`.
- **Mandatory runtime**: Windows PowerShell 5.1 (`powershell.exe`). Avoid PowerShell 7-only syntax or APIs in product modules.
- **Language**: English-only product-generated UI, CLI outputs, reports, identifiers, and engineering documentation.
- **Execution policy**: Never add execution-policy bypass flags, automatic certificate installation, trust-store edits, or Mark-of-the-Web removal.
- **Safety boundaries**: Preserve exact SHA-256 package/file verification, trusted module registration, central authorization for state-changing actions, and mandatory secret redaction. Never access credentials or activate credential vault workflows.

## Local Development and Verification

1. Run PSScriptAnalyzer static checks (must be zero `Error` diagnostics):

```powershell
foreach ($target in @('WinCare.ps1', 'Integration', 'Tools')) {
    Invoke-ScriptAnalyzer -Path $target -Recurse -Severity Error
}
```

2. Run the WinCare Integration Pester suite:

```powershell
Invoke-Pester -Path .\Tests\WinCare.Integration.Tests.ps1
```

3. Build local Standard or Signed candidates against the pinned LSDR release ZIP:

```powershell
.\Tools\Build-WinCareCandidate.ps1 -LsdrZip '<path-to-LSDR-Standard.zip>' -OutputDirectory '<fresh-dir>' -DistributionProfile Standard -LocalCandidate
```

## Pull Request Expectations

- Keep changes focused and preserve backward compatibility for existing CLI feature IDs and automation contracts.
- Add targeted Pester regression tests for bug fixes and new behaviors without mutating host workstation state.
- Distinguish local test execution from hosted GitHub Actions CI execution.
