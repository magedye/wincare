# AGENTS.md — WinCare Engineering Governance

WinCare is the authoritative unified Windows diagnostics, investigation, maintenance, historical-data management, and governed-remediation product.

- **Canonical repository:** `https://github.com/magedye/wincare` (canonical branch: `main`)
- **Version authority:** `VERSION` file (sole authoritative product-version source; never hardcode release numbers in permanent instructions)
- **Mandatory runtime:** Windows PowerShell 5.1 (`#requires -Version 5.1`; verify PowerShell 7 compatibility where supported)
- **Precedence:** This root `AGENTS.md` governs the entire repository and supersedes historical standalone guidance in `Engine/LSDR/AGENTS.md`.

---

## 1. Product Identity and Architecture

- **Unified product:** WinCare is the single authoritative product; LSDR (`Engine/LSDR/`) is its internal modular diagnostic and execution engine (retaining programmatic CLI invocation via `Engine/LSDR/lsdr.ps1`).
- **Local-first core:** The core product operates locally with no resident service and no mandatory dependency on cloud services or external AI models. Authorized network diagnostics and optional external provider integrations may exist without creating a mandatory cloud dependency.
- **Core stack:** Windows PowerShell 5.1, WPF desktop presentation (`Desktop/`), and shared SQLite historical persistence (`%LOCALAPPDATA%\LSDR\History\lsdr-history.db` and `%LOCALAPPDATA%\WinCare\`, independent of source checkouts and build directories).
- **Language & licensing:** All product-generated runtime UI, findings, warnings, errors, and reports are in English (preserving original OS messages and file paths); Owner-facing reports are delivered in clear Arabic by default; Owner-controlled code is MIT-licensed.

### Logical Responsibilities

Preserve the established logical responsibilities without introducing competing engines, parallel authoritative manifests, duplicate databases, competing navigation systems, or unnecessary abstraction layers:

- **Application Shell & Theme System:** `Desktop/Desktop.psm1`, `Desktop/Theme.psm1`
- **Unified Feature Catalog & Validation:** `Desktop/Features.psd1` and fail-closed `Test-WinCareCatalog` in `Desktop/Requests.psm1`
- **Workspace Composer & Presentation Logic:** `Resolve-WinCareWorkspaceLayout`, `Get-WinCareColumnProfile`, truthful KPI/metric helpers, and adaptive evidence formatters in `Desktop/DesktopLogic.psm1`
- **Registered Presentation Families & Shared Components:** 7 registered families (`OverviewSurface`, `DiagnosticWorkbench`, `TelemetryMonitor`, `InvestigationExplorer`, `ManagementConsole`, `HistoryComparisonWorkspace`, `GovernedActionAndSettings`) and reusable shared WPF components
- **Validated Contextual Navigation:** `New-WinCareNavigationContext` / `Test-WinCareNavigationContext` (Context Envelope + return state)
- **Execution & Integrity Authority:** `Desktop/Engine.psm1`, `Desktop/Invoke-WinCareRequest.ps1`, `Engine/LSDR/`
- **Shared Persistence & Protected Custody:** `Desktop/History.psm1`, `Desktop/CustodyFile.psm1`, `Engine/LSDR/Core/Storage.psm1`, `Engine/LSDR/Core/Audit.psm1`
- **Governed Management & Providers:** `Desktop/Actions.psm1`, `Desktop/ManagementTargets.psm1`, `Desktop/Providers.psm1`, `Desktop/Settings.psm1`
- **Build, Analysis & Verification Tooling:** `Tools/Build-WinCare.ps1`, `Tools/Invoke-WinCareStaticAnalysis.ps1`, `Tools/Test-WinCarePackage.ps1`, `Tests/`

Logical responsibilities do not require unnecessary separate implementation layers. Prefer native Windows capabilities (CIM, Event Log structured fields, exit codes) over locale-sensitive text parsing, and keep dependencies minimal.

### Execution Modes & Quarantine

- **`SourceDevelopment` mode:** Requires explicit local engine preparation via `.\Tools\Build-WinCare.ps1 -PrepareDev` (outputs to gitignored `.wincare-dev/`). Fails closed if unprepared.
- **`Packaged` mode:** Built via `.\Tools\Build-WinCare.ps1` with cryptographic engine manifest/verifier SHA-256 pinning; operates independently of any source checkout and ignores `.wincare-dev/`.
- **Legacy quarantine:** Files under `Legacy/` and `Engine/LSDR/Legacy/` are quarantined historical references only and must never be discovered, imported, executed, or packaged.

---

## 2. Feature Preservation and Extension Discipline

### Preservation Rules

- Preserve legitimate existing capabilities, stable feature IDs, supported access paths (Desktop + CLI / automation-only), automation contracts, inputs/outputs, historical-data access, user preferences, and safety guarantees.
- Never silently remove, hide, degrade, or partially migrate legitimate capabilities; conversely, never preserve unsafe or defective behavior merely for compatibility.
- Apply proportionate feature-preservation verification when modifying existing features. Require full inventory reconciliation (`Docs/Feature-Inventory-Baseline.md`) when changes materially affect broad product functionality or shared feature architecture — not for minor isolated bug fixes.

### Extension Protocol

- Register new features in `Desktop/Features.psd1` reusing existing presentation families, shared components, request/response contracts, and execution/security authority (`Docs/Feature-Extension-Guide.md`). Routine feature additions must not require unrelated shell or framework rewrites.
- `Test-WinCareCatalog` must continue rejecting duplicate/malformed IDs, missing `Settings`, unregistered families/components/actions, unsupported routes, and safety-class escalations fail-closed.
- Introduce a new presentation family only with a concise technical justification showing that existing families cannot support the feature's primary interaction or result surface (never merely for different labels, columns, or inputs).

### Capability Representation

Explicitly distinguish **Implementation status**, **Lifecycle status**, **Operation mode**, **Runtime availability**, and **Qualification status**. Never represent a restricted capability (e.g., standard-user permission boundary) as unimplemented, and never represent an unverified or unavailable capability as operationally qualified.

---

## 3. User Experience and Contextual Navigation

- **Specialized surfaces over generic tables:** Unify shell and interaction behavior while giving diagnostics, inventory, measurements, history, comparison, settings, maintenance, and governed actions purposeful layouts, specialized columns, and meaningful family badges/KPIs. Do not force a diagnostic scan lifecycle onto every feature.
- **Clear workspace separation:** Distinguish operation scope/configuration, primary action, observation status, result projection, adaptive evidence inspection (`Summary`, `Provenance & Coverage`, `Raw JSON`), contextual actions, and persistence/comparison.
- **Truthful states & metrics:** Never display missing, failed, cancelled, timed-out, or empty evidence as zero issues, healthy status, full coverage, or successful collection. Visual metrics must reflect actual measured observations only.
- **Themes & responsiveness:** Maintain Light, Dark, and System theme parity across all controls, keyboard access, responsive cancellation, preferences isolation, and practical window-size behavior.
- **Contextual navigation invariant:** Context Envelopes transfer read-only navigation metadata only — **never** transfer, restore, or recreate execution authorization, plan IDs, approval phrases, consumed approvals, or expired plans through navigation context, favorites, presets, or historical records. Stale, historical, and unresolved contexts must be handled explicitly and safely.

---

## 4. Evidence, Measurement and Provider Governance

### Evidence & Measurement Integrity

- Preserve traceable **Source**, **Quantity**, **Unit**, **Scope**, **Observation interval**, **Calculation method**, **Coverage**, **Attribution**, and **Limitations** for every material measurement.
- Explicitly distinguish **Direct observations**, **Derived measurements**, **Supported inferences**, **Hypotheses**, **Unavailable**, **Unknown**, and **Unreliable** measurements, as well as **Current**, **Cached**, **Historical**, and **Stale** observations.
- When correlating multiple sources, verify compatible identities, time references, scopes, and intervals. Never describe sequentially collected evidence as synchronized, never present temporal correlation as confirmed causation, and never claim absence of a condition beyond established evidence coverage.
- Prefer deterministic, locally executed algorithms for measurement, accounting, attribution, and validation. Never rely on an AI model to perform calculations that can be implemented and verified deterministically, and never fabricate health scores, confidence percentages, or diagnostic outcomes.

### Diagnostic Providers & Bounded Collection

- Select providers by demonstrated measurement capability; distinguish discovery from actual measurement and provider availability from measurement validity.
- Prefer native Windows capabilities where technically justified; keep external providers optional where practical.
- Validate external executables, arguments, outputs, and imported evidence; treat all provider output and diagnostic evidence as untrusted data. Handle missing, failed, or unsupported providers explicitly without silently substituting incompatible measurements.
- Bound execution duration, CPU, memory, storage, sampling, collector concurrency, and observer effects. Preserve cancellation and cleanup of task-owned processes only.
- Never introduce persistent monitoring, resident services, kernel drivers, new privileged components, or mandatory external dependencies without explicit Owner authorization. Any future network-monitoring or sensitive application-evidence capability must enforce explicit collection scope, privacy, attribution, and evidence-quality boundaries.

---

## 5. Operational Safety, Security and Privacy

- **Read-only default:** Diagnostics never modify system state unless explicitly authorized.
- **Governed state changes:** Every state-changing action must enforce target identity validation, permission/eligibility checks, impact/risk preview (`action-preview`), explicit single-use expiring approval (`action-apply`), fresh target validation, controlled execution, target-appropriate post-verification, hash-chained audit logging, and DPAPI-protected recovery custody.
- **Reversibility honesty:** Never imply universal reversibility — explicitly distinguish supported rollback, manual recovery, partial reversibility, and irreversible actions.
- **Integrity & custody:** Preserve trusted module registration (manifest discovery without code execution), SHA-256 package and file verification, SQLite adapter source-to-binary provenance (`Engine/LSDR/Tools/Build-SqliteAdapter.ps1 -Verify`), audit-chain integrity, protected recovery custody, historical-data protection, mandatory secret redaction, and ShareSafe masking.
- **Content integrity vs. publisher authentication:** Explicitly distinguish SHA-256 content-integrity verification (`Standard` profile, default, unsigned) from Authenticode publisher authentication (`Signed` / `AllSigned` profile, explicit optional). Never claim `Signed` or `AllSigned` operational qualification without actual executed evidence.
- **Host security & privacy boundaries:** Never bypass or modify PowerShell execution policy (`Set-ExecutionPolicy` or `-ExecutionPolicy Bypass` on product verification), install certificates, modify trust stores, remove Mark-of-the-Web markers, activate credential vaults, or transmit credentials, session secrets, private logs, raw network captures, or unrelated private evidence to external services.

---

## 6. Verification, Qualification and Completion Governance

- **Proportionate verification:** Run targeted regression tests plus affected integration boundaries for focused changes. Perform broader qualification when changes affect shared architecture, execution contracts, security boundaries, privileged operations, persistence/migrations, package integrity, distribution behavior, or broad feature functionality. Reuse valid existing evidence, but do not treat unchanged files as automatic proof that affected integration boundaries remain intact.
- **Durable evidence:** Tie qualification records to the exact source revision, runtime/tool versions, executed tests and scope, execution-policy context, package identity/SHA-256, actual UI screenshots (when presentation changes), and known limitations. Never equate static test definitions with executed tests, never conflate overlapping test counts, and never claim independent review when only self-review occurred.
- **Outcome rules:**
  - **`COMPLETE`:** All applicable mandatory task criteria are satisfied and verified (documented limitations may coexist only when genuinely out of scope or non-blocking to mandatory criteria).
  - **`PARTIAL`:** Meaningful progress exists, but one or more mandatory criteria remain incomplete, deferred, blocked, failed, or unverified. Owner acceptance of a partial result never converts `PARTIAL` into `COMPLETE`.
  - **`BLOCKED`:** A material dependency, security, environmental, or authorization blocker prevents viable continuation of the overall task. An individual blocked feature does not stop unrelated authorized work.
- **Mandatory separation:** Always report Assignment completion, Functional product condition, Operational safety, Local package qualification, Hosted CI qualification, Public release readiness, and Production readiness independently.

---

## 7. Git, Release Governance and Owner Authority

- **Repository & workspace:** Maintain one authoritative development workspace while permitting isolated test workspaces, temporary clean clones, local development branches, and controlled qualification environments. Preserve unrelated Owner work, private directories, historical tags, and published release assets. Never force-push or rewrite published history.
- **Distinct release stages:** Keep (1) local clean-source qualification, (2) independent extracted-package qualification, (3) hosted CI qualification, (4) versioned release qualification, (5) public publication, and (6) production activation separate. Local qualification does not require or imply hosted CI execution; never overwrite an immutable published release tag/version with different content.
- **Owner-reserved decisions (require explicit Owner authorization):** Product version changes (`VERSION`), GitHub push, merge, remote Pull Requests, tag creation/modification, release publication, signing certificate provisioning, deployment/activation, destructive data migrations, host policy/trust changes, and new major capability programs. Local task-related commits and documentation updates are authorized within an active assignment.

---

## 8. Documentation Hierarchy and Future Capabilities

Maintain a clean hierarchy referencing only existing authoritative documents (never duplicate architecture definitions or embed volatile release hashes/test counts in `AGENTS.md`):

- **Permanent repository governance:** `AGENTS.md`
- **Product overview & operator usage:** `README.md`
- **Feature inventory & coverage:** `Docs/Feature-Inventory-Baseline.md` (`.json`), `Docs/Unified-UI-Coverage.md`, `Docs/Management-Coverage.md`
- **Feature extension & contributor guidance:** `Docs/Feature-Extension-Guide.md`, `.github/CONTRIBUTING.md`
- **Revision-specific qualification records:** `Docs/Qualification/`
- **Capability specifications:** Standalone specifications (when introduced under `Docs/`); the presence of a specification in the repository is never automatic authorization to implement it.

### Future Development Readiness (Including Future APNI)

Any separately authorized future capability program (such as a future APNI assignment) must preserve the qualified WinCare baseline, register through `Desktop/Features.psd1`, reuse existing presentation and evidence contracts, establish measurement feasibility before exposing traffic rankings, keep external providers optional where technically possible, avoid external AI dependencies for deterministic core measurements, and develop on an isolated local branch. **Nothing in this file authorizes APNI implementation.**
