# WinCare v2 Feature Extension Guide

WinCare v2 uses a **Catalog-Driven Feature Extension Protocol** anchored in [Desktop/Features.psd1](../Desktop/Features.psd1) and enforced fail-closed by `Test-WinCareCatalog` in [Desktop/Requests.psm1](../Desktop/Requests.psm1). New diagnostic, investigation, or maintenance capabilities can be added without modifying the desktop shell (`Desktop/Desktop.psm1`) or duplicating navigation, theming, filtering, evidence inspection, or safety infrastructure.

---

## 1. Architecture Overview

Every WinCare feature is registered once in `Desktop/Features.psd1` and automatically inherits:

1. **Navigation Discovery & Grouping:** `Get-WinCareNavigationGroupName` reads the feature's `Group` metadata directly; sidebar search, favorites pinning, and view presets work automatically.
2. **Presentation Family & Workspace Composition:** `Resolve-WinCareWorkspaceLayout` resolves the feature's `Family`, `Components`, `Actions`, `PrimaryActionLabel`, `GuidanceBanner`, `InspectorTabs`, and export eligibility.
3. **Specialized Columns:** `Get-WinCareColumnProfile` maps the feature's `ColumnTemplate` to purpose-specific `DataGrid` columns in `Structured` and `Compact` modes (and `GenericFallback` in `Detailed` mode).
4. **Adaptive Evidence Inspector:** Every feature automatically receives the 3-tab inspector (`Summary`, `Provenance & Coverage`, `Raw JSON`) backed by `Format-WinCareStructuredEvidence` and `Format-WinCareEvidenceProvenance`.
5. **Read-Only Default & Governed Actions:** `Test-WinCareCatalog` enforces fail-closed safety invariants before the desktop shell or CLI dispatcher accepts the catalog.

---

## 2. Registered Presentation Families

Choose one of the 7 registered `PresentationFamilies` in `Desktop/Features.psd1`:

| Family | Intended Purpose |
|---|---|
| `OverviewSurface` | Home overview, guided workflow entry points, navigation-only favorites |
| `DiagnosticWorkbench` | Readiness, health scans, symptom scenarios, capability catalogs |
| `TelemetryMonitor` | System capacity, hardware/OS metrics, resource sampling with visual meters |
| `InvestigationExplorer` | Process, startup, timeline, project, network, port, script, and SRUM explorers |
| `ManagementConsole` | Target inventories, safe cleanup review, Windows settings, maintenance |
| `HistoryComparisonWorkspace` | Shared SQLite runs, baselines, snapshot inspection, before/after comparison |
| `GovernedActionAndSettings` | Action preview/approval, cross-month audit/recovery, package proof, Settings Center |

---

## 3. Adding a New Feature (Minimal Steps)

### Step A — Register the Feature in `Desktop/Features.psd1`

Add an item under `Items = @(...)` using only registered `Family`, `Route`, `Components`, `Actions`, `SafetyClass`, and `ColumnTemplate` values:

```powershell
@{
    Id                 = 'sample-uptime-check'
    Name               = 'Sample Uptime Check'
    Group              = 'Health & Diagnostics'
    Family             = 'TelemetryMonitor'
    Route              = 'System'
    Input              = 'None'
    Seconds            = 30
    PrimaryActionLabel = 'Collect'
    SafetyClass        = 'ReadOnly'
    SupportsExport     = $true
    SupportsHistory    = $false
    ColumnTemplate     = 'ResourceTelemetry'
    Components         = @('SummaryCards','VisualMeters','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
    Actions            = @('Collect','Export')
    Description        = 'Read-only system uptime and capacity check reusing the System route.'
}
```

If the feature introduces a **new backend route**, add the route name to `SupportedRoutes` in `Desktop/Features.psd1`, implement the route handler in `Desktop/Providers.psm1` or `Engine/LSDR/`, and register the route dispatch case in `Desktop/Invoke-WinCareRequest.ps1`.

### Step B — Mandatory Catalog Safety & Validation Rules

`Test-WinCareCatalog` fails closed if any rule is violated:

- `Id` must be unique, lowercase kebab-case (`^[a-z][a-z0-9-]{0,39}$`).
- `Group`, `Name`, `Description`, `PrimaryActionLabel`, and `ColumnTemplate` must be non-empty.
- `Family` must exist in `PresentationFamilies`.
- `Route` must exist in `SupportedRoutes`.
- Every entry in `Components` must exist in `Components`; every entry in `Actions` must exist in `Actions`.
- `Seconds` must be an integer in `5..900`.
- `SafetyClass` must be one of `ReadOnly`, `CatalogOnly`, `HistoricalReadOnly`, `PreviewOnly`, `GovernedWrite`, `ElevatedGovernedWrite`, or `LocalPreferences`.
- **Fail-Closed Safety Invariant:** Features with `SafetyClass` in `ReadOnly`, `CatalogOnly`, `HistoricalReadOnly`, or `LocalPreferences` are **forbidden** from binding to `ActionApply` or declaring mutation actions (`PreviewAction`, `PreviewTerminate`, `PreviewPurge`, `PrepareApproval`).

### Step C — Contextual Navigation Rules

Features participating in cross-view investigation must pass structured read-only **Context Envelopes** created with `New-WinCareNavigationContext` and validated via `Test-WinCareNavigationContext`:

- Context envelopes carry navigation metadata only (`sourceFeatureId`, `targetFeatureId`, `entityType`, `entityId`, `filterHint`, `observationRef`, `evidenceRefs`, `observedAtUtc`, `isHistorical`, `returnState`).
- Envelopes **never** carry `PlanId`, `ApprovalPhrase`, `ApproveText`, `ConfirmPlanId`, `ActionId`, `ActionTarget`, or execution directives, and **cannot** target `action-apply`.
- Stale or historical contexts are explicitly flagged and require fresh live collection before any governed action.

---

## 4. Isolated Verification Checklist

Before proposing any new feature for production inclusion:

1. Validate catalog registration via `Get-WinCareCatalog -CatalogPath <temp-catalog.psd1>`.
2. Verify layout composition via `Resolve-WinCareWorkspaceLayout` and column specialization via `Get-WinCareColumnProfile`.
3. Verify read-only execution contract via `Invoke-WinCareRequest.ps1` (or provider unit test) under Windows PowerShell 5.1.
4. Verify structured evidence & provenance output via `Format-WinCareStructuredEvidence` and `Format-WinCareEvidenceProvenance`.
5. Run `pwsh -File .\Tools\Invoke-WinCareStaticAnalysis.ps1` and the WinCare Pester 5.x integration suite under Windows PowerShell 5.1.

See the isolated extension verification tests in [Tests/WinCare.Integration.Tests.ps1](../Tests/WinCare.Integration.Tests.ps1) for a complete, executable example that validates extension discovery, layout resolution, and execution in a temporary catalog without shipping sample features in production.
