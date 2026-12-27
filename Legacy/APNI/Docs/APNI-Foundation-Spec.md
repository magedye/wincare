# APNI Foundation — Implementation Specification

## Objective
Implement the first qualified Application & Process Network Intelligence foundation inside LSDR/WinCare. The initial outcome is a truthful, deterministic measurement toolkit and product integration that exposes only provider-verified byte evidence.

## Tech Stack
- Windows PowerShell 5.1 / PS 7 compatibility
- LSDR read-only modules
- WinCare WPF catalog-driven presentation
- Existing SQLite history
- Existing SRUM offline adapter

## Commands
- Focused accounting tests: `powershell.exe -NoProfile -NonInteractive -File .\Engine\LSDR\Tests\Inspector\Test-ApniAccounting.ps1`
- Static analysis: `powershell.exe -NoProfile -NonInteractive -File .\Tools\Invoke-WinCareStaticAnalysis.ps1`
- Existing network tests: `powershell.exe -NoProfile -NonInteractive -File .\Engine\LSDR\Tests\Inspector\Test-Network.ps1`
- Desktop candidate tests: `powershell.exe -NoProfile -NonInteractive -File .\Tests\Test-WinCareUnifiedDesktop.ps1`
- Package build: `powershell.exe -NoProfile -NonInteractive -File .\Tools\Build-WinCare.ps1`

## Project Structure
- `Engine/LSDR/Core/ApniAccounting.psm1` — deterministic accounting and sequence analysis
- `Engine/LSDR/Core/ApniObservation.psm1` — bounded provider, ownership, observation contracts
- `Engine/LSDR/Tests/Inspector/Test-ApniAccounting.ps1` — synthetic accounting fixtures
- `Docs/Qualification/APNI-*` — executed qualification evidence

## Boundaries
- Always: read-only collection, UTC timestamps, explicit units/layers, preserve unatttributed totals, preserve unrelated work.
- Ask First: elevated provider sessions, external packet tools, native P/Invoke providers, database migration, package publication.
- Never: fabricated traffic rankings, packet-tool installation, elevation automation, content decryption, credential/session access, persistent monitoring, external transmission.

## Success Criteria
1. A measured provider is demonstrated for inbound/outbound process-instance byte totals before live rankings are enabled.
2. Accounting, rankings, PID reuse, port reuse, scope separation, and sequence invariants pass synthetic tests.
3. The live observation contract reports provider/collector failure, cancellation, coverage, and ownership limitations truthfully.
4. APNI is registered in `Desktop/Features.psd1` and available through the existing automation dispatcher.
5. Existing baseline qualification and package identities remain unchanged.

## Open Questions / Technical Gate
The current standard-user session exposes the Kernel-Network ETW provider name but is not elevated. Kernel ETW and P/Invoke provider feasibility remain unverified until an authorized elevated/provider-enabled test is available.
