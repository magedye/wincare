# WinCare 4.3.0-rc.1 qualification record

Local release candidate WinCare `4.3.0-rc.1` pins and verifies independently executable LSDR `0.3.0-rc.1` from source commit `e12643acc83241621b3637502be89194c2821572`. Both Standard and optional Signed archives are built locally from clean Git state and retain exact SHA-256 integrity verification, safe local path handling, trusted module registration, and host execution-policy compliance.

## Pinned Engine Artifacts (`LSDR 0.3.0-rc.1`)

| Engine Profile | ZIP SHA-256 | Manifest SHA-256 | Verifier SHA-256 |
| --- | --- | --- | --- |
| Standard | `8D637FDBF99F17A2444613165EFE614D4ED619ABA675291F22D7564622B3B981` | `1CCC3A3A9F629DC6F848676FC3A09B5ECF064F332EE352C08F253758DC66B32F` | `75FF92C4810AB2AAC7F33372AB08192CC2CC4155A8E06D97FE1FF4A04C65DE0B` |
| Signed | `26366104DD0DBA1690FBE43B34CE61E2732912CE2C0C4A76BF09882B3FE21085` | `4552CCC0F1528CB7AD46E6E70BF2539010BCF1B704AA76BAFF63747EDA6D8AA6` | `DBF9633F6C272AD0864B6590C8E5D31CC0BC76A886E0F3CF03ACACF6EAFDD8A0` |

## Tested Environment and Policy Scope

- **OS**: Windows 11 Professional 25H2 Build `26200.9711`
- **Mandatory Runtime**: Windows PowerShell `5.1.26100.9711` (`powershell.exe`)
- **Host Execution Policy**: `RemoteSigned` (Standard profile) and scoped process `AllSigned` with existing local publisher trust `64151D531E7D16326C56788BA665C7B413563AC4` (Signed profile)
- **Embedded SQLite Provider**: OS-native Microsoft-signed `C:\Windows\System32\winsqlite3.dll` (SQLite `3.53.4`) accessed via MIT-licensed `.NET 4.0 AnyCPU` adapter `Core/Bin/Lsdr.Sqlite.dll` (Authenticode-signed in Signed profile)

## Verification Evidence Summary

- **LSDR `0.3.0-rc.1`**:
  - `Tools/Invoke-LsdrStaticAnalysis.ps1`: 0 issues.
  - Pester Unit + Contract + Safety (19 test files): 232 Passed, 0 Failed, 0 Skipped.
  - `Tests/Inspector/Run-Tests.ps1` (Windows PowerShell 5.1): 266 Passed, 0 Failed (`ParsedFiles: 76`).
  - Signed package under `-ExecutionPolicy AllSigned`: `IsValid=True`, `SignatureStatus=Passed`, `AllSignedReady=True`, `lsdr.ps1 -Action Doctor` exit `0`, SQLite `HistoryStore` initialized (`SqliteVersion=3.53.4`, `SchemaVersion=1`).
- **WinCare `4.3.0-rc.1`**:
  - `PSScriptAnalyzer -Severity Error` (`WinCare.ps1`, `Integration/`, `Tools/`): 0 errors.
  - `Tests/WinCare.Integration.Tests.ps1`: 10 Passed, 0 Failed.
  - Live Windows PowerShell 5.1 STA WPF verification: Light & Dark themes, Settings Center, Favorites (navigation-only, no auto-collect), Dashboard (`1,367–1,417 ms`), History & Data Management over shared SQLite DB (`824–857 ms`, read-only historical banner), proactive Services privilege banner, window startup (`762–1,075 ms`), cached navigation (`117 ms`), tamper-aware session proof reuse (`1,254 ms` cold -> `109 ms` warm).
  - Cross-month audit & recovery verification: multi-month and multi-segment audit logs verified with full hash chain and prior-month active recovery discovery.
  - Extracted Standard (`RemoteSigned`) and Signed (`AllSigned`) candidate verification completed (see local build receipt for exact WinCare ZIP SHA-256 digests).

## Known Limits and Separate Qualification Gates

- Remote hosted GitHub Actions CI workflows have been authored and validated locally, but have not yet been executed on GitHub-hosted runners (awaiting owner-authorized push).
- Prior `4.2.0-rc.4` host-specific management action qualifications remain applicable within their documented scope; full disposable Windows VM remediation qualification for GA release acceptance remains a separate gate.
