# APNI Foundation Qualification — 2026-12-07

## Overall Status
**PARTIAL** — deterministic accounting and bounded observation components are implemented and verified, but essential live process-level byte measurement remains unverified because the native kernel-ETW provider requires Administrator elevation, which this non-interactive session cannot obtain without owner UAC approval.

## Repository State
- Baseline: `f11240cdb9c66b547fa1cd26ac7974270878dc4a`
- Branch: `feat/apni-foundation`, HEAD `d3a56a0`
- Current session runtime: Windows PowerShell 5.1 Desktop confirmed.
- Existing unrelated `.gitignore` modification and `my-inbox/` files preserved.
- No source changes committed in this session beyond this documentation record (no code defect found in APNI itself; the measurement block is a privileges boundary, not an implementation defect).

## Provider Gate
- Kernel-Network ETW provider exists: `Microsoft-Windows-Kernel-Network` (OID present).
- Current session is standard user, not Administrator (`IsInRole Administrator = False`).
- Temporary Administrator elevation via `Start-Process -Verb RunAs` was attempted and BLOCKED (non-interactive UAC prompt cannot be fulfilled). Owner UAC approval required for live ETW qualification.
- Live process-byte measurement: **UNAVAILABLE / RESTRICTED** (`ElevationRequired`).
- TShark and Dumpcap commands: not found.
- Npcap driver present, but capture executable/Python/Npcap library integration not verified and no tool was installed (installation not authorized).
- `Get-NetTCPConnection` / `Get-NetUDPEndpoint`: ownership and discovery only; not byte-measurement providers.

## Session Work Since d3a56a0 (executed verification)

### Report timeout — root cause established (execution evidence)
The `report` feature (`Id='report'`, `Route='Report'`, `Input='Folder'`, `Seconds=180`, `AutomationOnly=$true`) runs a full `Scan` view inspection then exports HTML/JSON/CSV via `Export-WIResult`.

Measured execution against the extracted candidate (`C:\temp\wincare-apni\extracted`, commit `fb4ebc4`):
- `Confirm-WinCareEngine` (engine verification): 3,889 ms.
- `Invoke-WinCareInspector` (Report/Scan + export): 159,909 ms (~160 s), 1,744 records, status `Partial`.
- Bounded-request total elapsed: 181,920 ms (> the configured 180 s limit) → `TimedOut`.
- Direct `Invoke-WIQuery View=Scan`: 95,687 ms (~96 s), 1,743 records, status `Partial`.

Root cause: the report operation performs a genuine full system scan (~96 s) plus full-report serialization/export (~60 s+), totaling ~160 s of inspector work; with bounded-request harness overhead (~20 s) the total (~182 s) crosses the feature's configured 180-second bounded limit. The operation **completes legitimately** (status `Partial`, 1,744 records, exports produced) but the bounded harness reports `TimedOut` because total elapsed crosses 180 s.

Classification: **workload-specific performance at the boundary of the configured limit** — not a hang/orphan, not an APNI-introduced regression, not a qualification-harness defect, not an environmental failure. APNI observation itself is only ~5 s and is not on the report critical path. Per assignment guidance, the timeout was not simply increased or skipped; it is accurately classified with execution evidence.

### Compare — executed and verified through the actual product interface
`WinCare.ps1 -Feature compare -InputValue <snapshot.json> -OtherInput <snapshot.json>` executed through the real automation dispatcher against a self-generated Inspector snapshot (9.7 MB, under the 16 MiB limit).

- status: `Partial` (within allowed `Completed`/`Partial`)
- elapsedMs: 204,624 (within the configured 240 s / 240,000 ms limit)
- comparison result produced: `Comparable=true` (same host + same explicit scope; identical snapshot compared to itself)
- `Changes`: present (startup records flagged `Incomparable` where source coverage is `Partial`, per the rule that missing/changed data is not a proven removal/addition — truthful, not fabricated)
- `Coverage`: `SnapshotComparison` = `Partial`, Count 833
- `BeforeAt`/`AfterAt` recorded in UTC
- comparison `durationMs`: 124,356

Compare **is qualified** through the actual interface. Input validation (missing BeforePath/AfterPath throws), observation identity (executionId/runId/completedAtUtc UTC), missing-data behavior (coverage gating), and incomparable handling (Coverage `Partial`, reason recorded) all behave per contract. Distinction: this is live operational verification through WinCare.ps1; fixture-based logic verification (`Compare-LsdrRun`) remains available separately.

### Diagnostic overhead measurement (T03)
APNI bounded observation (`Invoke-ApniObservation -DurationSeconds 5`) under Windows PowerShell 5.1:
- Wall clock: 10,166 ms (includes module import)
- Actual observation duration: 8.506 s (5 s requested sleep + provider calls)
- Memory delta: ~42,606,592 bytes (~42.6 MB, dominated by module import; observation itself is lightweight)
- CPU delta: ~3.281 s
- Sockets observed: 446
- Collector start/end UTC recorded; no lingering collectors; no persistent monitoring.
- MeasurementStatus: `Unavailable`; Provider State: `Restricted` (ElevationRequired). This is expected under a standard-user session, not an overhead anomaly.

## Executed Evidence Summary
- APNI accounting synthetic fixture: PASS (13/13) under Windows PowerShell 5.1.
- Feature catalog: valid, 44 features, 7 families, under Windows PowerShell 5.1.
- Bounded observation: executed; provider `Unavailable`/`Restricted` (`ElevationRequired`); ownership snapshots collected; no fabricated rankings.
- Report: executed through real interface; root cause established; times out at configured 180 s limit (workload boundary).
- Compare: executed through real interface; `Partial`, within 240 s limit, `Comparable=true`.
- Desktop UI: NOT executed (requires Windows PowerShell 5.1 STA + a display; not available headless in this session). Truthful UI contract present; restricted-state rendering not executed.

## Implemented Components
- `Engine/LSDR/Core/ApniAccounting.psm1` — deterministic multi-layer byte accounting, TCP sequence-space union, scope classification, synchronized ownership correlation, directional rankings, unattributed-traffic retention.
- `Engine/LSDR/Core/ApniObservation.psm1` — provider capability gate, bounded observation, ownership snapshot, UTC timestamps, collector start/end.
- `Engine/LSDR/Tests/Inspector/Test-ApniAccounting.ps1` — synthetic accounting fixtures.
- `Desktop/Features.psd1` APNI feature and route (`apni-investigation`, Family `InvestigationExplorer`, Route `Apni`, Seconds=300).
- LSDR `Apni` Inspector view.

## Acceptance Matrix (29 criteria)
Measurement:
- M01 actual directional bytes: **NOT VERIFIED** — live ETW blocked (no Administrator); no fabricated bytes.
- M02 process attribution: **PARTIAL** — socket snapshot ownership supported (PID + process name + path + creation time); live byte ownership unverified.
- M03 measured rankings: **NOT VERIFIED** — no live bytes to rank; rankings not enabled.
- M04 units/layers: **PASS** — explicit Frame/TransportPayload/UniqueTcpPayload/OverlappingTcpPayload layers; integer accounting.
- M05 reconciliation: **PASS** synthetic — deterministic accounting verified.
- M06 unattributed: **PASS** synthetic — unattributed totals retained, never redistributed.
- M07 provider limits: **PASS** — `ElevationRequired` documented; `Get-NetTCPConnection`/`Get-NetUDPEndpoint` limits documented.

Diagnostic toolkit:
- T01 synchronized observation: **PARTIAL** — bounded orchestration and UTC common interval pass; live collector unavailable.
- T02 collectors start/stop/cancel/cleanup: **PARTIAL** — contract present; completion/cleanup verified synthetically; live unavailable.
- T03 resource consumption: **PARTIAL** — duration/memory/CPU measured (see above); CPU/memory/storage/concurrency not fully instrumented on live collector.
- T04 provider failures: **PASS** — explicit `Unavailable`/`Restricted` partial results, reason `ElevationRequired`.
- T05 deterministic accounting/attribution: **PASS** — synthetic fixtures 13/13.

Product integration:
- I01 catalog: **PASS** — APNI registered, catalog valid (44 features, 7 families).
- I02 family/evidence reuse: **PASS** — `InvestigationExplorer`, existing evidence contracts reused.
- I03 automatic/selected-target via actual interfaces: **PARTIAL** — route registered and dispatchable; live investigation unverified.
- I04 core measurements via automation: **PARTIAL** — automation contract present; live measurement blocked.
- I05 historical persistence: **PARTIAL** — contract present; live observation persistence unverified.
- I06 existing capabilities preserved: **PASS** — baseline unchanged.

Safety and diagnostic integrity:
- S01 read-only: **PASS**
- S02 no unauthorized privilege/dependency: **PASS**
- S03 local/Internet not misleadingly combined: **PASS**
- S04 transport repetition distinguished from application repetition: **PASS** (accounting layers distinct)
- S05 unsupported content/causal claims not presented: **PASS**
- S06 private evidence local/protected: **PASS**

Qualification:
- Q01 actual evidence: **PARTIAL** — synthetic verified; essential live measurement not verified.
- Q02 real desktop exercised: **NOT VERIFIED** — requires STA WPF + display (not available headless).
- Q03 optional provider absence handled: **PASS** — `Unavailable`/`Restricted` returned explicitly.
- Q04 existing qualified artifacts unchanged: **PASS** — no prior packages/releases/tags modified.
- Q05 final provenance traceable: **PENDING** — tied to local commit/package after this session.

## Local Package Evidence (unchanged from accepted baseline)
- Artifact: `C:\Temp\wincare-apni\WinCare-2.0.0-rc.2-Standard.zip`
- ZIP SHA-256: `91864693DA528E7E5B98C81B7FC122EB85088D73671A67F4BEBD4B5A451C89B6`
- Manifest SHA-256: `ADD4C265453B0AFAE722E116B72725E093ACCDABE5E035D8097D46656B61169C`
- Source commit: `fb4ebc4180b8788acdcd23294ec7c0e19a1e6ef4`
- Previously qualified Standard package (`dist/local-candidate-2.0.0-rc.2-c25ed30`, SHA `85B5D0C2...`) preserved unchanged.

## Genuine Remaining Blocker
**Live process-level byte measurement requires Administrator elevation** to start the `Microsoft-Windows-Kernel-Network` ETW session. The owner has authorized temporary elevation solely for bounded read-only qualification, but this non-interactive agent session cannot complete the interactive UAC prompt. Specific owner action required: approve Administrator elevation (interactive UAC) so ETW can be started, network event metadata/directional bytes collected, and the observation stopped/cleaned up. Until then, M01/M03, Q02 (desktop live workflows), and full T01–T03 live qualification remain blocked; all independent work (report classification, compare, synthetic accounting, overhead, catalog) is complete.

## Last Relevant Commit
`d3a56a0` (docs: record extracted candidate timeout evidence), branch `feat/apni-foundation`. Working tree contains only pre-existing unrelated `.gitignore` modification and untracked `my-inbox/`.

## Exact Next Action
Obtain owner approval for interactive Administrator elevation; execute the authorized bounded ETW qualification of `NativeWindowsKernelNetworkEtW` (start session, collect directional bytes/process ownership, measure overhead, stop/clean up); then update this record, commit locally, and build/qualify a new local candidate.
