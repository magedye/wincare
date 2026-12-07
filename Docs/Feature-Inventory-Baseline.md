# WinCare v2 Feature Inventory Baseline & Final Disposition

> **Baseline Provenance:** Reconstructed baseline from previously reviewed commit `e8a9954d0e677a9b7f112b518c80edb7c2f66fca` compared against the current unified catalog in [Desktop/Features.psd1](../Desktop/Features.psd1).

## Summary

- **Baseline features (`e8a9954`):** 43 features (42 interactive Desktop+CLI, 1 CLI automation-only: `report`).
- **Current features:** 43 features (0 removed, 0 silently degraded, 0 hidden regressions).
- **Registered presentation families:** 7 (`OverviewSurface`, `DiagnosticWorkbench`, `TelemetryMonitor`, `InvestigationExplorer`, `ManagementConsole`, `HistoryComparisonWorkspace`, `GovernedActionAndSettings`).
- **Machine-readable inventory:** [Feature-Inventory-Baseline.json](Feature-Inventory-Baseline.json).

## Presentation Family Mapping

| Presentation Family | Display Name | Feature Count | Assigned Feature IDs |
|---|---|---|---|
| `DiagnosticWorkbench` | Diagnostic Workbench | 5 | `readiness`, `diagnostics`, `scenario`, `diagnostic-catalog`, `management` |
| `GovernedActionAndSettings` | Governed Action, Audit & Settings | 5 | `settings`, `package`, `action-preview`, `action-apply`, `action-history` |
| `HistoryComparisonWorkspace` | History & Comparison Workspace | 8 | `history-data`, `runs`, `run`, `baseline`, `compare-runs`, `open-snapshot`, `report`, `compare` |
| `InvestigationExplorer` | Investigation Explorer | 12 | `inventory`, `search`, `history`, `watch`, `projects`, `network`, `port`, `connections`, `record`, `script-inspection`, `srum`, `project-packages` |
| `ManagementConsole` | Governed Management Console | 9 | `applications`, `workspace`, `startup-items`, `scheduled-tasks`, `windows-services`, `cleanup-review`, `temporary-files`, `windows-settings`, `maintenance` |
| `OverviewSurface` | Overview & Quick Launch | 2 | `dashboard`, `favorites` |
| `TelemetryMonitor` | Telemetry Monitor | 2 | `system`, `resources` |

## Complete 43-Feature Inventory and Disposition Matrix

| # | Feature ID | Name | Group | Family | Route | Input | Access | Safety Class | Restrictions | Evidence & Persistence | Disposition |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 | `dashboard` | Dashboard | Home | `OverviewSurface` | `Dashboard` | `None` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Session evidence + ShareSafe export | Preserved & Enhanced |
| 2 | `favorites` | Favorites | Home | `OverviewSurface` | `Favorites` | `None` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Session-only / restricted export | Preserved & Enhanced |
| 3 | `history-data` | History & data | History & Data | `HistoryComparisonWorkspace` | `HistoryData` | `HistoryQuery` | Desktop+CLI | `HistoricalReadOnly` | Read-only SQLite/snapshot view; requires fresh live collection before acting. | Session evidence + ShareSafe export | Preserved & Enhanced |
| 4 | `settings` | Settings | Settings & Engine | `GovernedActionAndSettings` | `Settings` | `SettingsAction` | Desktop+CLI | `LocalPreferences` | Local user preferences only; isolated from trusted security policies and approvals. | Session-only / restricted export | Preserved & Enhanced |
| 5 | `readiness` | Readiness | Health & Diagnostics | `DiagnosticWorkbench` | `Readiness` | `None` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 6 | `system` | System health | Health & Diagnostics | `TelemetryMonitor` | `System` | `None` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 7 | `diagnostics` | Health diagnostics | Health & Diagnostics | `DiagnosticWorkbench` | `Diagnostics` | `OptionalModules` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 8 | `scenario` | Diagnose a symptom | Health & Diagnostics | `DiagnosticWorkbench` | `Scenario` | `Scenario` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 9 | `diagnostic-catalog` | Diagnostic catalog | Health & Diagnostics | `DiagnosticWorkbench` | `DiagnosticCatalog` | `None` | Desktop+CLI | `CatalogOnly` | Catalog-only reference; no direct OS modifications. | Session evidence + ShareSafe export | Preserved & Enhanced |
| 10 | `runs` | Diagnostic run history | History & Data | `HistoryComparisonWorkspace` | `Runs` | `None` | Desktop+CLI | `HistoricalReadOnly` | Read-only SQLite/snapshot view; requires fresh live collection before acting. | Session evidence + ShareSafe export | Preserved & Enhanced |
| 11 | `run` | Saved diagnostic run | History & Data | `HistoryComparisonWorkspace` | `Run` | `Run` | Desktop+CLI | `HistoricalReadOnly` | Read-only SQLite/snapshot view; requires fresh live collection before acting. | Session evidence + ShareSafe export | Preserved & Enhanced |
| 12 | `baseline` | Save diagnostic baseline | History & Data | `HistoryComparisonWorkspace` | `Baseline` | `Baseline` | Desktop+CLI | `LocalPreferences` | Local user preferences only; isolated from trusted security policies and approvals. | Session evidence + ShareSafe export | Preserved & Enhanced |
| 13 | `compare-runs` | Compare diagnostic runs | History & Data | `HistoryComparisonWorkspace` | `CompareRuns` | `RunPair` | Desktop+CLI | `HistoricalReadOnly` | Read-only SQLite/snapshot view; requires fresh live collection before acting. | Session evidence + ShareSafe export | Preserved & Enhanced |
| 14 | `resources` | Resources | Health & Diagnostics | `TelemetryMonitor` | `Resources` | `None` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 15 | `inventory` | Processes and startup | Investigations | `InvestigationExplorer` | `Scan` | `None` | Desktop+CLI | `GovernedWrite` | Read-only by default; governed preview + explicit approval + fresh target verification required. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 16 | `search` | Search system evidence | Investigations | `InvestigationExplorer` | `Search` | `Query` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 17 | `history` | History and terminals | Investigations | `InvestigationExplorer` | `History` | `None` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Session evidence + ShareSafe export | Preserved & Enhanced |
| 18 | `watch` | Watch process starts | Investigations | `InvestigationExplorer` | `Watch` | `None` | Desktop+CLI | `ReadOnly` | Read-only observation; Windows `Win32_ProcessStartTrace` ETW capture requires Administrator privileges (fails closed as Unavailable in standard-user sessions). | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 19 | `projects` | Projects and runtimes | Investigations | `InvestigationExplorer` | `Projects` | `OptionalRoot` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 20 | `network` | Network | Network & Usage | `InvestigationExplorer` | `Network` | `None` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 21 | `port` | Port lookup | Network & Usage | `InvestigationExplorer` | `Port` | `Port` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 22 | `connections` | Connection investigation | Network & Usage | `InvestigationExplorer` | `Connections` | `None` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 23 | `record` | Current record inspection | Investigations | `InvestigationExplorer` | `Inspect` | `Record` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 24 | `script-inspection` | Inspect a local script | Investigations | `InvestigationExplorer` | `Inspect` | `Script` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 25 | `open-snapshot` | Open Inspector report | History & Data | `HistoryComparisonWorkspace` | `OpenSnapshot` | `Json` | Desktop+CLI | `HistoricalReadOnly` | Read-only SQLite/snapshot view; requires fresh live collection before acting. | Session evidence + ShareSafe export | Preserved & Enhanced |
| 26 | `srum` | SRUM import | Network & Usage | `InvestigationExplorer` | `Srum` | `Csv` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 27 | `applications` | Installed applications | Management & Cleanup | `ManagementConsole` | `Applications` | `None` | Desktop+CLI | `GovernedWrite` | Read-only by default; governed preview + explicit approval + fresh target verification required. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 28 | `workspace` | Storage and workspace | Management & Cleanup | `ManagementConsole` | `Workspace` | `Root` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 29 | `project-packages` | Project packages | Investigations | `InvestigationExplorer` | `ProjectPackages` | `Root` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 30 | `report` | Export new snapshot | History & Data | `HistoryComparisonWorkspace` | `Report` | `Folder` | CLI-AutomationOnly | `ReadOnly` | Read-only observation; no system mutations. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 31 | `compare` | Compare snapshots | History & Data | `HistoryComparisonWorkspace` | `Compare` | `Pair` | Desktop+CLI | `HistoricalReadOnly` | Read-only SQLite/snapshot view; requires fresh live collection before acting. | Session evidence + ShareSafe export | Preserved & Enhanced |
| 32 | `package` | Engine verification | Settings & Engine | `GovernedActionAndSettings` | `Package` | `None` | Desktop+CLI | `ReadOnly` | Read-only observation; no system mutations. | Session evidence + ShareSafe export | Preserved & Enhanced |
| 33 | `management` | Legacy management catalog | Settings & Engine | `DiagnosticWorkbench` | `Management` | `None` | Desktop+CLI | `CatalogOnly` | Catalog-only reference; no direct OS modifications. | Session evidence + ShareSafe export | Preserved & Enhanced |
| 34 | `startup-items` | Startup entries | Management & Cleanup | `ManagementConsole` | `Startup` | `None` | Desktop+CLI | `GovernedWrite` | Read-only by default; governed preview + explicit approval + fresh target verification required. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 35 | `scheduled-tasks` | Scheduled tasks | Management & Cleanup | `ManagementConsole` | `Tasks` | `None` | Desktop+CLI | `GovernedWrite` | Read-only by default; governed preview + explicit approval + fresh target verification required. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 36 | `windows-services` | Windows services | Management & Cleanup | `ManagementConsole` | `Services` | `None` | Desktop+CLI | `ElevatedGovernedWrite` | Read-only for standard users; Admin + standalone Local Service + preview/approval required. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 37 | `cleanup-review` | Cleanup review | Management & Cleanup | `ManagementConsole` | `CleanupReview` | `Root` | Desktop+CLI | `GovernedWrite` | Read-only by default; governed preview + explicit approval + fresh target verification required. | Session-only / restricted export | Preserved & Enhanced |
| 38 | `temporary-files` | Temporary files | Management & Cleanup | `ManagementConsole` | `TemporaryFiles` | `None` | Desktop+CLI | `GovernedWrite` | Read-only by default; governed preview + explicit approval + fresh target verification required. | Session-only / restricted export | Preserved & Enhanced |
| 39 | `windows-settings` | Windows customization | Management & Cleanup | `ManagementConsole` | `SettingsWin` | `None` | Desktop+CLI | `GovernedWrite` | Read-only by default; governed preview + explicit approval + fresh target verification required. | Shared SQLite history + ShareSafe export | Preserved & Enhanced |
| 40 | `maintenance` | Maintenance and repair | Management & Cleanup | `ManagementConsole` | `Maintenance` | `None` | Desktop+CLI | `GovernedWrite` | Read-only by default; governed preview + explicit approval + fresh target verification required. | Session evidence + ShareSafe export | Preserved & Enhanced |
| 41 | `action-preview` | Action preview | Audit & Recovery | `GovernedActionAndSettings` | `ActionPreview` | `ActionPair` | Desktop+CLI | `PreviewOnly` | Preview-only (Step 1 of 2); creates expiring target-bound plan without modifying OS. | Session-only / restricted export | Preserved & Enhanced |
| 42 | `action-apply` | Apply a reviewed action | Audit & Recovery | `GovernedActionAndSettings` | `ActionApply` | `ActionPair` | Desktop+CLI | `GovernedWrite` | Step 2 of 2; single-use 5-min expiring plan, exact approval phrase, fresh target hash, hash-chained audit, DPAPI recovery. | Session-only / restricted export | Preserved & Enhanced |
| 43 | `action-history` | Action history and recovery | Audit & Recovery | `GovernedActionAndSettings` | `ActionHistory` | `None` | Desktop+CLI | `GovernedWrite` | Read-only by default; governed preview + explicit approval + fresh target verification required. | Session evidence + ShareSafe export | Preserved & Enhanced |

