# WinCare 4.3.0-rc.1

WinCare provides an English Windows PowerShell 5.1 desktop and JSON CLI backed by the pinned, independently executable LSDR `0.3.0-rc.1`. WinCare is independently developed from the MIT-licensed Win11Debloat base. The combined distribution preserves the WinCare, Raphire, and LSDR notices. See [LICENSE](LICENSE), [NOTICE.md](NOTICE.md), and [release notes](RELEASE-NOTES.md).

Choose the **Standard** ZIP for environments whose policies allow unsigned scripts. Choose the optional **Signed** ZIP for managed `AllSigned` environments with an approved, trusted publisher. `RemoteSigned` may block unsigned files with the Internet Zone marker. Launchers inherit the effective Windows PowerShell execution policy and never bypass it, install certificates, modify trust stores, or remove downloaded-file markers automatically.

## Key Capabilities in 4.3.0-rc.1

- **Modern WPF Desktop Shell**: Light, Dark, and System themes, configurable font size and density tokens, collapsible and searchable grouped navigation, specialized column profiles per screen, 4 KPI summary cards, structured human-readable evidence with Raw JSON toggle and Copy, and proactive privilege/historical banners.
- **Dashboard & Favorites**: Overview of stored health diagnostics, recent historical runs, verified engine status, and active preferences. Pin, unpin, and reorder favorite screens or save reusable view presets; opening favorites navigates without automatically triggering heavy data collection.
- **Settings Center**: Validated, atomic per-user preferences across 11 categories with live theme/density application, section reset, restore defaults, and JSON import/export. Preferences are strictly isolated from trusted policies, credentials, and action approvals, and mandatory secret redaction cannot be disabled.
- **Shared Local SQLite Historical Database**: Both WinCare and standalone LSDR share `%LOCALAPPDATA%\LSDR\History\lsdr-history.db` (WAL mode, parameterized queries, exact large SRUM counter storage) accessed via the MIT-licensed `Lsdr.Sqlite.dll` adapter over Windows-native `winsqlite3.dll`. **History & data** (`history-data`) provides search, filtering, pinning, archiving, notes/tags, named baselines, run comparison, legacy JSON/JSONL import, integrity verification, online backup/restore, and protected retention.
- **Cross-Month Audit & Recovery Reliability**: Action History and Recovery discover all active recovery records across historical audit periods and segmented audit logs (`audit-YYYY-MM.partNNN.jsonl`) without silently resetting damaged hash chains.
- **Governed Management & Diagnostics**: Retains all existing WinCare & LSDR investigation, diagnostic profile/scenario, SRUM offline import, workspace cleanup, startup/task/service/application/customization management, and approval-gated action workflows.

## Examples from Windows PowerShell 5.1

```powershell
.\WinCare.ps1 -ListFeatures
.\WinCare.ps1 -Feature dashboard
.\WinCare.ps1 -Feature history-data
.\WinCare.ps1 -Feature readiness
.\WinCare.ps1 -Feature workspace -InputValue 'D:\My Project'
.\WinCare.ps1 -Feature srum -InputValue 'D:\Cases\Usage.csv'
```

The bundled engine remains directly executable through `Engine\LSDR\lsdr.ps1` and `Engine\LSDR\Inspect-Windows.ps1`. See [desktop coverage matrix](Docs/Unified-UI-Coverage.md), [management coverage and recovery guide](Docs/Management-Coverage.md), and [qualification record](Docs/Qualification/WinCare-4.3.0-rc.1.md).

## Building and Verifying Candidates

Build from a clean Git revision with `Tools\Build-WinCareCandidate.ps1` using the exact pinned LSDR `0.3.0-rc.1` Standard ZIP and a fresh output directory:

```powershell
.\Tools\Build-WinCareCandidate.ps1 `
  -LsdrZip 'D:\path\LSDR-0.3.0-rc.1-Standard.zip' `
  -OutputDirectory 'D:\path\out' `
  -DistributionProfile Standard `
  -LocalCandidate
```

Use `-DistributionProfile Signed` with the matching Signed LSDR `0.3.0-rc.1` ZIP and `-SignerThumbprint <thumbprint>` for the optional signed build, then verify the extracted Signed archive under effective `AllSigned`. Run `Invoke-Pester -Path .\Tests\WinCare.Integration.Tests.ps1` for integration module regression coverage.
