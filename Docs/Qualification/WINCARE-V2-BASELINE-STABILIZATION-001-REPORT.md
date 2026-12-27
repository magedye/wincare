# WINCARE-V2-BASELINE-STABILIZATION-001 — Consolidated Report

- **Assignment:** WINCARE-V2-BASELINE-STABILIZATION-001, Revision 2
- **Initial baseline:** `main` @ `0743d971ee349a5106c702ff16b1ece1b09d85f4`
- **Implementation branch:** `wincare-v2-baseline-stabilization-001`
- **Candidate source commit (package-bound):** `d480b8d9e28c7b3b0f90064c8be8598b2f2d4ecc`
- **Product version (`VERSION`):** `2.0.0-rc.2` (unmodified)
- **Final disposition:** **PARTIAL_WITH_BLOCKERS**

## 1. Repository State

- Initial state: branch `main`, HEAD `0743d97`, only untracked `my-inbox/` (preserved untouched).
- Final state: branch `wincare-v2-baseline-stabilization-001`; commits `c2e0afd`, `3dfdb26`, `d480b8d`; only untracked `my-inbox/`. `main` and all tags unchanged (`v2.0.0-rc.1`, `v2.0.0-rc.2`, `v4.1.0-rc.2`, `v4.1.0-rc.3`, `v4.1.0-rc.4`, `v4.2.0-rc.4`).
- Effort: estimated one focused execution session (~3–5 agent-hours equivalent); actual ~1.6 hours elapsed including long-running test execution under host contention.

## 2. Verified Findings and Disposition

| Finding | Verification result | Disposition |
|---|---|---|
| APNI runtime remains after feature removal | Confirmed modules, imports, view/mode registrations, tests, harnesses, task notes | Removed from active code; history archived under `Legacy/APNI/` |
| Qualification evidence stale vs HEAD | Confirmed HEAD was 17 commits ahead of `c25ed30` | Rebuilt candidate from clean clone at `d480b8d`; historical records not packaged |
| Legacy tests and assets active in repo | Confirmed 49 obsolete Win11Debloat tests, TestData, Scripts/Regfiles/Schemas/Languages, task notes | Moved byte-for-byte under `Legacy/Retired-WinCare-Carried-Assets/` and `Legacy/APNI/` |
| Packaging allowlist implicit and qual-doc mismatch | Confirmed hardcoded list and missing `WinCare-<version>.md` lookup | Explicit `Packaging/PackageManifest.json`; lookup removed; current candidate status packaged |
| CI misses active tests | Confirmed several harnesses not executed by CI | `Tests/ActiveTestManifest.json` established; CI reconciled (see §4) |
| Windows 10 / trust-boundary claims broader than evidence | Confirmed | README/Engine README updated; trust boundary added to `SECURITY.md` |
| Desktop monolith refactor | Out of scope (§11) | Deferred; no refactor performed |

## 3. APNI Decommissioning Evidence

- Removed tracked files: `Engine/LSDR/Core/ApniAccounting.psm1`, `ApniObservation.psm1`.
- Removed active references: import list, `ValidateSet` view and `elseif` branch in `Core/Inspector.psm1`; `Inspect-Windows.ps1` mode; `Desktop/Engine.psm1` mode list; `Apni` route in `Desktop/Features.psd1`.
- Archived inert historical material: `Legacy/APNI/Docs/` (specification + qualification reports), `Legacy/APNI/Tests/Inspector/Test-ApniAccounting.ps1`, `Legacy/APNI/Tools/Test-ApniEtwMeasurement*.ps1`, `Legacy/APNI/Tasks/apni-plan.md`, `apni-todo.md`, and `Legacy/APNI/README.md`.
- Regression guard: `Tests/BaselineStabilization.Tests.ps1` fails on any active APNI runtime reference, route, or view; verifies archive presence.
- Package evidence: extracted final package contains zero files matching APNI/Legacy/Reference; verifier rejects forbidden package paths.

## 4. Active Test Manifest and CI Reconciliation

- `Tests/ActiveTestManifest.json` lists Pester suites, Inspector self-test, harnesses, helpers, CI applicability, and explicit exclusions.
- CI now executes: integration, suite safety, baseline stabilization Pester suites; LSDR unit/contract/safety (PS 5.1 + PS 7); Inspector self-test; and extracted-package Desktop, Preferences, History, HistoryInterop, Candidate, Unified Desktop, and Management harnesses; deterministic double build added.
- **Not applicable to baseline (declared, unexecuted):** `Test-WinCareRemainingDesktop.ps1` (requires targeted host-mutating fixture switches; default invocation selects no workflow) and `Invoke-WinCareServiceQualification.ps1` (elevated session required; excluded by §11).
- Harness fix: `Test-WinCareManagementDesktop.ps1` recovery-reopen step now waits for `action-history` collection before selecting the verified recovery row; assertion preserved.

## 5. Legacy Asset Disposition

- Archived 461 files under `Legacy/Retired-WinCare-Carried-Assets/`: `Scripts/` (82), `Regfiles/` (243), `Schemas/` (10), `Configuration/Languages/` (52), 49 obsolete test files + 22 `TestData` files, 2 historical pre-consolidation task notes (`Tasks/`), and the archive README. Nothing deleted; no active root location remains.
- 10 files under `Legacy/APNI/`. Historical `Docs/Qualification/` WinCare records remain preserved in place and are not packaged.

## 6. Packaging Integrity and Candidate Identity

- Explicit allowlist: `Packaging/PackageManifest.json` (`sourceFiles`, `trackedDirectories: Desktop`, `builtEngineRoot`, `forbiddenPathPrefixes`, `forbiddenPathRegexes`). Separate from Feature Catalog and Active Test Manifest.
- Clean-clone deterministic double build from `d480b8d` (sourceTreeDirty=false):
  - Both ZIP SHA-256: `3B346B246688507677B834F596FD2493383EF22F202379B0241637835EFE4836`
  - Size 560,436 bytes; 164 files; manifest SHA-256 `10F981EC4ECB5E53A47BDF80978D01C5C267CE7FDB2A42B58F8235FA6E893030`
  - Engine release `0.3.0`; engine manifest `C51326EB99E17C76657374D739E561E286DA92020A09FEB582D433C0BB5C5234`; SQLite adapter `9caf06896966aae197997e78a1a63ab4a88f6f8ecb44c0a6cbeb3e6855f618d7`
- `Test-WinCarePackage.ps1`: `isValid=True`, 163 verified payload files, `ExecutionMode=Packaged`, `HashStatus=Passed`.
- Packaged docs: `Unified-UI-Coverage.md`, `Management-Coverage.md`, `Qualification/CANDIDATE-STATUS.md` marking candidate unpublished and not operationally qualified. No historical WinCare/APNI qualification record is packaged.
- Source-development path: clean-clone `Build-WinCare.ps1 -PrepareDev` succeeded (dirty=false, engine `0.3.0`, commit `d480b8d`); `WinCare.ps1 -Feature package` returned `Completed` / `SourceDevelopment` / `Passed`.

## 7. Mandatory Verification Matrix and Actual Results

| # | Verification | Command | Actual result |
|---|---|---|---|
| 1 | Feature catalog / security invariants / tamper | Pester `Tests/WinCare.Integration.Tests.ps1` | 25 passed, 0 failed |
| 2 | Test-suite safety | Pester `Tests/TestSuiteSafety.Tests.ps1` | 2 passed, 0 failed |
| 3 | Baseline guards (APNI, archive, manifests, docs) | Pester `Tests/BaselineStabilization.Tests.ps1` | 12 passed, 0 failed |
| 4 | Source PS 5.1 Pester combined | `Invoke-Pester` 3 suites | 39 passed, 0 failed |
| 5 | LSDR Pester (PS 5.1) | `Invoke-Pester Engine/LSDR/Tests/{Unit,Contract,Safety}` | 256 passed, 0 failed |
| 6 | LSDR Pester (PS 7) | same under `pwsh` | 256 passed, 0 failed |
| 7 | Inspector self-test | `Engine/LSDR/Tests/Inspector/Run-Tests.ps1 -Quiet` | 266 passed, 0 failed, 76 files parsed |
| 8 | Static analysis + PS 5.1 parse | `Tools/Invoke-WinCareStaticAnalysis.ps1` | 101 files parsed; 0 errors; PSScriptAnalyzer WinCare Errors=0, Warnings=43, Information=69; LSDR 9 paths, 0 issues |
| 9 | Deterministic clean build | `Build-WinCare.ps1 -OutputDirectory ... -LocalCandidate` twice | identical SHA-256 `3B346B...` |
| 10 | Extracted package integrity | `Test-WinCarePackage.ps1` | valid, 163 files, HashStatus Passed |
| 11 | Extracted Integration (PS 5.1) | extracted `WinCare.Integration.Tests.ps1` | 25 passed, 0 failed |
| 12 | WPF Desktop STA | `Test-WinCareDesktop.ps1` (extracted) | Stage=Completed, Cancel=Cancelled, Timeout=TimedOut |
| 13 | WPF Preferences STA | `Test-WinCarePreferencesDesktop.ps1` (extracted) | Stage=Completed, Reloaded=Restored |
| 14 | WPF History STA | `Test-WinCareHistoryDesktop.ps1` (extracted) | Passed=True (custody sentinels intact) |
| 15 | History interop | `Test-WinCareHistoryInterop.ps1` (extracted) | Passed=True |
| 16 | WPF Management STA (full) | `Test-WinCareManagementDesktop.ps1` (extracted) | Passed=True, 19 steps |
| 17 | Extracted Candidate automation | `Test-WinCareCandidate.ps1` (extracted) | **exit 1 — `report` TimedOut at 180,082 ms** (17 prior features passed; `Missing=[report,compare]`) |
| 18 | WPF Unified Desktop STA | `Test-WinCareUnifiedDesktop.ps1` (extracted) | **exit 1 — `No selectable Process result for .` at Scoped inventory drill-down** (17 prior steps passed) |
| 19 | Shared SQLite provenance | `Build-SqliteAdapter.ps1 -Verify` (during build) | Verified |
| 20 | APNI package exclusion | package inventory + baseline test | no APNI/Legacy/Reference files |

**Blocker analysis:** Both failures occurred while unrelated `vmware-vmx`/browser load held host CPU at 43–100%; intermediate route timings roughly doubled versus documented earlier qualification (e.g. inventory 111 s; resources ~35–41 s). A direct CLI probe of the extracted package `-Feature inventory -Options @{Source='Processes'}` returned `Partial` with 358 `Process` records, confirming the route path itself works when it completes. The candidate `report` route timed out at its 180 s bound; the Unified run's inner inventory query returned a `Partial` response with no Process rows before its UI timeout. No product code change was made to relax timeouts or expectations.

## 8. Security Invariant Verification Evidence

| Invariant | Evidence |
|---|---|
| Default-deny system modification | Integration catalog safety-class/read-only enforcement; Management full harness contained only preview/custody fixture actions; 25/25 integration pass |
| Preview and explicit approval | Management steps: Preview without modification, Reject incorrect approval (Blocked), Preview exact recovery, Review fixed preference without applying (all pass) |
| Single-use approval and expiration | Management step Reject reused approval (Blocked); Integration action-lifecycle safeguards; pass |
| Target validation before execution | Management steps Reject stale target (Failed), Reject path outside allowlist (Blocked), Reject reparse-point workspace (Unavailable); pass |
| Authorization boundary enforcement | Integration Context Envelope rejects authorization fields; catalog rejects read-only -> action-apply escalation; pass |
| Post-execution verification | Management Confirm quarantine verify exact bytes, Restore and verify original artifact; pass |
| Audit integrity | Management Find recovery in audited history / Reopen cached recovery record; HistoryDesktop custody sentinels; LSDR Audit unit tests within 256 pass |
| Recovery protection | HistoryDesktop Passed (audit/action custody sentinels preserved); Management quarantine/restore pass |
| Secret redaction | Integration forbids disabling mandatory secret redaction and rejects secret-bearing fields; LSDR Security unit tests within 256 pass |
| Package integrity controls | Test-WinCarePackage pass; Integration tamper tests (runtime json/psm1/extra file; signed dual-manifest reuse) pass; baseline forbidden-path verifier test pass |
| Fail-closed catalog and permission validation | Integration catalog 43 features/7 families + malformed/escalation rejection + isolated extension protocol; baseline manifest guards; pass |

## 9. Trust-Boundary Note

SHA-256 manifests and fail-closed hash verification establish **content integrity**: extracted files match the pinned manifest. They do not establish **publisher authenticity**, because an actor able to replace both package and manifest can produce a self-consistent replacement. Publisher authentication requires the optional Signed profile with an existing trusted code-signing certificate and host trust. A verified Standard digest is not proof of who built or authorized the package. This distinction is documented in `.github/SECURITY.md`, `README.md`, and `Docs/Qualification/CANDIDATE-STATUS.md`.

## 10. Proposed RC.3 Version Transition (Owner Approval Required)

`VERSION` and tags were not modified. Proposed transition after blockers clear: owner approves `VERSION` change `2.0.0-rc.2` → `2.0.0-rc.3`; commit on approved candidate; create new tag `v2.0.0-rc.3` at that commit (do not alter existing `v2.0.0-rc.2` @ `5bc7547`); rebuild deterministic Standard package under the new version; rerun this qualification matrix; update release notes and publish only with separate owner approval.

## 11. Remaining Limitations and Unresolved Risks

- **Blocker:** `Test-WinCareCandidate` (report timeout) and `Test-WinCareUnifiedDesktop` (Process-source inventory returned no rows under contention) did not pass on this host at `d480b8d`; rerun on an idle host or hosted CI is required.
- Mandatory tests unavailable in current environment: Remaining desktop harness (targeted host-mutating fixtures) and elevated service qualification — excluded by §11.
- Elevated remediation, live ETW/watch capture, Signed/AllSigned distribution, Windows 10, RC.3 operational qualification, and GA remain unqualified.
- PSScriptAnalyzer reported 43 warnings / 69 information findings on the WinCare active surface; they are reported by severity but were not made blocking in this baseline scope.
- Desktop monolith refactor and performance/UX optimization remain deferred.
- Hosted GitHub Actions CI has not been executed (no push authorized).

## 12. Rollback Procedure

Initial baseline `0743d97` is preserved. Changes are isolated in branch `wincare-v2-baseline-stabilization-001`; `main` and all tags are untouched. To roll back: do not merge the branch; switch to `main` (`git switch main`) and retain or abandon the branch according to owner direction; regenerate `.wincare-dev` from the baseline with `Tools/Build-WinCare.ps1 -PrepareDev` if source-development engine state must match baseline; delete only task-owned temporary build directories under `%TEMP%\opencode`. Historical archives are byte-for-byte moves and can be restored by reverting the branch commits. No destructive cleanup or history rewrite was performed.

## 13. Acceptance Criteria Status

Met: APNI runtime removed; no unintended APNI payload; historical evidence preserved; active tests inventoried/reconciled; package controlled; source/extracted behavior verified for applicable passing harnesses; security invariants evidenced; no unsupported claims; version/main/tags unmodified; committed to branch; report produced.
Not met: all mandatory verification passing — two CI-applicable extracted harnesses failed due host-contention timeouts (`Test-WinCareCandidate`, `Test-WinCareUnifiedDesktop`).

**Final disposition: `PARTIAL_WITH_BLOCKERS`** — implementation is committed and ready for independent review once the two mandatory harness checks are rerun to pass on an uncontended host or hosted CI; this disposition is not RC.3 operational qualification or GA approval.
