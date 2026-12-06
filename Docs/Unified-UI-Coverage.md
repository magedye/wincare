# WinCare unified desktop coverage

> **WinCare v2 consolidation note**: WinCare `2.0.0-rc.2` consolidates the capabilities documented below with the internal LSDR engine under `Engine/LSDR/` in `magedye/wincare`. Historical baseline references (`4.3.0-rc.1`, `4.2.0-rc.4`, `4.1.0-rc.4`) are preserved below as historical lineage records.

Historical pre-consolidation baseline: WinCare `4.3.0-rc.1` pinned LSDR `0.3.0-rc.1` (`e12643acc83241621b3637502be89194c2821572`). Prior published baseline WinCare `4.2.0-rc.4` (`8e34e33a65b7cced706643eeeaac47ba73a1c3d9`) pinned LSDR `0.2.0-rc.7` (`adfa5c0f7b7440511748f79eca62dc98f19c9765`).

## New in 4.3.0-rc.1

| Capability | 4.3.0-rc.1 graphical & automation coverage | Limits & safeguards |
| --- | --- | --- |
| **Dashboard** (`dashboard`) | Displays verified engine status, active preferences, shared SQLite database summary, and recent historical runs. | Read-only overview; does not auto-run heavy diagnostics on launch. |
| **Favorites & Saved Presets** (`favorites`) | Top-level pinned navigation group, pin/unpin/reorder controls, and saved filter/kind view presets. | Navigation-only: opening a favorite never automatically triggers heavy collection or system changes. |
| **History & Data Management** (`history-data`) | Full workflow over shared `%LOCALAPPDATA%\LSDR\History\lsdr-history.db` (list, filter, search, open, pin/unpin, archive, annotate, save baseline, compare, delete, integrity check, online backup/restore, legacy JSON/JSONL import, protected retention). | Historical views are explicitly labeled read-only and never expose live mutation actions directly; restore never overwrites native audit or DPAPI recovery custody. |
| **Settings Center** (`settings`) | 11 validated preference categories with live Light/Dark/System theme, font size, density, startup page, retention, section reset, restore defaults, and JSON import/export. | Strictly separated from trusted policies, feature catalogs, credentials, and action approvals; mandatory secret redaction cannot be disabled. |
| **Cross-Month Action History & Recovery** (`action-history`) | Discovers all eligible active recovery records across historical audit periods and segmented audit logs (`audit-YYYY-MM.partNNN.jsonl`). | Fail-closed hash-chain verification; never silently resets damaged chains to `GENESIS`. |

---

## Baseline Coverage Matrix (LSDR & Original WinCare)

Baseline WinCare 4.1.0-rc.3 (`1fc405313f1145bd769a4fc18e091c596051f6d4`). Local candidate WinCare 4.1.0-rc.4 pins local LSDR 0.2.0-rc.7 (`adfa5c0f7b7440511748f79eca62dc98f19c9765`). The engine delta fixes persisted array comparison on Windows PowerShell 5.1. The inventory covers the LSDR CLI and Inspector and the original WinCare functionality documented in the owner source, including capabilities omitted from the RC3 package.

## LSDR

| Capability | RC3 graphical coverage | RC4 graphical workflow and limits |
| --- | --- | --- |
| Doctor, runtime and telemetry readiness, effective execution policy, package/signature proof | Inspector readiness and package proof. Core checks absent. | **Readiness** for source and policy coverage. **Diagnostic catalog** for core platform, elevation and data checks. **Engine verification** for the pinned distribution. |
| Trusted module inventory and guided selection | Missing. | **Diagnostic catalog** lists 12 diagnostics, 10 scenarios and 7 informational remediations. Select one or more diagnostic rows using Ctrl or Shift and choose **Use selection**. |
| Core Quick, Standard, Full, Custom and symptom scans, C001–C010, warnings and evidence | RC3 System health was a short Windows summary. Inspector scan was a different discovery view. | **Health diagnostics** and **Diagnose a symptom** use the existing LSDR orchestrator, contract validation, correlation and child-process runner. Results include module outcomes, findings, metrics and recommendation guidance. |
| Snapshot, CPU, memory, disk, process/service, DNS, ports, update, event/crash, driver/PnP and security posture checks | Several had no corresponding graphical diagnostics. | All eleven checks are available through profiles or explicit Custom module selection. Runtime Inspector is the twelfth trusted diagnostic and powers the dedicated investigation views. |
| Inspector live dashboard, discovery, procedures for startup, services, tasks, endpoints, DNS/DoH, application families and process ancestry | Flat inventory. Some relationships and context were not displayed. | **Processes and startup** includes the overview and relationship evidence and offers all-source or focused collection. Filter by evidence kind and text, then select a row for its evidence. |
| Search, scoped project attribution, terminals and project-to-port relationships | Search was missing. Projects and terminals had partial workflows. | **Search system evidence**, **Projects and runtimes** and **History and terminals**. Project roots are optional and the desktop picker takes one local root per request. |
| Historical logs, repeated executions, service restart request evidence and missing coverage | History always requested the last 30 minutes. Repetitions, context and scope were not fully surfaced. | **History and terminals** chooses a built-in or explicit UTC interval, event limit and optional PowerShell log collection. Evidence includes source limitations, ancestry, repetitions and service restart context. |
| CPU and memory investigations | Fixed interval. | **Resources** samples for 1–30 seconds, with process rows and sample coverage. Broader CPU and RAM diagnostics remain accessible in **Health diagnostics** and symptom scans. The standalone favorites menu and its resource-specific switches are CLI conveniences. |
| Passive network, destination/context, port lookup, PID/owner/service/ancestry and available-port range | Network and local port were exposed. Endpoint filter configurations and range observation were missing. | **Network**, **Port lookup** and **Connection investigation**. The latter supports protocol/state, local or remote port, PID and optional port range. A range result is a local observation and makes no reservation. |
| On-demand future process watch | Missing. | **Watch process starts** for 1–30 seconds. The process trace is bounded and depends on the host's telemetry privileges. |
| Exact current record and local script inspection | Manual record ID only. | Select a current inventory/search/port/project row to inspect the exact live identity, or choose **Inspect a local script**. Historical rows retain the original evidence for review. Script output omits source and decoded text. |
| Offline SRUM report, aggregate traffic and provenance | CSV path and default time basis only. | **SRUM import** offers time basis and an optional UTC range. Rows show totals and provenance for the supplied CSV. Acquisition from the live SRUM database remains outside the product scope. |
| Stored Inspector output, compare and reporting | Compare required two files. The export route collected a new snapshot. | Export the displayed Inspector observation as HTML/JSON/CSV, open saved Inspector JSON and compare scopes through **Compare snapshots**. Import validates format and redacts content. File provenance and trust are the operator's responsibility. |
| Core run history, named baseline, run/baseline comparison and reports | Missing. | **Diagnostic run history** opens the exact selected run, saves named references and supplies before/after inputs. Compare requires matching host, profile, scenario, modules and configuration. Reports use the existing LSDR formatters (JSON/HTML/Text). Evidence written by WinCare lives under `%LOCALAPPDATA%\WinCare\LSDR`. |
| Audit, favorites, self-test, maintenance, online probe and action center | Standalone or outside the WinCare surface. | Core scans and baseline saves write engine audit entries. Developer self-test, standalone console favorites, retention maintenance, active outbound TCP probe and remediation execution or previews are outside the current desktop scope. |
| Live per-process network bytes, VSS, external collectors and automatic remediation | Unavailable or restricted. | Excluded. Existing qualified passive observations continue to show coverage gaps. |

## Original WinCare

| Capability | RC3 graphical coverage | RC4 graphical workflow or qualification boundary |
| --- | --- | --- |
| Installed software inventory, Win32 and AppX | Operational. Some overlap with Inspector provider. | **Installed applications** is the primary package list. The Inspector’s optional Applications source supplies observation context for investigations. AppX coverage is limited to the current user. |
| System, hardware, resource health and hibernation status | System/volume overview and fixed resource sampling. Hibernation mentioned in catalog only. | **System health**, **Resources** and **Health diagnostics**. Hibernation is a configured status observation. Actual hibernation transition and Fast Startup behavior require separate qualification. |
| Storage, developer caches, test artifacts and cleanup candidate measurement | Bounded workspace inventory. | **Storage and workspace** shows the measured scope, exclusions, bounded collection and review candidates. This does not estimate safe whole-drive reclaimable space. |
| Projects, runtime attribution and package inventory | Runtime attribution only. | **Projects and runtimes** plus **Project packages** for selected Node/Python manifests. No dependency resolution, package commands or recursive source ingestion. |
| Before/after reports | Inspector file comparison only. | Inspector comparable snapshots and LSDR stored diagnostics have dedicated comparison controls. Native workspace/app/package views export JSON for local review. |
| App removal, bulk debloat, WinGet, Edge removal, optional Windows features | Catalog only or unavailable. | Separate operational qualification by package, target user, elevation, postcheck and rollback. |
| Privacy, telemetry, AI, Explorer/taskbar/start-menu and registry customizations, presets, config import and deployment/Sysprep | Catalog only or unavailable. | Separate operational qualification for the proposed subset and supported Windows builds. Require verified captures, exact targets and recovery evidence. |
| Controlled file/Update cache cleanup and reviewed deletion | Candidates visible. Actions unavailable. | Separate disposable Windows VM qualification for scope, locks, protected/reparse paths, accurate recovery evidence and explicit authorization. |
| Hibernation transition, registry restore/system restore, encrypted credential vault backup/verify/restore | Unavailable. | Separate operational and data handling decisions. Vault activation depends on approval for the exact credential sources, access, custody and recovery. |

All evidence views share one WPF navigation and request lifecycle. Each operation is explicitly started and can be cancelled while in flight. Files and folders are chosen locally. Reports may contain sensitive host, user, path or network metadata. Temporary unavailability and incomplete provider coverage remain visible.
