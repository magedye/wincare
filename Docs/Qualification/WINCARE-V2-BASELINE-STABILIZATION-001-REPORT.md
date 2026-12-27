# WINCARE-V2-BASELINE-STABILIZATION-001 — Consolidated Report

- **Assignment:** WINCARE-V2-BASELINE-STABILIZATION-001, Revision 2
- **Initial baseline:** `main` @ `0743d971ee349a5106c702ff16b1ece1b09d85f4`
- **Implementation branch:** `wincare-v2-baseline-stabilization-001` (pushed to `origin`)
- **Candidate source commit (package-bound):** `649c835c632374380710da15dbcea097adfe631a`
- **Product version (`VERSION`):** `2.0.0-rc.2` (unmodified)
- **Hosted CI run:** https://github.com/magedye/wincare/actions/runs/52179529190 (`WinCare v2 CI`, `success`, head `649c835`)
- **Final package ZIP SHA-256:** `17DB892B2AE4BBF4B74FE8520A4D2571BC44ECB496431562BE870BC8DBB39CDE`
- **Final disposition:** **READY_FOR_INDEPENDENT_REVIEW**

## 1. Repository State

- Initial state: branch `main`, HEAD `0743d97`, only untracked `my-inbox/` (preserved untouched throughout).
- Final state: branch `wincare-v2-baseline-stabilization-001`; implementation commits include `c2e0afd`, `3dfdb26`, `d480b8d`, `497cbe6`, hosted-CI compatibility commits `0db1036`, `d937d89`, `4ad9ba3`, `1f918b3`, `770bf47`, `fb14849`, `649c835`, plus docs-only qualification report commits. Only untracked `my-inbox/`.
- `main` and all tags unchanged (`v2.0.0-rc.1`, `v2.0.0-rc.2`, `v4.1.0-rc.2`, `v4.1.0-rc.3`, `v4.1.0-rc.4`, `v4.2.0-rc.4`). No merge, sign, or publish was performed.
- Effort: estimated one focused execution session (~3–5 agent-hours equivalent); actual extended session including local execution, hosted-CI diagnosis, and closure (~4 hours elapsed including CI waits).

## 2. Verified Findings and Disposition

| Finding | Verification result | Disposition |
|---|---|---|
| APNI runtime remains after feature removal | Confirmed modules, imports, view/mode registrations, tests, harnesses, task notes | Removed from active code; history archived under `Legacy/APNI/` |
| Qualification evidence stale vs HEAD | Confirmed HEAD was 17 commits ahead of `c25ed30` | Rebuilt candidate from clean source; historical records not packaged |
| Legacy tests and assets active in repo | Confirmed 49 obsolete Win11Debloat tests, TestData, Scripts/Regfiles/Schemas/Languages, task notes | Moved byte-for-byte under `Legacy/Retired-WinCare-Carried-Assets/` and `Legacy/APNI/` |
| Packaging allowlist implicit and qualification-doc mismatch | Confirmed hardcoded list and missing `WinCare-<version>.md` lookup | Explicit `Packaging/PackageManifest.json` (packaged and fail-closed); lookup removed |
| CI misses active tests | Confirmed several harnesses not executed by CI | `Tests/ActiveTestManifest.json` established; CI reconciled including LSDR Integration/Performance |
| Windows 10 / trust-boundary claims broader than evidence | Confirmed | README/Engine README updated; trust boundary added to `SECURITY.md` |
| Desktop monolith refactor | Out of scope (§11) | Deferred; no refactor performed |
| LSDR interactive scan progress callback defect | `lsdr.ps1` called `Show-LsdrProgress -Activity/-Status/-PercentComplete` while `UI.psm1` expected `-ModuleId/-Index/-Total`; Integration/Performance suites failed 6/20 | Fixed signature in `497cbe6`; 20/20 pass PS 5.1 and PS 7 |
| Independent review findings (manifests/policy/guards) | Incomplete LSDR manifest, duplicated non-fail-closed package rules, nested APNI path gap, narrow APNI scan | Corrected in `497cbe6`; guards expanded |
| Local host contention blockers | Host CPU 43–100%, free memory 0.2–1.6 GB, competing `vmware-vmx`/browser workloads; Candidate/Unified timed out | Hosted GitHub Actions Windows runner provided suitable conditions; both pass |
| Hosted Unified Desktop harness race | Step 17 clicked `InspectCurrent` (starting a request) and step 18 clicked `Collect` while busy, triggering deferred close and indefinite wait | Fixed test ordering in `1f918b3`; identity and evidence assertions preserved |
| Hosted Unified script-inspection assertion format | Assertion expected JSON `"Executed": false` while structured Summary evidence renders `Executed: False` | Assertion aligned in `649c835`; sentinel boundary check preserved |
| Hosted CI wrapper exit-code capture | PowerShell 5.1 `Start-Process -PassThru` returned null `ExitCode`; cmd `0>` parsed as stdin redirect | Corrected in `4ad9ba3`/`fb14849` with cmd wrapper + leading-redirection exit file; Candidate runs directly with streaming output |
| Candidate diagnostic visibility | One intermediate hosted run returned `Failed` for read-only `history` (55 s) without retaining message | Added Message/ErrorCode/EngineErrors to candidate attempt rows in `770bf47`; final hosted run passed all 19 expected attempts |

## 3. APNI Decommissioning Evidence

- Removed tracked files: `Engine/LSDR/Core/ApniAccounting.psm1`, `ApniObservation.psm1`.
- Removed active references: import list, `ValidateSet` view and branch in `Core/Inspector.psm1`; `Inspect-Windows.ps1` mode; `Desktop/Engine.psm1` mode list; `Apni` route in `Desktop/Features.psd1`.
- Archived inert historical material in `Legacy/APNI/`: `Docs/APNI-Foundation-Spec.md`, `Docs/Qualification/APNI-*.md`, `Tests/Inspector/Test-ApniAccounting.ps1`, `Tools/Test-ApniEtwMeasurement*.ps1`, `Tasks/apni-plan.md`, `apni-todo.md`, `README.md`.
- Regression guard `Tests/BaselineStabilization.Tests.ps1` scans active runtime, engine (`Core`, `Modules`, `Tools`, `Tests`, `Profiles`, `Rules`, `Schemas`), Desktop, Tools, Configuration, and root scripts for APNI references/routes/views; verifies archive presence.
- Package evidence: extracted final package contains zero files matching APNI/Legacy/Reference; verifier applies packaged `Packaging/PackageManifest.json` policy fail-closed, including nested `Apni/` paths.

## 4. Active Test Manifest and CI Reconciliation

- `Tests/ActiveTestManifest.json` lists Pester suites, Inspector self-test, harnesses, helpers, CI applicability, and explicit exclusions. Includes LSDR Unit, Contract, Safety, Integration, Performance; baseline guard fails if any LSDR test directory is omitted.
- CI executes: integration, suite safety, baseline stabilization Pester suites; LSDR Unit/Contract/Safety and Integration/Performance (PS 5.1 + PS 7); Inspector self-test; extracted-package Desktop, Preferences, History, HistoryInterop, Candidate, Unified Desktop, Management; deterministic double build. Unified/Management/Candidate steps stream progress and are bounded by a 12-minute wrapper timeout (15-minute step timeout); test timeouts, assertions, thresholds, and security controls unchanged.
- Excluded from baseline scope (declared, unexecuted): `Test-WinCareRemainingDesktop.ps1` (requires targeted host-mutating fixture switches; default invocation selects no workflow) and `Invoke-WinCareServiceQualification.ps1` (elevated session required; excluded by assignment §11).
- Harness fixes: Management recovery-reopen step waits for `action-history` collection (`3dfdb26`); Unified step ordering (`1f918b3`) and structured evidence assertion (`649c835`); Candidate diagnostics (`770bf47`).

## 5. Legacy Asset Disposition

- Archived 461 files under `Legacy/Retired-WinCare-Carried-Assets/`: `Scripts/` (82), `Regfiles/` (243), `Schemas/` (10), `Configuration/Languages/` (52), 49 obsolete test files + 22 `TestData` files, 2 historical pre-consolidation task notes, and archive README. Nothing deleted; no active root location remains.
- 10 files under `Legacy/APNI/`. Historical `Docs/Qualification/` WinCare records remain preserved and are not packaged.

## 6. Packaging Integrity and Candidate Identity

- Explicit allowlist `/Packaging/PackageManifest.json` (`sourceFiles`, `trackedDirectories`, `builtEngineRoot`, `forbiddenPathPrefixes`, `forbiddenPathRegexes`), packaged and consumed fail-closed by both build and verifier; validated non-empty forbidden rules and nested APNI regex.
- Clean-clone deterministic build from `649c835` (sourceTreeDirty=false), confirmed independently by hosted CI double build and local clean-clone rebuild:
  - ZIP SHA-256: `17DB892B2AE4BBF4B74FE8520A4D2571BC44ECB496431562BE870BC8DBB39CDE`
  - Size 561,642 bytes; ZIP entries 165 = 164 payload files listed in `WINCARE-MANIFEST.json` + `WINCARE-MANIFEST.json` itself. `Test-WinCarePackage.ps1` reports 164 verified payload files.
  - Manifest SHA-256 `70317FF8F0D6DDAFF0B19294E9C6CE1331CEA709568D5A258F95DDED2926CD56`; engine release `0.3.0`; engine manifest `9E51B65C66EBC4ABA3AEA8C633B42F051B7F2152BE95209EF3D6AC0432FDA3F7`; engine ZIP `C9D1FE90A150038A36C47C2AEF114527CC01B7E363DA04621553CC21714D6908`; SQLite adapter `9caf06896966aae197997e78a1a63ab4a88f6f8ecb44c0a6cbeb3e6855f618d7`
- `Test-WinCarePackage.ps1`: `isValid=True`, 164 verified payload files, `ExecutionMode=Packaged`, `HashStatus=Passed`; package includes `Packaging/PackageManifest.json`.
- Packaged docs: `Unified-UI-Coverage.md`, `Management-Coverage.md`, `Qualification/CANDIDATE-STATUS.md` marking candidate unpublished and not operationally qualified; no historical WinCare/APNI qualification record packaged.
- Source-development path: clean-clone `Build-WinCare.ps1 -PrepareDev` and `WinCare.ps1 -Feature package` succeeded (`SourceDevelopment`, `Passed`).

## 7. Mandatory Verification Matrix and Actual Results

| # | Verification | Command / environment | Actual result |
|---|---|---|---|
| 1 | Feature catalog / security invariants / tamper | Pester `Tests/WinCare.Integration.Tests.ps1` (CI + local) | 25 passed, 0 failed |
| 2 | Test-suite safety | Pester `Tests/TestSuiteSafety.Tests.ps1` | 2 passed, 0 failed |
| 3 | Baseline guards | Pester `Tests/BaselineStabilization.Tests.ps1` | 13 passed, 0 failed |
| 4 | Windows PowerShell 5.1 active Pester combined | CI PS 5.1 qualification | 40 passed, 0 failed |
| 5 | LSDR Pester Unit/Contract/Safety + Integration/Performance (PS 5.1) | CI PS 5.1 qualification | 276 passed, 0 failed |
| 6 | LSDR Pester suites (PS 7) | CI PS 7 job | 276 passed, 0 failed |
| 7 | Inspector self-test | CI PS 5.1 qualification | 259 passed, 0 failed, 76 files parsed (local host policy RemoteSigned ran 7 additional conditional `Test-HostSigning` host-fixture assertions: 266 passed total) |
| 8 | Static analysis + PS 5.1 parse | CI static job + local | 101 files parsed; 0 errors; PSScriptAnalyzer WinCare Errors=0, Warnings=43, Information=69; LSDR 9 paths, 0 issues |
| 9 | Deterministic clean build | Hosted CI double build + local clean clone | identical SHA-256 `17DB892B...` |
| 10 | Extracted package integrity | CI + local `Test-WinCarePackage.ps1` | valid, 164 payload files, HashStatus Passed |
| 11 | Extracted Integration Pester | CI + local extracted | 25 passed, 0 failed |
| 12 | WPF Desktop STA | GitHub-hosted Windows CI | success, Stage=Completed |
| 13 | WPF Preferences STA | GitHub-hosted Windows CI | success, Stage=Completed |
| 14 | WPF History STA | GitHub-hosted Windows CI | success, Passed=True |
| 15 | History interop | GitHub-hosted Windows CI | success, Passed=True |
| 16 | WPF Management STA (full) | GitHub-hosted Windows CI | success, Passed=true, Error=null |
| 17 | Extracted Candidate automation | GitHub-hosted Windows CI | **success**; all 19 feature/negative attempts `Expected=true`, `Missing=[]` |
| 18 | WPF Unified Desktop STA | GitHub-hosted Windows CI | **success**; `Passed=true`, `Error=null`, elapsed 218,312 ms |
| 19 | Shared SQLite provenance | during build | Verified |
| 20 | APNI package exclusion | package inventory + baseline test | no APNI/Legacy/Reference files; packaged policy enforced |
| 21 | LSDR interactive scan progress callback | Integration/Performance suites invoking `lsdr.ps1` without `-NonInteractive` | 20/20 pass after fix |

- **Earlier local blocker resolution:** Local Candidate/Unified failures were caused by host CPU/memory contention (`vmware-vmx`/browser workloads, 43–100% CPU, 0.2–1.6 GB free memory) and masked the Unified test race and assertion defects above. Hosted Windows CI provided a suitable STA/WPF environment and passed both mandatory harnesses with original timeouts, assertions, and thresholds.
- **Residual observation:** One intermediate hosted run returned `Failed` for the read-only `history` route (55 s) while adjacent runs returned `Partial`/passed; the final hosted run completed all candidate attempts successfully. No reproducible product defect was identified; monitor during RC.3 operational qualification.

## 8. Security Invariant Verification Evidence

| Invariant | Evidence |
|---|---|
| Default-deny system modification | Integration catalog safety-class/read-only enforcement; Management full harness preview/custody outcomes; pass |
| Preview and explicit approval | Management steps: Preview without modification, Reject incorrect approval (Blocked), Preview exact recovery, Review fixed preference without applying; pass |
| Single-use approval and expiration | Management step Reject reused approval (Blocked); Integration action-lifecycle safeguards; pass |
| Target validation before execution | Management steps Reject stale target (Failed), Reject path outside allowlist (Blocked), Reject reparse-point workspace (Unavailable); pass |
| Authorization boundary enforcement | Integration Context Envelope rejects authorization fields; catalog rejects read-only escalation; pass |
| Post-execution verification | Management Confirm quarantine verify exact bytes, Restore and verify original artifact; pass |
| Audit integrity | Management audited history/reopen; HistoryDesktop custody sentinels; LSDR Audit unit tests within 276 pass |
| Recovery protection | HistoryDesktop Passed (custody sentinels preserved); Management quarantine/restore pass |
| Secret redaction | Integration forbids disabling mandatory secret redaction; LSDR Security unit tests within 276 pass |
| Package integrity controls | Test-WinCarePackage pass; Integration tamper tests; baseline forbidden-path verifier test; pass |
| Fail-closed catalog and permission validation | Integration catalog 43 features/7 families + malformed/escalation rejection + extension protocol; baseline manifest guards; pass |

## 9. Trust-Boundary Note

SHA-256 manifests and fail-closed hash verification establish **content integrity**: extracted files match the pinned manifest. They do not establish **publisher authenticity**, because an actor able to replace both package and manifest can produce a self-consistent replacement. Publisher authentication requires the optional Signed profile with an existing trusted code-signing certificate and host trust. A verified Standard digest is not proof of who built or authorized the package. Documented in `.github/SECURITY.md`, `README.md`, and `Docs/Qualification/CANDIDATE-STATUS.md`.

## 10. Proposed RC.3 Version Transition (Owner Approval Required)

`VERSION` and tags were not modified. Proposed transition after independent review: owner approves `VERSION` change `2.0.0-rc.2` → `2.0.0-rc.3`; commit on approved candidate; create new tag `v2.0.0-rc.3` at that commit (do not alter existing `v2.0.0-rc.2` @ `5bc7547`); rebuild deterministic Standard package under the new version; rerun qualification matrix; update release notes and publish only with separate owner approval.

## 11. Remaining Limitations and Unresolved Risks

- Elevated remediation, live ETW/watch capture under Administrator, Signed/AllSigned distribution, Windows 10, RC.3 operational qualification, and GA remain unqualified.
- `Test-WinCareRemainingDesktop.ps1` and `Invoke-WinCareServiceQualification.ps1` remain out of baseline scope and unexecuted: Remaining defaults to no workflow, its service/AppX/registry/DNS/MSI/temp modes require targeted host fixtures, and its TypeScript mode requires external Node/tsc tooling; ServiceQualification requires elevation. Both were classified `applicableToBaseline:false` in the initial manifest before CI runs, consistent with assignment §11 (not retrospective reclassification).
- PSScriptAnalyzer 43 warnings / 69 information findings: 21 singular-noun and 2 approved-verb naming-only; 17 ShouldProcess warnings apply to internal primitives invoked only via governed `Actions.psm1` apply path (governance verified); 3 automatic-variable assignments (`$matches` in build helper, `-Profile` in tests) have no observed functional effect. No material security/functional finding.
- Desktop monolith refactor and performance/UX optimization remain deferred.
- Residual `history` route variance observed once on hosted CI (see §7); not reproducible in final run.

## 12. Rollback Procedure

Initial baseline `0743d97` is preserved. Changes are isolated in branch `wincare-v2-baseline-stabilization-001`; `main` and all tags untouched. To roll back: do not merge the branch; switch to `main`; retain or abandon the branch per owner direction; regenerate `.wincare-dev` from baseline with `Tools/Build-WinCare.ps1 -PrepareDev` if needed; delete only task-owned temporary build directories under `%TEMP%\opencode`. Historical archives are byte-for-byte moves and can be restored by reverting branch commits. No destructive cleanup or history rewrite was performed.

## 13. Acceptance Criteria and Final Disposition

- Retired APNI runtime removed and no unintended APNI package payload: met.
- Historical evidence preserved; legacy assets archived without deletion: met.
- Active tests inventoried and reconciled with CI: met.
- Package contents controlled by packaged fail-closed manifest; 165 ZIP entries = 164 payload + manifest reconciled: met.
- Source and extracted-package behavior verified; both outstanding mandatory harnesses pass in hosted CI: met.
- Affected security invariants evidenced; no material security/functional blocker remains: met.
- Previous successful evidence reused and valid; final candidate/package bound to `649c835` / `17DB892B...`: met.
- No unsupported qualification claims; `VERSION`, `main`, release tags unchanged: met.
- Consolidated report complete; implementation committed and pushed to branch: met.

**Final disposition: `READY_FOR_INDEPENDENT_REVIEW`** — this disposition is not RC.3 operational qualification or GA approval.
