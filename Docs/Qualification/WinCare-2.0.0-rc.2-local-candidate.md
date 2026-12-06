# WinCare 2.0.0-rc.2 Local Candidate Qualification Record (`25970bd`)

> **Release provenance note:** This record documents local qualification of the consolidated & refined WinCare v2 local candidate built from source commit `25970bd7b698002c6d594aabc800a1d74eea1549` (`VERSION = 2.0.0-rc.2`, clean tree). It is **not** the previously published GitHub prerelease asset tagged `v2.0.0-rc.2` (`5bc7547`). Recommended next public tag upon explicit owner approval: `2.0.0-rc.3`.

## 1. Qualified Revision & Environment

- **Qualified source commit:** `25970bd7b698002c6d594aabc800a1d74eea1549` (`sourceTreeDirty = false`)
- **Product version (`VERSION`):** `2.0.0-rc.2` (internal LSDR component compatibility version `0.3.0`)
- **Mandatory runtime:** Windows PowerShell `5.1.26100.9711` (Desktop Edition, STA for WPF)
- **Test framework:** Pester `5.9.2` (within documented `5.5.0`–`5.999.999` range)
- **Static analyzer:** PSScriptAnalyzer `1.25.0`
- **C# compiler (built-in):** `.NET Framework 4.x csc.exe` `4.8.9221.0`
- **OS:** Microsoft Windows NT `10.0.26200.0` (Windows 11)

## 2. Deterministic Standard Package Provenance

- **Artifact:** `WinCare-2.0.0-rc.2-Standard.zip` (`540,888` bytes, `163` files including `WINCARE-MANIFEST.json`)
- **Durable local release directory:** `dist/local-candidate-2.0.0-rc.2-25970bd/`
- **Deterministic double-build check:** **Passed** (`Build1 SHA-256 == Build2 SHA-256`)
- **ZIP SHA-256:** `6E085583FF6A4A33476C497F6A4518B390353F120D28B3C8039850C0A446F8D1`
- **`WINCARE-MANIFEST.json` SHA-256:** `814A8A17D3D2481EC3104362B9691346F08E83178420D44A99068CC01FD1C5F7`
- **Internal engine `PACKAGE-MANIFEST.json` SHA-256:** `E943AFDE987A6E37B78A6224CE290869186953CDD0A9E374819D14161AC94B2C`
- **Internal engine verifier SHA-256:** `75FF92C4810AB2AAC7F33372AB08192CC2CC4155A8E06D97FE1FF4A04C65DE0B`
- **SQLite adapter `Lsdr.Sqlite.dll` SHA-256:** `9caf06896966aae197997e78a1a63ab4a88f6f8ecb44c0a6cbeb3e6855f618d7`
- **SQLite adapter source-to-binary CIL-token fingerprint (`Build-SqliteAdapter.ps1 -Verify`):** `Verified = True` (`79` lines, `6fe054269b811c8ce629a61a8c31c9390bcdaa1c5c004f6fe450b4a7ff8849bc`)

## 3. Executed Qualification Matrix (Windows PowerShell 5.1)

| Verification Gate | Environment / Target | Executed Result | Status |
|---|---|---|---|
| Static analysis & PS 5.1 parser (`Tools/Invoke-WinCareStaticAnalysis.ps1`) | Clean clone | `91` active PowerShell files parsed; `0` analyzer errors; `0` LSDR issues | **PASS** |
| SQLite adapter provenance (`Engine/LSDR/Tools/Build-SqliteAdapter.ps1 -Verify`) | Clean clone (PS 5.1 `ReflectionOnlyLoad`) | Full CIL token disassembly + P/Invoke `System32\winsqlite3.dll` only (`79` lines) | **PASS** |
| Clean-clone dev preparation (`Tools/Build-WinCare.ps1 -PrepareDev`) | Clean clone (PS 5.1) | Fail-closed before prep; `0` dirty Git files after prep | **PASS** |
| LSDR Unit + Contract + Safety (`Engine/LSDR/Tests/{Unit,Contract,Safety}`) | Clean clone (PS 5.1 + Pester `5.9.2`) | **256 Passed, 0 Failed, 0 Skipped** (`157.5s`) | **PASS** |
| LSDR Windows Inspector self-test (`Engine/LSDR/Tests/Inspector/Run-Tests.ps1`) | Clean clone (PS 5.1) | **266 Passed, 0 Failed** (`76` files parsed) | **PASS** |
| Extracted-package integrity (`Tools/Test-WinCarePackage.ps1`) | Extracted package (clean clone deleted) | `162` payload files + `WINCARE-MANIFEST.json` + `ExecutionMode=Packaged` verified | **PASS** |
| WinCare Integration, Tamper & UX Logic (`Tests/WinCare.Integration.Tests.ps1`) | Extracted package (PS 5.1 + Pester `5.9.2`) | **18 Passed, 0 Failed, 0 Skipped** (`25.6s`) | **PASS** |
| Candidate 15-feature automation + negative checks (`Tests/Test-WinCareCandidate.ps1`) | Extracted package (isolated `%LOCALAPPDATA%`) | **19/19 expected attempts passed, 0 missing** (`163` package files) | **PASS** |
| WPF Desktop STA (`Tests/Test-WinCareDesktop.ps1`) | Extracted package (PS 5.1 STA) | `Stage=Completed`, `OpenedMs=4067`, `Cancel=Cancelled`, `Timeout=TimedOut`, `Error=null` | **PASS** |
| WPF Preferences & Themes STA (`Tests/Test-WinCarePreferencesDesktop.ps1`) | Extracted package (PS 5.1 STA) | `Stage=Completed`, Dark/Large/Spacious persisted & restored (`Reloaded=Restored`) | **PASS** |
| WPF SQLite History & Custody STA (`Tests/Test-WinCareHistoryDesktop.ps1`) | Extracted package (PS 5.1 STA) | `26/26` steps passed (`64.3s`); `Audit` & `Actions-v1` custody preserved across restore | **PASS** |
| WinCare <-> LSDR Shared SQLite Interop (`Tests/Test-WinCareHistoryInterop.ps1`) | Extracted package (isolated sandbox) | `Passed=True`, `LsdrHistoryMentionsWinCare=True`, `WinCareOpensLsdrRecord=True` | **PASS** |
| Extracted-package UI screenshot verification (Light & Dark themes) | Extracted package (PS 5.1 STA) | `4/4` screenshots captured & visually verified (`dist/local-candidate-2.0.0-rc.2-25970bd/screenshots/`) | **PASS** |

## 4. Measured Performance Improvements (Windows PowerShell `5.1.26100.9711`)

| Benchmark | Baseline (`e8a9954`) | Final (`25970bd`) | Measured Change |
|---|---:|---:|---|
| `ConvertTo-WinCareRecordRow` (2,000 rows) | `7,974 ms` | `2,456 ms` | **-69.2% (3.2x faster)** |
| `Filter-WinCareRows` (2,000 rows, avg of 10 runs) | `109.6 ms` | `64.9 ms` | **-40.8% (1.7x faster)** |
| `Confirm-WinCareEngine` cold verification | `5,738 ms` | `2,513 ms` | **-56.2% (2.3x faster)** |
| `Confirm-WinCareEngine -AllowSessionReuse` warm check (avg of 5) | `2,192.8 ms` | `628.4 ms` | **-71.3% (3.5x faster)** |

## 5. Independent Security & Engineering Reviews

- **Consolidation review (prior cycle):** 11 findings (3 High, 4 Medium, 4 Low) — all 11 resolved and re-verified.
- **Refinement review (current cycle, diff since `e8a9954`):** 8 findings (1 High: unhashed `PACKAGE-MANIFEST.json` slot in Signed reuse cache; 3 Medium: `StrictMode` safety in `Filter-WinCareRows`, failed-scan meter suppression in `Get-WinCareOverviewMetrics`, busy guard on `DashboardQuickBar`/`wcSelectFeature`; 4 Low: FIPS `SHA256Cng`, null `FreeSpace`, dead `resources` probe, `WindowsIdentity` disposal) — all 8 resolved and re-verified prior to commit `25970bd`.

## 6. Known Limitations & Unverified Capabilities

- **Hosted GitHub Actions CI:** Updated in `.github/workflows/ci.yml` but not yet executed on GitHub runners (push requires separate owner authorization).
- **Optional Signed distribution (`AllSigned`):** Build pipeline and verifier are `AllSigned`-compatible (zero unsigned temp `.ps1` execution), but live Signed packaging/execution was not executed locally because no authorized Code Signing certificate was provided.
- **Live state-changing remediation & elevated service/MSI/AppX mutations:** Not executed against the owner's production workstation; remains gated on an explicitly authorized disposable Windows VM prior to any `GA` / production-readiness claim.
- **APNI / per-process live network byte totals:** Explicitly outside scope.
