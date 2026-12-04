# AGENTS.md — WinCare v2

WinCare v2 is the unified Windows management, diagnostics, investigation, maintenance, and historical-data-management product. It consolidates WinCare 4.x (desktop shell and automation interface) and LSDR 0.x (internal diagnostics engine) into one authoritative source repository.

Canonical repository: https://github.com/magedye/wincare
Target product version: 2.0.0
Mandatory runtime: Windows PowerShell 5.1

---

## 1. Mission and Product Identity

WinCare v2 provides local-first, read-only-default system diagnostics, investigation, governed remediation, and historical-data management for Windows workstations. It is a modular, single-process orchestrator with an isolated internal engine and a WPF desktop presentation layer. There is no resident service, no GUI dependency beyond the desktop console, and no network dependency.

### Component responsibilities

- **Desktop presentation** (`Desktop/`): WPF window, settings center, history management, favorites, view modes, structured evidence display.
- **Application orchestration** (`Desktop/Engine.psm1`, `Desktop/Invoke-WinCareRequest.ps1`): request routing, isolated child-process module execution, timeout enforcement, output contract validation.
- **LSDR diagnostics and investigation** (`Engine/LSDR/`): system diagnostics, symptom scenarios, Windows Inspector, evidence collection and normalization, findings and metrics, process relationships, project/runtime awareness, resource analysis, network investigation, offline SRUM, comparisons, baselines, reporting, SQLite persistence, governed remediation.
- **Management and maintenance** (`Desktop/`): process closure, startup changes, scheduled task management, qualified service management, MSI/AppX removal, cleanup, quarantine and recovery, Windows customization, LSDR remediation, action history.
- **Shared storage and evidence** (`Engine/LSDR/Core/Storage.psm1`, `Engine/LSDR/Core/Audit.psm1`): SQLite historical database, hash-chained audit chain, baselines, reports, retention, integrity management.
- **Configuration and preferences** (`Configuration/`, `Desktop/Settings.psm1`): global and per-feature settings, favorites, saved presets.
- **Security and authorization** (`Desktop/` + `Engine/LSDR/Core/Security.psm1`): trusted module registration, package integrity, shareSafe masking, action preview/approval, protected audit and recovery custody.
- **Tests and build tooling** (`Tests/`, `Tools/`): unit, contract, integration, safety, security, performance tests; build and packaging scripts.

---

## 2. Engineering Architecture

- Modular implementation with isolated child-process modules for the LSDR engine.
- Native Windows-first approach: CIM, Event Log fields, exit codes over locale-sensitive text parsing.
- Mandatory Windows PowerShell 5.1 compatibility (`#requires -Version 5.1`). Verify PowerShell 7 compatibility where supported.
- WPF desktop architecture (WinCare presentation layer).
- Structured contracts: JSON/JSONL input-output, enforced max depth/size, deterministic IDs.
- Shared SQLite persistence under `%LOCALAPPDATA%\LSDR` (overridable via `-DataPath`) and `%LOCALAPPDATA%\WinCare`.
- Clear data ownership: application data independent of source repositories, Git worktrees, build directories, and extracted packages.
- English-only product-generated runtime interfaces: all menus, prompts, labels, findings, warnings, errors, recommendations, reports in English. Original OS messages and file paths preserved in their original language.
- MIT licensing for owner-controlled code.
- Minimal dependency and duplication principles: no duplicate business logic, no unnecessary abstraction layers.

---

## 3. Owner Authority

- Authorized implementation boundaries: execution, verification, approval, deployment, and publication are separate activities.
- Consequential owner decisions: product version, release publication, signing certificate, GitHub push/merge, data migration, host configuration changes.
- Routine engineering autonomy: bug fixes, refactoring within authorized scope, test coverage, build script maintenance.
- Preservation of unrelated owner work: never modify, delete, or clean up unrelated user resources.
- No unauthorized scope expansion: do not introduce new features, DB dependencies, broad refactoring, or unrelated docs beyond the authorized consolidation.
- Explicit authorization required for actual host changes: no `Set-ExecutionPolicy`, no certificate installation, no trust store modification, no downloaded-file marker removal.

---

## 4. Operational Safety

- Read-only default investigation: diagnostics never modify system state unless explicitly authorized.
- Explicit target identity: every action targets an exact, verified resource.
- Fresh target validation: approvals are bound to exact target hashes/paths; stale targets rejected.
- Action preview: every state-changing action must be previewed before approval.
- Bounded authorization: approvals expire, are single-use within a time window, and require exact phrases.
- Execution: governed through `Invoke-WinCareApprovedAction` against the protected store.
- Verification: post-execution verification of results and file hashes.
- Audit: hash-chained audit chain for all actions.
- Recovery: protected recovery records enable rollback of applied actions.
- Protected-target rules: arbitrary destructive actions, unrestricted cleanup, and unsafe remediation are prohibited.
- Favorites, presets, historical records, and cached previews must never bypass normal action authorization.

---

## 5. Security and Privacy

- Trusted module registration: module manifests discovered without executing module code.
- Package integrity: SHA-256 package and file validation for every distribution profile.
- Mandatory secret redaction: never serialize credentials, keys, tokens, or secure strings. ShareSafe reporting masks sensitive data.
- Host execution-policy compliance: do not set or bypass execution policy, install certificates, modify trust stores, or remove downloaded-file markers automatically.
- Optional signing: Standard profile is default (unsigned). Signed profile is explicit and enforces Authenticode + AllSigned qualification. No mandatory personal signing certificate.
- Audit-chain integrity: hash-chained audit records; audit and recovery authority separate from user-managed historical results.
- Recovery custody: protected recovery records preserved; restoring history must not revive consumed approvals or reactivate expired plans.
- Secure database management: SQLite with consistent backup; no plaintext credentials in database.
- No unauthorized external data disclosure: no network transmission of local evidence, no credential-vault activation, no security-policy weakening.

---

## 6. User Experience

- Shared design system: light, dark, and system themes; purpose-specific presentation templates.
- Global and per-feature settings: view mode, density, font size, time format, export format, max display rows.
- Favorites and saved presets: pinned features, view presets with filter and kind.
- Clear control and operation semantics: distinct button semantics for preview, approve, apply, cancel.
- Responsive desktop behavior: progress indicators, cancellation, structured errors, privilege indicators.
- Human-readable evidence: structured evidence panel with optional Raw JSON view.
- Explicit evidence limitations: unavailable SMART/counters/protected properties reported as `DataQuality=Unavailable`, not health failure.

---

## 7. Verification and Execution Efficiency

- Outcome-driven acceptance: every change verified against actual acceptance criteria.
- Reuse of valid evidence: do not repeat unnecessary tests; prefer targeted regression tests.
- Targeted regression: verify only affected areas after changes.
- Actual operational verification: run tests in Windows PowerShell 5.1 STA for GUI workflows.
- Bounded execution: explicit, proportionate timeouts for external processes, tests, builds, benchmarks.
- Non-interactive unattended commands: run in non-interactive mode where possible.
- Stall detection: detect stalled processes, unexpected interactive prompts, tasks without progress.
- Bounded retries: do not repeat unsuccessful operations without material change.
- Termination of task-owned processes only: safely terminate only processes owned by the current task.
- Focused independent review: material high-risk changes reviewed by a genuinely independent reviewer.
- No fabricated test results: never claim an unexecuted test passed.
- No unsupported readiness claims: do not claim "Production Ready" without specified evidence.
- Stop when the authorized outcome is achieved: do not introduce unnecessary work.

---

## 8. Git and Release Governance

- One canonical repository: https://github.com/magedye/wincare
- Canonical main branch: `main`
- One active development workspace
- Task-related local commits; preservation of unrelated owner changes
- Unified CI pipeline in `.github/workflows/`
- Unified product version: single `VERSION` file (source of truth: `2.0.0-rc.2`)
- Reproducible build inputs: build from clean, identifiable source revisions
- Package traceability: SHA-256 integrity manifests, commit SHA in package manifest
- Protected historical tags: previous tags (v4.x, v0.x) preserved, never rewritten
- No force-push; no destructive history rewriting
- Clean Clone qualification: fresh clone from GitHub main must independently build, test, package, and execute
- FINALIZE authorization boundaries: no push/merge/publish without separate owner authorization

---

## 9. Backup and Data Preservation

- Verified backups before consequential repository migrations, data migrations, destructive storage changes, or recovery-custody changes.
- Backup confidentiality: all backups local, outside Git, never uploaded to external services.
- Recovery verification: test restores in isolated destinations; never overwrite live data during backup testing.
- Preservation of original source data: original directories retained after backup.
- No recurring unnecessary backup copies for minor code changes.

---

## 10. Reporting

Clear Arabic owner reports covering:
- Actual outcome (COMPLETE / PARTIAL / BLOCKED)
- Verified functionality
- Material limitations and risks
- Release status
- Evidence (commit SHAs, package paths, SHA-256 hashes)
- Decisions genuinely required from the owner

Use additional scoped AGENTS.md files only when they provide necessary component-specific instructions. Remove or neutralize conflicting legacy instructions from the active execution scope while preserving historical copies where appropriate.
