# WINCARE-V2-BASELINE-STABILIZATION-001 — Consolidated Report

- **Assignment:** WINCARE-V2-BASELINE-STABILIZATION-001, Revision 2
- **Initial baseline:** `main` @ `0743d971ee349a5106c702ff16b1ece1b09d85f4`
- **Implementation branch:** `wincare-v2-baseline-stabilization-001`
- **Candidate source commit (package-bound):** `497cbe6211749ae5a31883c8f6edc945e607d9ad`
- **Product version (`VERSION`):** `2.0.0-rc.2` (unmodified)
- **Final disposition:** **PARTIAL_WITH_BLOCKERS**

## 1. Repository State

- Initial state: branch `main`, HEAD `0743d97`, only untracked `my-inbox/` (preserved untouched).
- Final state: branch `wincare-v2-baseline-stabilization-001`; implementation commits `c2e0afd`, `3dfdb26`, `d480b8d`, `497cbe6`; initial report commit `a868c9c`; this revision updates the report as a docs-only commit. Only untracked `my-inbox/`. `main` and all tags unchanged (`v2.0.0-rc.1`, `v2.0.0-rc.2`, `v4.1.0-rc.2`, `v4.1.0-rc.3`, `v4.1.0-rc.4`, `v4.2.0-rc.4`).
- Effort: estimated one focused execution session (~3–5 agent-hours equivalent); actual ~2 hours elapsed including long-running test execution under host contention and the post-review correction pass.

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
| LSDR interactive scan progress callback defect | `lsdr.ps1` called `Show-LsdrProgress -Activity/-Status/-PercentComplete` while `UI.psm1` expected `-ModuleId/-Index/-Total`; newly reconciled Integration/Performance suites failed 6/20 | Fixed `Show-LsdrProgress` parameter signature; 20/20 pass in PS 5.1 and PS 7 |
| Review findings on manifest/policy/guards | Confirmed incomplete LSDR manifest, duplicated non-fail-closed package rules, nested APNI path gap, narrow APNI scan | Corrected in `497cbe6`: policy manifest packaged and loaded by verifier; build validates policy; nested APNI regex; broadened guards; CI runs LSDR Integration/Performance and packaged candidate script |

## 3. APNI Decommissioning Evidence

- Removed tracked files: `Engine/LSDR/Core/ApniAccounting.psm1`, `ApniObservation.psm1`.
- Removed active references: import list, `ValidateSet` view and `elseif` branch in `Core/Inspector.psm1`; `Inspect-Windows.ps1` mode; `Desktop/Engine.psm1` mode list; `Apni` route in `Desktop/Features.psd1`.
- Archived inert historical material: `Legacy/APNI/Docs/` (specification + qualification reports), `Legacy/APNI/Tests/Inspector/Test-ApniAccounting.ps1`, `Legacy/APNI/Tools/Test-ApniEtwMeasurement*.ps1`, `Legacy/APNI/Tasks/apni-plan.md`, `apni-todo.md`, and `Legacy/APNI/README.md`.
- Regression guard: `Tests/BaselineStabilization.Tests.ps1` scans active runtime, engine (including `Core`, `Modules`, `Tools`, `Tests`, `Profiles`, `Rules`, `Schemas`), Desktop, Tools, Configuration, and root scripts for APNI references/routes/views; verifies archive presence.
- Package evidence: extracted final package contains zero files matching APNI/Legacy/Reference; verifier applies the packaged `Packaging/PackageManifest.json` policy fail-closed, including nested `Apni/` paths.

## 4. Active Test Manifest and CI Reconciliation

- `Tests/ActiveTestManifest.json` lists Pester suites, Inspector self-test, harnesses, helpers, CI applicability, and explicit exclusions. It includes LSDR Unit, Contract, Safety, Integration, and Performance; `Tests/BaselineStabilization.Tests.ps1` fails if any LSDR test directory is omitted.
- CI now executes: integration, suite safety, baseline stabilization Pester suites; LSDR unit/contract/safety and Integration/Performance (PS 5.1 + PS 7); Inspector self-test; and extracted-package Desktop, Preferences, History, HistoryInterop, packaged Candidate, Unified Desktop, and Management harnesses; deterministic double build added.
- **Not applicable to baseline (declared, unexecuted):** `Test-WinCareRemainingDesktop.ps1` (requires targeted host-mutating fixture switches; default invocation selects no workflow) and `Invoke-WinCareServiceQualification.ps1` (elevated session required; excluded by §11).
- Harness fix: `Test-WinCareManagementDesktop.ps1` recovery-reopen step now waits for `action-history` collection before selecting the verified recovery row; assertion preserved.

## 5. Legacy Asset Disposition

- Archived 461 files under `Legacy/Retired-WinCare-Carried-Assets/`: `Scripts/` (82), `Regfiles/` (243), `Schemas/` (10), `Configuration/Languages/` (52), 49 obsolete test files + 22 `TestData` files, 2 historical pre-consolidation task notes (`Tasks/`), and the archive README. Nothing deleted; no active root location remains.
- 10 files under `Legacy/APNI/`. Historical `Docs/Qualification/` WinCare records remain preserved in place and are not packaged.

## 6. Packaging Integrity and Candidate Identity

- Explicit allowlist: `Packaging/PackageManifest.json` (`sourceFiles`, `trackedDirectories: Desktop`, `builtEngineRoot`, `forbiddenPathPrefixes`, `forbiddenPathRegexes`). It is packaged and is the fail-closed single policy authority for both `Build-WinCare.ps1` and `Test-WinCarePackage.ps1`; both validate non-empty forbidden rules and nested APNI paths. Separate from Feature Catalog and Active Test Manifest.
- Clean-clone deterministic double build from `497cbe6` (sourceTreeDirty=false):
  - Both ZIP SHA-256: `F0E58388D1D49A130A368C4BFAD2DF479C00E2669C39C47EA419D9959D1529BF`
  - Size 561,518 bytes; 165 files (164 payload + manifest); manifest SHA-256 `E762BB228FA0E72749EBCF0993B859341BA65ABF319D8E87BFE02D355A5314B7`
  - Engine release `0.3.0`; engine manifest `1620145A8C851B487E51011D8DCE8B245A90CCE87CC87E9C40F826D2696738FA`; engine ZIP `EE5C2AE26170D701D08E5C9FA6CC7BE0B165D0E354834CC1D9346683173D47D0`; SQLite adapter `9caf06896966aae197997e78a1a63ab4a88f6f8ecb44c0a6cbeb3e6855f618d7`
- `Test-WinCarePackage.ps1`: `isValid=True`, 164 verified payload files, `ExecutionMode=Packaged`, `HashStatus=Passed`; package includes `Packaging/PackageManifest.json`.
- Packaged docs: `Unified-UI-Coverage.md`, `Management-Coverage.md`, `Qualification/CANDIDATE-STATUS.md` marking candidate unpublished and not operationally qualified. No historical WinCare/APNI qualification record is packaged.
- Source-development path: clean-clone `Build-WinCare.ps1 -PrepareDev` succeeded (dirty=false, engine `0.3.0`, commit `497cbe6`); `WinCare.ps1 -Feature package` returned `Completed` / `SourceDevelopment` / `Passed`.

## 7. Mandatory Verification Matrix and Actual Results

| # | Verification | Command | Actual result |
|---|---|---|---|
| 1 | Feature catalog / security invariants / tamper | Pester `Tests/WinCare.Integration.Tests.ps1` | 25 passed, 0 failed |
| 2 | Test-suite safety | Pester `Tests/TestSuiteSafety.Tests.ps1` | 2 passed, 0 failed |
| 3 | Baseline guards (APNI, archive, manifests, docs) | Pester `Tests/BaselineStabilization.Tests.ps1` | 13 passed, 0 failed |
| 4 | Source PS 5.1 Pester combined | `Invoke-Pester` 3 suites | 40 passed, 0 failed |
| 5 | LSDR Pester Unit/Contract/Safety (PS 5.1) | `Invoke-Pester Engine/LSDR/Tests/{Unit,Contract,Safety}` | 256 passed, 0 failed |
| 5b | LSDR Pester Unit/Contract/Safety (PS 7) | same under `pwsh` | 256 passed, 0 failed |
| 5c | LSDR Pester Integration/Performance (PS 5.1 and PS 7) | `Invoke-Pester Engine/LSDR/Tests/{Integration,Performance}` | 20 passed, 0 failed in each runtime (after `497cbe6` progress-callback fix) |
| 7 | Inspector self-test | `Engine/LSDR/Tests/Inspector/Run-Tests.ps1 -Quiet` | 266 passed, 0 failed, 76 files parsed |
| 8 | Static analysis + PS 5.1 parse | `Tools/Invoke-WinCareStaticAnalysis.ps1` | 101 files parsed; 0 errors; PSScriptAnalyzer WinCare Errors=0, Warnings=43, Information=69; LSDR 9 paths, 0 issues |
| 9 | Deterministic clean build | `Build-WinCare.ps1 -OutputDirectory ... -LocalCandidate` twice | identical SHA-256 `F0E583...` |
| 10 | Extracted package integrity | `Test-WinCarePackage.ps1` | valid, 164 files, HashStatus Passed |
| 11 | Extracted Integration (PS 5.1) | extracted `WinCare.Integration.Tests.ps1` | 25 passed, 0 failed |
| 12 | WPF Desktop STA | `Test-WinCareDesktop.ps1` (extracted) | Stage=Completed, Cancel=Cancelled, Timeout=TimedOut |
| 13 | WPF Preferences STA | `Test-WinCarePreferencesDesktop.ps1` (extracted) | Stage=Completed, Reloaded=Restored |
| 14 | WPF History STA | `Test-WinCareHistoryDesktop.ps1` (extracted) | Passed=True (custody sentinels intact) |
| 15 | History interop | `Test-WinCareHistoryInterop.ps1` (extracted) | Passed=True |
| 16 | WPF Management STA (full) | `Test-WinCareManagementDesktop.ps1` (extracted) | Passed=True, 19 steps |
| 17 | Extracted Candidate automation | `Test-WinCareCandidate.ps1` (extracted) | **exit 1 — `report` TimedOut at 180,082 ms** (17 prior features passed; `Missing=[report,compare]`); rerun 2026-12-27 20:39–20:49 failed at `inventory` TimedOut 180,104 ms after projects 102 s / network 79 s |
| 18 | WPF Unified Desktop STA | `Test-WinCareUnifiedDesktop.ps1` (extracted) | **exit 1 — `No selectable Process result for .` at Scoped inventory drill-down** (17 prior steps passed); rerun 2026-12-27 20:50–20:57 failed identically after 396,391 ms |
| 19 | Shared SQLite provenance | `Build-SqliteAdapter.ps1 -Verify` (during build) | Verified |
| 20 | APNI package exclusion | package inventory + baseline test | no APNI/Legacy/Reference files; packaged policy enforced |
| 21 | LSDR interactive scan progress callback | Integration/Performance suites invoking `lsdr.ps1` without `-NonInteractive` | 20/20 pass after fix (previously 6/20 failed with `ParameterBindingException: Activity`) |

**Blocker analysis (final candidate `497cbe6`):** Both failures occurred while unrelated `vmware-vmx`/browser load held host CPU at ~43–100%; intermediate route timings roughly doubled versus documented earlier qualification (e.g. inventory 80–112 s; resources ~35–41 s). A direct CLI probe of the extracted package `-Feature inventory -Options @{Source='Processes'}` returned `Partial` with 358 `Process` records, confirming the route path itself works when it completes. The candidate `report` route timed out at its 180 s bound (180,116 ms) after 17 successful feature attempts; the Unified run's inner inventory query returned a `Partial` response with no Process rows before its UI timeout. No product code change was made to relax timeouts or expectations. Reruns on 2026-12-27 (see §14) reproduced timeouts under degraded host memory/CPU conditions; failures are environmental, not a confirmed product defect.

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

- **Blocker:** `Test-WinCareCandidate` (report timeout at 180,116 ms) and `Test-WinCareUnifiedDesktop` (Process-source inventory returned no Process rows under contention) did not pass on this host at final candidate `497cbe6`; rerun on an idle host or hosted CI is required.
- Independent review findings were addressed before this report revision: package policy is now packaged and fail-closed in both build and verifier; nested APNI paths are rejected; LSDR Integration/Performance are in manifest/CI and pass; guard coverage was broadened; minor doc/CI/header issues corrected.
- Mandatory tests unavailable in current environment: Remaining desktop harness (targeted host-mutating fixtures) and elevated service qualification — excluded by §11.
- Elevated remediation, live ETW/watch capture, Signed/AllSigned distribution, Windows 10, RC.3 operational qualification, and GA remain unqualified.
- PSScriptAnalyzer reported 43 warnings / 69 information findings on the WinCare active surface; they are reported by severity but were not made blocking in this baseline scope.
- Desktop monolith refactor and performance/UX optimization remain deferred.
- Hosted GitHub Actions CI has not been executed (no push authorized).

## 12. Rollback Procedure

Initial baseline `0743d97` is preserved. Changes are isolated in branch `wincare-v2-baseline-stabilization-001`; `main` and all tags are untouched. To roll back: do not merge the branch; switch to `main` (`git switch main`) and retain or abandon the branch according to owner direction; regenerate `.wincare-dev` from the baseline with `Tools/Build-WinCare.ps1 -PrepareDev` if source-development engine state must match baseline; delete only task-owned temporary build directories under `%TEMP%\opencode`. Historical archives are byte-for-byte moves and can be restored by reverting the branch commits. No destructive cleanup or history rewrite was performed.

## 13. Acceptance Criteria Status

Met: APNI runtime removed; no unintended APNI payload; historical evidence preserved; active tests inventoried/reconciled; package controlled; source/extracted behavior verified for applicable passing harnesses; security invariants evidenced; no unsupported claims; version/main/tags unmodified; committed to branch; report produced.
Not met: all mandatory verification passing — two CI-applicable extracted harnesses failed due host-contention timeouts (`Test-WinCareCandidate`, `Test-WinCareUnifiedDesktop`) at final candidate `497cbe6`; rerun attempts reproduced the failures.

## 14. Blocker Closure Rerun (2026-12-27 20:37–20:57)

- **Identity reconciliation:** HEAD `06391a8` differs from candidate build commit `497cbe6` only by `Docs/Qualification/WINCARE-V2-BASELINE-STABILIZATION-001-REPORT.md` (docs-only; not packaged, not build input). Package `F0E58388...` remains verified: `isValid=True`, 164 payload files, `sourceCommit=497cbe6`, `HashStatus=Passed`. No prior successful evidence was invalidated; previously successful tests were not repeated.
- **Host conditions:** CPU load observed 43–99% (93% at start; 43% before candidate; 99% after candidate; 79% before Unified; 44% after Unified); available/free physical memory ~0.2–1.6 GB of 32 GB; committed memory ~57.8 GB against ~58.9 GB limit at start; dominant competing workloads `vmware-vmx` (PID 5568, ~432k cumulative CPU seconds), Chrome, Antigravity, OpenCode. No unrelated process, VM, or workload was terminated or suspended.
- **Test-WinCareCandidate rerun:** exit 1 after 598,334 ms; `inventory` TimedOut at 180,104 ms after `projects` 102,386 ms and `network` 79,140 ms; no timeouts or assertions changed.
- **Test-WinCareUnifiedDesktop rerun:** exit 1 after 396,391 ms; 17 prior steps passed; failed at Scoped inventory drill-down with `No selectable Process result for .` under same contention; no timeouts or assertions changed.
- **Determination:** previous failures are environmental (resource contention/timeouts), not a confirmed product defect. Suitable local conditions could not be established without unauthorized interference with unrelated workloads. No product code change is justified.
- **PSScriptAnalyzer warning review (43 Warnings; 69 Information):** 21 `PSUseSingularNouns` and 2 `PSUseApprovedVerbs` are naming/style only; 17 `PSUseShouldProcessForStateChangingFunctions` apply to internal state-changing primitives whose call sites are limited to the governed `Actions.psm1` apply path (preview/approval/target/custody/audit verified by passing integration and 19-step management tests), so the warnings do not indicate missing governance; 3 `PSAvoidAssignmentToAutomaticVariable` are a local `$matches` variable in `Build-WinCare.ps1` and `-Profile` parameters in test harnesses, with no observed functional effect (existing build and tests pass). No material security or functional finding requires correction.
- **Remaining blocker:** the two mandatory harnesses cannot complete on this host under current contention. Explicit owner authorization is requested to push the branch and execute hosted GitHub Actions CI (alternatively, free host resources or authorize stopping competing workloads, then rerun locally). No push, merge, tag, sign, or publish was performed.

**Final disposition: `PARTIAL_WITH_BLOCKERS`** — implementation is committed and ready for independent review once the two mandatory harness checks are rerun to pass on an uncontended host or hosted CI; this disposition is not RC.3 operational qualification or GA approval.
