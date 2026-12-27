# APNI Foundation Qualification — 2026-12-07

## Overall Status
**PARTIAL** — deterministic accounting and bounded observation components are implemented and verified non-elevated, but essential live process-level byte measurement remains unverified because the native kernel-ETW provider requires Administrator elevation. The qualification harness (`Tools/Test-ApniEtwMeasurement.ps1`) has been corrected and is ready for owner-executed elevated qualification.

## Repository State
- Baseline: `f11240cdb9c66b547fa1cd26ac7974270878dc4a`
- Branch: `feat/apni-foundation`, HEAD `74d27ce` (includes corrected qualification script + updated record)
- Current session runtime: Windows PowerShell 5.1 Desktop confirmed.
- Existing unrelated `.gitignore` modification and `my-inbox/` files preserved (not committed).
- New file: `Tools/Test-ApniEtwMeasurement.ps1` (corrected ETW qualification harness, 901 lines).

## Qualified Qualification Script (corrected)
- Path: `D:\APP\WinCare\Tools\Test-ApniEtwMeasurement.ps1`
- SHA-256: `43DCABB17730A11F3FC962B5112547DBF45227CA15E4B878FE622B265602CFA8`
- Syntax: valid under Windows PowerShell 5.1 parser (zero parse errors).
- Non-elevated verification: PASS — module import, provider capability, ownership snapshot, deterministic accounting, and evidence validation all execute correctly without elevation.

### Defects Corrected (source review findings A–F)
| Category | Defect | Correction |
|---|---|---|
| A. Native command execution | Invalid `-pts` and `-mode clock` logman args | Removed; used documented `logman create trace -name <session> -o <etl> -max <size> -bs <buffers> -nb <count>` |
| A. Native command execution | Invalid provider flag ordering | Corrected to `logman update trace -name <session> -p <provider> <keyword_hex> <level>` (0x30 = IPv4\|IPv6, level 5) |
| A. Native command execution | Invalid tracerpt `-df CSV` arg | Corrected to `-of XML` (dump format) with `-o <xmlfile>` |
| B. Reliability/cleanup | State not initialized before failure paths | All `$script:*` state variables initialized at script start |
| B. Reliability/cleanup | Invalid inline `+ if` conditionals | Replaced with `(if (...) { ... } else { ... })` parenthesized form |
| B. Reliability/cleanup | No try/finally cleanup | `trap` block + `Remove-ApniEtwSession()` guarantees session stop/delete |
| B. Reliability/cleanup | Cleanup not verified | Post-cleanup `logman query` verifies session absence; `$script:SessionDeletedVerified` recorded |
| C. Measurement integrity | Heuristic XML field-name matching | Replaced with `Get-WinEvent -Path <etl> -Oldest` structured event Properties (schema-driven) |
| C. Measurement integrity | Incorrect port mapping | Direction-aware Src/Dst port assignment based on local/remote address classification |
| C. Measurement integrity | No IPv6 support | Provider keywords 0x30 (IPv4\|IPv6); local address enumeration handles IPv4/IPv6 |
| C. Measurement integrity | Every event treated as packet | Only events with meaningful IP/port/byte identity counted as packets |
| C. Measurement integrity | Byte semantics not established | Explicit: Kernel-Network reports TransportPayloadBytes (SendBytes/ReceivedBytes), NOT FrameBytes |
| D. Ownership/timing | After snapshot not immediate | After snapshot captured immediately after collection stop |
| D. Ownership/timing | Local address handling | `Get-NetIPAddress` with IPv4/IPv6 filtering, excluding loopback/unspecified |
| E. Controlled qualification | No reference traffic | Local loopback TCP reference with known sender/receiver, bytes, direction, protocol |
| F. Performance/evidence | No command logging | Every native command logged with stdout, exit code, purpose, timestamp |

## Provider Gate
- Kernel-Network ETW provider exists: `Microsoft-Windows-Kernel-Network` (confirmed via `Get-WinEvent -ListProvider`).
- Provider Keywords: `KERNEL_NETWORK_KEYWORD_IPV4` (0x10), `KERNEL_NETWORK_KEYWORD_IPV6` (0x20).
- Provider Opcodes: SEND(10), RECV(11), CONNECT(12), DISCONNECT(13), RETRANSMIT(14), ACCEPT(15), RECONNECT(16), FAIL(17), SENDUDP(42), RECVUDP(43), FAILUDP(49).
- Channel: `Microsoft-Windows-Kernel-Network/Analytic` (IsEnabled=False — must use logman ETW session, not channel).
- Current session is standard user, not Administrator (`IsInRole Administrator = False`).
- Live process-byte measurement: **UNAVAILABLE / RESTRICTED** (`ElevationRequired`) — confirmed by `Get-ApniProviderCapability`.
- TShark and Dumpcap commands: not found.
- Npcap driver present, but capture executable integration not verified and no tool was installed (installation not authorized).
- `Get-NetTCPConnection` / `Get-NetUDPEndpoint`: ownership and discovery only; not byte-measurement providers.

## Non-Elevated Verification Results (executed, PASS)
All executed without Administrator elevation:

1. **Module import**: `ApniAccounting.psm1` + `ApniObservation.psm1` imported successfully.
2. **Get-ApniProviderCapability**: `Provider=NativeWindowsKernelNetworkEtW`, `LiveProcessByteMeasurement=False`, `State=Restricted`, `IsAdministrator=False`, `KernelNetworkProviderFound=True`, `Reason=ElevationRequired`.
3. **Get-ApniOwnershipSnapshot**: 375–389 sockets collected per run with all properties (Protocol, LocalAddress, LocalPort, RemoteAddress, RemotePort, OwningProcess, ProcessName, ExecutablePath, ProcessCreationUtc, SocketCreationUtc, ServiceNames).
4. **ConvertTo-ApniAccountingSummary** (synthetic data): Produced reconciled accounting — `UploadReconciled=True`, `DownloadReconciled=True`, `MeasurementLayer` explicit, `TotalPackets` correct.
5. **Test-ApniObservationEvidence**: `IsValid=True`, no errors.

## Session Work Since d3a56a0 (executed verification)

### Report timeout — root cause established (execution evidence)
Classification: **workload-specific performance at the boundary of the configured limit** — not a hang, APNI regression, harness defect, or environmental failure. Total (~182 s) crosses the 180 s configured limit; operation completes legitimately (`Partial`, 1,744 records, exports produced).

### Compare — executed and verified through actual product interface
`WinCare.ps1 -Feature compare` = `Partial`, elapsed 204,624 ms (within 240 s limit), `Comparable=true`, valid comparison result.

### Diagnostic overhead measurement (T03)
APNI bounded observation measured: wall clock ~10 s, memory ~42.6 MB (module import dominated), CPU ~3.3 s, 446 sockets, UTC start/end recorded, no lingering collectors.

## Executed Evidence Summary
- APNI accounting synthetic fixture: PASS (13/13) under Windows PowerShell 5.1.
- Feature catalog: valid, 44 features, 7 families, under Windows PowerShell 5.1.
- Qualification script syntax: valid (zero parse errors).
- Non-elevated module verification: PASS (all 5 checks above).
- Bounded observation: executed non-elevated; provider `Restricted` (`ElevationRequired`); ownership snapshots collected.
- Report: executed through real interface; root cause established; times out at configured 180 s limit.
- Compare: executed through real interface; `Partial`, within 240 s limit, `Comparable=true`.
- Desktop UI: NOT executed (requires Windows PowerShell 5.1 STA + display; not available headless).

## Implemented Components
- `Engine/LSDR/Core/ApniAccounting.psm1` — deterministic multi-layer byte accounting, TCP sequence-space union, scope classification, synchronized ownership correlation, directional rankings, unattributed-traffic retention.
- `Engine/LSDR/Core/ApniObservation.psm1` — provider capability gate, bounded observation, ownership snapshot, UTC timestamps, collector start/end.
- `Engine/LSDR/Tests/Inspector/Test-ApniAccounting.ps1` — synthetic accounting fixtures.
- `Desktop/Features.psd1` APNI feature and route (`apni-investigation`, Family `InvestigationExplorer`, Route `Apni`, Seconds=300).
- LSDR `Apni` Inspector view.
- `Tools/Test-ApniEtwMeasurement.ps1` — corrected ETW qualification harness (NEW).

## Acceptance Matrix (29 criteria)
Measurement:
- M01 actual directional bytes: **NOT VERIFIED** — live ETW blocked (no Administrator); harness ready for owner execution.
- M02 process attribution: **PARTIAL** — socket snapshot ownership supported (PID + process name + path + creation time); live byte ownership unverified pending elevation.
- M03 measured rankings: **NOT VERIFIED** — no live bytes to rank; rankings not enabled pending elevation.
- M04 units/layers: **PASS** — explicit Frame/TransportPayload/UniqueTcpPayload/OverlappingTcpPayload layers; integer accounting.
- M05 reconciliation: **PASS** synthetic — deterministic accounting verified.
- M06 unattributed: **PASS** synthetic — unattributed totals retained, never redistributed.
- M07 provider limits: **PASS** — `ElevationRequired` documented; `Get-NetTCPConnection`/`Get-NetUDPEndpoint` limits documented.

Diagnostic toolkit:
- T01 synchronized observation: **PARTIAL** — bounded orchestration and UTC common interval pass; live collector unavailable pending elevation.
- T02 collectors start/stop/cancel/cleanup: **PARTIAL** — contract present; cleanup logic verified synthetically; live unavailable pending elevation.
- T03 resource consumption: **PARTIAL** — duration/memory/CPU measured non-elevated; live collector overhead not measured pending elevation.
- T04 provider failures: **PASS** — explicit `Unavailable`/`Restricted` partial results, reason `ElevationRequired`.
- T05 deterministic accounting/attribution: **PASS** — synthetic fixtures 13/13.

Product integration:
- I01 catalog: **PASS** — APNI registered, catalog valid (44 features, 7 families).
- I02 family/evidence reuse: **PASS** — `InvestigationExplorer`, existing evidence contracts reused.
- I03 automatic/selected-target via actual interfaces: **PARTIAL** — route registered and dispatchable; live investigation unverified pending elevation.
- I04 core measurements via automation: **PARTIAL** — automation contract present; live measurement blocked pending elevation.
- I05 historical persistence: **PARTIAL** — contract present; live observation persistence unverified pending elevation.
- I06 existing capabilities preserved: **PASS** — baseline unchanged.

Safety and diagnostic integrity:
- S01 read-only: **PASS**
- S02 no unauthorized privilege/dependency: **PASS**
- S03 local/Internet not misleadingly combined: **PASS**
- S04 transport repetition distinguished from application repetition: **PASS** (accounting layers distinct)
- S05 unsupported content/causal claims not presented: **PASS**
- S06 private evidence local/protected: **PASS**

Qualification:
- Q01 actual evidence: **PARTIAL** — synthetic verified; essential live measurement not verified pending elevation.
- Q02 real desktop exercised: **NOT VERIFIED** — requires STA WPF + display (not available headless).
- Q03 optional provider absence handled: **PASS** — `Unavailable`/`Restricted` returned explicitly.
- Q04 existing qualified artifacts unchanged: **PASS** — no prior packages/releases/tags modified.
- Q05 final provenance traceable: **PENDING** — tied to local commit/package after owner execution.

## Local Package Evidence (unchanged from accepted baseline)
- Artifact: `C:\Temp\wincare-apni\WinCare-2.0.0-rc.2-Standard.zip`
- ZIP SHA-256: `91864693DA528E7E5B98C81B7FC122EB85088D73671A67F4BEBD4B5A451C89B6`
- Manifest SHA-256: `ADD4C265453B0AFAE722E116B72725E093ACCDABE5E035D8097D46656B61169C`
- Source commit: `fb4ebc4180b8788acdcd23294ec7c0e19a1e6ef4`
- Previously qualified Standard package (`dist/local-candidate-2.0.0-rc.2-c25ed30`, SHA `85B5D0C2...`) preserved unchanged.

## Genuine Remaining Blocker
**Live process-level byte measurement requires Administrator elevation** to start the `Microsoft-Windows-Kernel-Network` ETW session. The owner has authorized temporary elevation solely for bounded read-only qualification. This non-interactive agent session cannot complete the interactive UAC prompt.

**Specific owner action required:** Approve Administrator elevation (interactive UAC), then execute:
```
powershell.exe -NoProfile -NonInteractive -File "D:\APP\WinCare\Tools\Test-ApniEtwMeasurement.ps1" -DurationSeconds 60
```
from an elevated Windows PowerShell 5.1 session.

Until then, M01/M03, Q02 (desktop live workflows), and full T01–T03 live qualification remain blocked; all independent work is complete.

## Last Relevant Commit
`74d27ce` (docs: complete APNI qualification record with corrected ETW harness), branch `feat/apni-foundation`. Working tree contains only pre-existing unrelated `.gitignore` modification and untracked `my-inbox/`.

## Exact Next Action
Owner executes the corrected qualification script under Administrator elevation; inspect generated `apni-etw-qualification-result.json`; update this record with live results; commit locally; build/qualify a new local candidate if source changes result.
