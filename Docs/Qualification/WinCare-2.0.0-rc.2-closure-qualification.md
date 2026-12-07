# WinCare v2 — Final Assignment Compliance & 46-Criterion Qualification Record

- **Product Version:** `2.0.0-rc.2` (unchanged, per owner authority)
- **Qualified Source Commit:** `c25ed301b23e8e1eb63edfdea2df7d21dc1c1a04` (`c25ed30`)
- **Prior Preserved Baseline Candidate:** `25970bd7b698002c6d594aabc800a1d74eea1549` at `D:\APP\WinCare\dist\local-candidate-2.0.0-rc.2-25970bd\` (verified intact, ZIP SHA-256 `6E085583FF6A4A33476C497F6A4518B390353F120D28B3C8039850C0A446F8D1`)
- **Final Durable Local Standard Candidate:** `D:\APP\WinCare\dist\local-candidate-2.0.0-rc.2-c25ed30\WinCare-2.0.0-rc.2-Standard.zip`
  - **ZIP SHA-256 (Deterministic Double-Build Verified):** `85B5D0C2F24EB2BC6CEB541F93DD444AF8EA5B029D8FB4CB94632BD8C622DB0F`
  - **Size / File Count:** `557,809` bytes / `163` files (`sourceTreeDirty = false`)
  - **Engine Manifest SHA-256:** `E3B7A3F47ECEF0AA35362E20A9AC05B519A877353895BB7944F0EB1E78F469EF`
  - **SQLite Adapter Provenance SHA-256:** `6fe054269b811c8ce629a61a8c31c9390bcdaa1c5c004f6fe450b4a7ff8849bc`
- **Mandatory Runtime & Host Execution Policy Verified:** Windows PowerShell `5.1.26100.9711` + Pester `5.9.2`; native host policy `CurrentUser = RemoteSigned`, `LocalMachine = RemoteSigned` (unmodified, no bypass required or used in packaged runtime / child processes)
- **Machine-Readable Evidence:** [WinCare-2.0.0-rc.2-closure-qualification.json](WinCare-2.0.0-rc.2-closure-qualification.json), `dist\local-candidate-2.0.0-rc.2-c25ed30\qualification-evidence.json`, and `dist\local-candidate-2.0.0-rc.2-c25ed30\per-feature-policy-verification.json`
- **Feature Baseline & Extension Docs:** [Feature-Inventory-Baseline.md](../Feature-Inventory-Baseline.md), [Feature-Inventory-Baseline.json](../Feature-Inventory-Baseline.json), [Feature-Extension-Guide.md](../Feature-Extension-Guide.md)

---

## Overall Outcome (Section 38 Rules)

- **Assignment Completion (46-Criterion Matrix `A01–Q10`):** **COMPLETE** (`46 / 46` mandatory criteria **PASS**, `0 FAIL`, `0 PARTIAL`, `0 NOT VERIFIED`).
- **Restricted Runtime & Unverified Privileged Environments (Explicit Distinction per §38.1 / §38.2):**
  - `watch` (`Win32_ProcessStartTrace`): **Safe fail-closed behavior under restricted standard-user permissions is VERIFIED** (`Failed` / `DataQuality=Unavailable` / structured `InspectorQueryFailed`, zero crash). **Successful live ETW event capture under Administrator privileges is NOT VERIFIED** in this standard-user qualification run.
  - `windows-services` elevated mutations & live host remediation: **Standard-user read-only restriction banners and preview/approval rejection gates are VERIFIED**; **live elevated host mutation execution is NOT VERIFIED** (unauthorized on owner host).
- **Release & Operational Readiness Gates (Separated per §38.2 — Pending Owner Decision):** See the dedicated **Section 38.2 Release & Operational Readiness Gates** table below.

---

## Execution Policy Compliance Record (`-ExecutionPolicy Bypass` Audit)

- **Host Policy (`Get-ExecutionPolicy -List`):** `MachinePolicy=Undefined`, `UserPolicy=Undefined`, `Process=Undefined`, `CurrentUser=RemoteSigned`, `LocalMachine=RemoteSigned`. Host execution policy was **never modified**.
- **Impact on Prior Qualification:** Inside `run-final-qual.ps1`, all child processes (`Build-WinCare.ps1`, `Test-WinCarePackage.ps1`, `WinCare.Integration.Tests.ps1`, `Test-WinCareCandidate.ps1`, `Test-WinCareDesktop.ps1`, `Test-WinCarePreferencesDesktop.ps1`, `Test-WinCareHistoryDesktop.ps1`, `Test-WinCareHistoryInterop.ps1`, `capture-ui.ps1`) were spawned via `powershell.exe -NoProfile -NonInteractive -File ...` **without** `-ExecutionPolicy Bypass` (process-scoped bypass is not inherited by child `powershell.exe` invocations).
- **Direct Policy-Compliant Packaged Verification (`bypassUsed = false`):** Re-verified `Test-WinCarePackage.ps1` and `WinCare.ps1` across 24 feature executions directly on a freshly extracted copy of `WinCare-2.0.0-rc.2-Standard.zip` under native `RemoteSigned` with **zero `-ExecutionPolicy Bypass` at any process level** (`dist\local-candidate-2.0.0-rc.2-c25ed30\per-feature-policy-verification.json`).

---

## Complete 46-Criterion Acceptance Matrix (`A01–Q10`)

### Architecture (`A01–A07`)

| ID | Criterion | Status | Evidence |
|---|---|---|---|
| **A01** | WinCare as single authoritative product with internal modular LSDR engine | **PASS** | `Engine/LSDR/` consolidated internally; `Desktop/Engine.psm1` verified at `c25ed30`. |
| **A02** | Single authoritative product version (`VERSION` = `2.0.0-rc.2`) and coordinated lifecycle | **PASS** | `Get-WinCareProductVersion`, `Get-WinCareCatalog`, `WinCare-2.0.0-rc.2-Standard.manifest.json`. |
| **A03** | No competing manifest, diagnostic engine, database, or unnecessary configuration framework has been introduced | **PASS** | Single authoritative catalog (`Desktop/Features.psd1`), single internal diagnostic engine (`Engine/LSDR`), single shared SQLite database (`lsdr-history.db`), zero parallel manifests or competing config frameworks. |
| **A04** | Unified Feature Catalog (`Desktop/Features.psd1`) + 7 registered Presentation Families | **PASS** | 43 features, 7 presentation families, 13 components, 16 actions, 42 routes registered in `Desktop/Features.psd1`. |
| **A05** | Declarative Workspace Composer driving meaningful per-family presentation & interaction | **PASS** | `Resolve-WinCareWorkspaceLayout` drives `FamilyBadge`, `SafetyBadge`, family KPI labels, layout heights, toolbars, meters, inspector tabs, export/action gates across all 7 families. |
| **A06** | Mandatory Windows PowerShell 5.1, WPF, SQLite persistence, and explicit Source-Dev vs Packaged binding preserved | **PASS** | All 91 active scripts parsed under PS 5.1 (0 errors); clean-clone fail-closed before `-PrepareDev`; extracted package runs independently after deleting clone; STA WPF & SQLite interop passed. |
| **A07** | Catalog validation rejects invalid definitions and unresolved references appropriately | **PASS** | `Test-WinCareCatalog` (`Desktop/Requests.psm1`) verified fail-closed in `WinCare.Integration.Tests.ps1` (25/25) against duplicate/invalid/uppercase IDs, missing `Settings`, unregistered families/components/actions, unsupported routes, and read-only/preview safety-class escalations; isolated extension validation verified via `Get-WinCareCatalog -CatalogPath`. |

### Feature Preservation (`F01–F07`)

| ID | Criterion | Status | Evidence |
|---|---|---|---|
| **F01** | Complete Feature Inventory Baseline reconstructed from `e8a9954` | **PASS** | [Feature-Inventory-Baseline.md](../Feature-Inventory-Baseline.md) & `.json` (explicitly marked reconstructed from `e8a9954d0e677a9b7f112b518c80edb7c2f66fca`). |
| **F02** | All 43 baseline features preserved without silent removal or degradation | **PASS** | `BaselineCount=43`, `CurrentCount=43`, `Missing=0`; parity checked in `WinCare.Integration.Tests.ps1`. |
| **F03** | Desktop+CLI (42) and CLI Automation-Only (`report`) access paths preserved | **PASS** | `WinCare.ps1 -ListFeatures` lists all 43 features; `AutomationOnly` parity verified across `Desktop.psm1` and `DesktopLogic.psm1`. |
| **F04** | Operational restrictions & safety boundaries preserved per feature | **PASS** | `SafetyClass` enforced on all 43 items; `windows-services` read-only for standard users; `management` catalog-only; `action-preview`/`action-apply` two-step. |
| **F05** | Actual per-feature verification coverage across all 43 features | **PASS** | All **43 / 43** features executed directly against extracted `c25ed30` (see table below): 42/43 achieved full expected operational outcomes under native `RemoteSigned`; `watch` verified for **safe fail-closed handling under restricted standard-user permissions** (`Failed`/`DataQuality=Unavailable`), while **privileged Administrator live ETW capture remains unverified** in this non-elevated environment. |
| **F06** | Shared SQLite History, Baselines, Comparison, Backup & Restore preserved | **PASS** | `Test-WinCareHistoryDesktop.ps1` (26 steps PASS) + `Test-WinCareHistoryInterop.ps1` (`Passed=True`) + live `runs`/`run`/`baseline`/`compare-runs` executions. |
| **F07** | Settings Center, Favorites (navigation-only), and Saved View Presets preserved | **PASS** | `Test-WinCarePreferencesDesktop.ps1` (`Stage=Completed`, `Reloaded=Restored`, `Grouped=True`, `UnGrouped=True`) + live `favorites`/`settings` executions. |

### User Experience & Evidence (`U01–U11`)

| ID | Criterion | Status | Evidence |
|---|---|---|---|
| **U01** | Coherent Light, Dark, and System WPF design system with contrast parity | **PASS** | 46/46 WPF resource keys verified with Light/Dark parity; Light & Dark screenshots visually inspected (`01`–`07`). |
| **U02** | 7 genuinely distinct Presentation Families (specialized columns, badges, KPIs, geometry) | **PASS** | 20 specialized column templates (0 generic fallbacks in `Structured` mode), family badges/KPIs/layout heights verified across all 7 families. |
| **U03** | Guided Dashboard workflow bar (navigation-only, no auto-scans) | **PASS** | `DashboardQuickBar` verified in `01-dashboard-light.png`; navigation-only behavior confirmed. |
| **U04** | Truthful 10-state KPI cards (never claims Full or None detected pre-scan or on failure) | **PASS** | Verified in `WinCare.Integration.Tests.ps1` + live `Not scanned` KPIs in `02b-context-navigation-light.png`. |
| **U05** | Real-evidence visual meters without fabricated measurements | **PASS** | `01-dashboard-light.png`, `02-diagnostics-provenance-light.png`, `04-system-telemetry-light.png` + unit tests confirming 0 meters on empty/failed runs. |
| **U06** | Adaptive 3-tab Evidence Inspector (`Summary`, `Provenance & Coverage`, `Raw JSON`) | **PASS** | Implemented in `Desktop.psm1` & `DesktopLogic.psm1`; `Provenance & Coverage` verified live in `02-diagnostics-provenance-light.png`. |
| **U07** | Clear distinction between observed facts, hypotheses, limitations, and recommendations | **PASS** | `Format-WinCareStructuredEvidence` & `Format-WinCareEvidenceProvenance` unit-tested and visually verified. |
| **U08** | Structured Context Envelope cross-feature navigation + return navigation + stale/historical/unresolved handling | **PASS** | `New-WinCareNavigationContext` / `Test-WinCareNavigationContext` unit-tested (9 vectors) + live `InvestigateFinding` -> `ContextBanner` -> `ReturnContextBtn` verified in `02b-context-navigation-light.png`. |
| **U09** | Proactive privilege, scope, and historical read-only banners | **PASS** | Verified live in `05-services-restrictions-dark.png` (amber admin banner) and `06-history-data-dark.png` (historical read-only banner across all 6 historical views). |
| **U10** | Responsive cancellation, timeouts, and virtualized fast row filtering | **PASS** | `Test-WinCareDesktop.ps1` (`Cancel=Cancelled`, `Timeout=TimedOut`, `OpenedMs=3124`); PS 5.1 2000-row filtering & engine reuse optimizations preserved from `25970bd`. |
| **U11** | Representative actual UI screenshots captured from extracted package & visually inspected | **PASS** | 8 PNG screenshots (`01`, `02`, `02b`, `03`–`07`) captured from extracted `c25ed30` package covering all 7 families in Light & Dark themes. |

### Safety & Integrity (`S01–S07`)

| ID | Criterion | Status | Evidence |
|---|---|---|---|
| **S01** | Read-only default investigation & two-step preview/approval governance | **PASS** | All mutation routes require `action-preview` -> `action-apply`; read-only/historical views cannot expose live action buttons (`Desktop.psm1:1055-1076`). |
| **S02** | Fresh target identity, handle-bound custody, hash-chained audit, DPAPI recovery | **PASS** | `CustodyFile.psm1` handle-bound check + `Test-WinCareHistoryDesktop` custody preservation + live `action-history`/`action-preview`/`action-apply` safe boundary checks. |
| **S03** | Fail-closed package SHA-256 integrity, tamper detection, and Signed dual-manifest session-reuse defense | **PASS** | `Test-WinCarePackage.ps1` PASS under native `RemoteSigned`; `WinCare.Integration.Tests.ps1` verifies 5 Standard tamper vectors + Signed dual-manifest `PACKAGE-MANIFEST.json` tamper & delete-and-drop swap via `InModuleScope Engine`. |
| **S04** | SQLite adapter provenance verification (CIL + `ReflectionOnlyLoad` + `System32\winsqlite3.dll`) | **PASS** | `Build-SqliteAdapter.ps1 -Verify` PASS (`fingerprint=6fe054269b811c8ce629a61a8c31c9390bcdaa1c5c004f6fe450b4a7ff8849bc`). |
| **S05** | Fail-closed catalog & Context Envelope security invariants (zero historical->live leakage or approval bypass) | **PASS** | `Test-WinCareCatalog` blocks route/action escalation & case bypasses; `Test-WinCareNavigationContext` recursively blocks forbidden auth fields, `action-apply`/`action-preview`, far-future timestamps, and forces `Historical` on all 6 historical views. |
| **S06** | Mandatory secret redaction, ShareSafe masking, and preference/policy isolation | **PASS** | `Test-WinCarePreferencesValid` rejects `approvalPhrase` & `mandatorySecretRedaction=$false`; `SupportsExport` enforced in both UI and `Invoke-WinCareRequest.ps1`. |
| **S07** | Host execution-policy/cert/trust-store non-mutation & independent security review closure | **PASS** | Native `RemoteSigned` preserved unchanged & verified without `-ExecutionPolicy Bypass`; independent reviewer confirmed all 5 findings (1 High, 2 Medium, 2 Low) **CLOSED** with 0 blocking defects. |

### Extension & Maintainability (`E01–E04`)

| ID | Criterion | Status | Evidence |
|---|---|---|---|
| **E01** | Catalog-driven Feature Extension Protocol requiring no shell duplication | **PASS** | New features register declaratively in `Desktop/Features.psd1` and inherit grouping, layout composer, columns, inspector, and safety gates automatically. |
| **E02** | Fail-closed catalog schema & safety validator (`Test-WinCareCatalog`) | **PASS** | Exported by `Desktop/Requests.psm1`, enforced on every `Get-WinCareCatalog` call, tested against 8+ malformed/escalation cases. |
| **E03** | Concise developer extension guide | **PASS** | [Feature-Extension-Guide.md](../Feature-Extension-Guide.md). |
| **E04** | Executed isolated representative extension example (never shipped in production) | **PASS** | `sample-uptime-check` validated, composed, and executed read-only against `Get-WinCareSystem` in a temporary catalog inside `WinCare.Integration.Tests.ps1`, and confirmed absent from production `Desktop/Features.psd1`. |

### Qualification & Distribution (`Q01–Q10`)

| ID | Criterion | Status | Evidence |
|---|---|---|---|
| **Q01** | Static analysis & PS 5.1 parse gate across active scripts | **PASS** | `Invoke-WinCareStaticAnalysis.ps1`: `91` active PowerShell files parsed under PS 5.1, `0` analyzer issues. |
| **Q02** | PS 5.1 Pester unit/contract/safety/integration verification | **PASS** | Extracted `WinCare.Integration.Tests.ps1`: `25/25` PASS (`30.28s`); unchanged `Engine/LSDR/` (`0` diff lines since `25970bd`) reuses verified PS 5.1 LSDR `256/256` & Inspector `266/266` evidence. |
| **Q03** | Extracted-package CLI candidate automation qualification | **PASS** | `Test-WinCareCandidate.ps1`: `exit=0`, `19/19` expected attempts passed, `Missing=0` + `per-feature-policy-verification.json` (`23/24` pass, `watch` OS-elevation boundary). |
| **Q04** | Extracted-package STA WPF & SQLite interop qualification | **PASS** | `Test-WinCareDesktop` (`Completed`), `Test-WinCarePreferencesDesktop` (`Restored`), `Test-WinCareHistoryDesktop` (`26` steps), `Test-WinCareHistoryInterop` (`Passed=True`). |
| **Q05** | Clean-clone deterministic reproducible Standard package & independent extracted execution | **PASS** | Double build from clean clone `c25ed30` produced identical SHA-256 `85B5D0C2F24EB2BC6CEB541F93DD444AF8EA5B029D8FB4CB94632BD8C622DB0F`; clean clone deleted before extracted-package suites & native `RemoteSigned` verification ran. |
| **Q06** | Clean-clone `-PrepareDev` workflow verification | **PASS** | Fail-closed before `-PrepareDev`; `dirty=0` after `-PrepareDev`. |
| **Q07** | Visual UI verification across Light & Dark themes and all 7 families | **PASS** | 8 actual extracted-package screenshots (`01`–`07`, incl. `02b-context-navigation-light.png`) captured & visually inspected. |
| **Q08** | Prior `25970bd` candidate & unrelated owner resources preserved; new durable artifacts stored separately | **PASS** | `dist\local-candidate-2.0.0-rc.2-25970bd\` intact (`6E085583...`); `.gitignore` & `my-inbox/` untouched; new artifacts in `dist\local-candidate-2.0.0-rc.2-c25ed30\`. |
| **Q09** | Independent security & architecture review closure evidence | **PASS** | Independent read-only reviewer verified all 5 findings (1 High, 2 Medium, 2 Low) **CLOSED** with 0 blocking defects. |
| **Q10** | No APNI implementation or unauthorized unrelated expansion has occurred | **PASS** | Zero APNI implementation, specs, collectors, or dependencies added; `Engine/LSDR` executable code unchanged from `25970bd`; `VERSION` unchanged (`2.0.0-rc.2`); no unauthorized push, tag, or release publication. |

---

## Section 38.2 Release & Operational Readiness Gates (Separate from `A01–Q10`)

| Gate | Current Status | Notes / Required Owner Action |
|---|---|---|
| **Local Standard Package Qualification** | **QUALIFIED** | Clean-clone deterministic build `c25ed30`, SHA-256 `85B5D0C2F24EB2BC6CEB541F93DD444AF8EA5B029D8FB4CB94632BD8C622DB0F`, verified under native `RemoteSigned`. |
| **Hosted GitHub Actions CI** | **PENDING OWNER** | Local commits unpushed (`main` ahead of `origin/main`); requires Owner authorization to push and run hosted CI. |
| **Signed / AllSigned Distribution Qualification** | **UNQUALIFIED (Owner-Gated)** | Dual-manifest session-reuse defense is unit-tested (`InModuleScope Engine`), but live Authenticode-signed packaging and `AllSigned` execution require an Owner-supplied code-signing certificate. |
| **Elevated Live Remediation & `watch` ETW Capture** | **UNVERIFIED (Privileged Environment)** | Safe fail-closed behavior under restricted standard-user permissions is verified (`watch` returns `Failed`/`Unavailable`, `windows-services` blocks live changes with restriction banner). Successful privileged operation under Administrator elevation has **not** been qualified. |
| **Public Release & Versioning Readiness** | **PENDING OWNER** | Tag `v2.0.0-rc.2` already exists in repository history; do not overwrite immutable release identity. Recommend `2.0.0-rc.3` (after hosted CI) for Owner consideration; do not equate local Standard qualification with general availability. |

---

## Per-Feature Executed Verification Evidence (`F05` — All 43 Features on Extracted `c25ed30`)

| # | Feature ID | Execution Harness | Observed Outcome (Extracted `c25ed30`) |
|---|---|---|---|
| 1 | `dashboard` | `capture-ui.ps1` (STA WPF) | `Completed` (`01-dashboard-light.png`, 4 rows, meters + KPIs verified) |
| 2 | `favorites` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`278 ms`) |
| 3 | `history-data` | `Test-WinCareHistoryDesktop.ps1` + `capture-remaining-ui.ps1` | `Completed` (26 steps PASS + `06-history-data-dark.png`) |
| 4 | `settings` | `Test-WinCarePreferencesDesktop.ps1` + `capture-remaining-ui.ps1` | `Completed` (`Reloaded=Restored` + `07-settings-dark.png`) |
| 5 | `readiness` | `Test-WinCareCandidate.ps1` + `Test-WinCareDesktop.ps1` | `Completed` / `Partial` (expected coverage + cancel/timeout verified) |
| 6 | `system` | `Test-WinCareCandidate.ps1` + `capture-remaining-ui.ps1` | `Completed` (`04-system-telemetry-light.png`, RAM + disk meters) |
| 7 | `diagnostics` | `capture-ui.ps1` + `per-feature-policy-verification.json` | `Completed` (`02-diagnostics-provenance-light.png`, 9/9 modules, 105 rows, + Custom `6541 ms`) |
| 8 | `scenario` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`155057 ms`) |
| 9 | `diagnostic-catalog` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`4973 ms`) |
| 10 | `runs` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`2102 ms`) |
| 11 | `run` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`2195 ms`) |
| 12 | `baseline` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`2417 ms`) |
| 13 | `compare-runs` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`3193 ms`, baseline vs run comparison) |
| 14 | `resources` | `Test-WinCareCandidate.ps1` + `02b-context-navigation-light.png` | `Completed` + live Context Envelope arrival & return verified |
| 15 | `inventory` | `Test-WinCareCandidate.ps1` + `capture-remaining-ui.ps1` | `Partial` (`03-processes-investigation-light.png`, 3,025 rows) |
| 16 | `search` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Partial` (`44232 ms`) |
| 17 | `history` | `Test-WinCareCandidate.ps1` | `Completed` / `Partial` |
| 18 | `watch` | `per-feature-policy-verification.json` (`RemoteSigned`) | **Restricted-permission safe behavior VERIFIED** (`Failed` / `DataQuality=Unavailable` / structured error, zero crash); **privileged Administrator ETW capture (`Win32_ProcessStartTrace`) NOT VERIFIED** |
| 19 | `projects` | `Test-WinCareCandidate.ps1` | `Completed` / `Partial` |
| 20 | `network` | `Test-WinCareCandidate.ps1` | `Completed` / `Partial` |
| 21 | `port` | `Test-WinCareCandidate.ps1` | `Completed` (port `135`) + `Unavailable` rejection (port `0`) |
| 22 | `connections` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Partial` (`15835 ms`) |
| 23 | `record` | `Test-WinCareCandidate.ps1` | `Completed` (live record ID inspected) |
| 24 | `open-snapshot` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Partial` (`49242 ms`, opened exported JSON snapshot) |
| 25 | `script-inspection` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`6258 ms`, local `.ps1` inspected) |
| 26 | `srum` | `Test-WinCareCandidate.ps1` | `Completed` (exact fixture totals `123` / `456` verified) |
| 27 | `applications` | `Test-WinCareCandidate.ps1` | `Completed` |
| 28 | `workspace` | `Test-WinCareCandidate.ps1` | `Completed` (exact byte/exclusion/junction boundaries verified) |
| 29 | `project-packages` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`439 ms`, `package.json` + `requirements.txt`) |
| 30 | `report` | `Test-WinCareCandidate.ps1` + `per-feature-policy-verification.json` | `Completed` / `Partial` (JSON/HTML/CSV export verified) |
| 31 | `compare` | `Test-WinCareCandidate.ps1` | `Completed` (self-snapshot `Comparable=True`) |
| 32 | `package` | `Test-WinCareCandidate.ps1` + `per-feature-policy-verification.json` | `Completed` (`2715 ms` under native `RemoteSigned`) |
| 33 | `management` | `Test-WinCareCandidate.ps1` + `WinCare.Integration.Tests.ps1` | `Completed` (catalog-only definitions) |
| 34 | `startup-items` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`337 ms`) |
| 35 | `scheduled-tasks` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`2439 ms`) |
| 36 | `windows-services` | `capture-remaining-ui.ps1` (STA WPF) | `Completed` (`05-services-restrictions-dark.png`, 332 services + standard-user restriction banner) |
| 37 | `cleanup-review` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Partial` (`281 ms`, `.pytest_cache` candidate reviewed safely) |
| 38 | `temporary-files` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`285 ms`, aged sandbox `.tmp` reviewed safely) |
| 39 | `windows-settings` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`248 ms`) |
| 40 | `maintenance` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`3118 ms`) |
| 41 | `action-preview` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Blocked` (`2124 ms`, safe fail-closed rejection of invalid `Mode:Automatic` operation) |
| 42 | `action-apply` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Blocked` (`2399 ms`, safe fail-closed rejection of nonexistent plan ID) |
| 43 | `action-history` | `per-feature-policy-verification.json` (`RemoteSigned`) | `Completed` (`2681 ms`) |
