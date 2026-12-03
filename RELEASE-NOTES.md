# WinCare 4.2.0-rc.4 local release candidate

Review start, stop, restart and startup mode changes for eligible standalone Local Service registrations. Use an explicitly elevated WinCare session to approve individual service actions. The standard session keeps service actions in review mode. Dependencies and protected services are refused.

Remove eligible current-user AppX registrations and use their original trusted source for reinstallation. Cleanup review supports direct TypeScript incremental compiler caches alongside the existing pytest and Python cache formats. Windows customization adds reversible hidden-file visibility and taskbar alignment. Maintenance can flush the DNS cache through the pinned LSDR engine after explicit approval.

Operational scope applies to the tested Windows workstation. [Management coverage and recovery](Docs/Management-Coverage.md).

## WinCare 4.2.0-rc.3

Review and disable a current-user Run registration, then restore its exact original value and type from action history. Enable or disable one eligible current-user scheduled task and recover its earlier enabled state while its definition is unchanged. A separate approval also supports termination of one eligible graphical application.

The applications view supports removal of eligible unmanaged current-user MSI products. Windows customization supports changing and recovering the current-user file-extension preference. Temporary files supports permanent removal of one approved aged current-user temporary file through the pinned LSDR engine in an isolated staging folder.

The candidate is scoped to the tested workstation and targets. Services and additional customization remain subject to their specific qualification and authorization. [Management coverage and recovery](Docs/Management-Coverage.md).

## WinCare 4.2.0-rc.2

Request graceful closure of an eligible application from the shared process inventory. Close requests target one current-user graphical application in the current session and report whether that exact process exited. Forced termination remains preview-only.

Cleanup review includes tagged pytest caches and CPython bytecode with matching source. Confirm reversible quarantine and recovery with a button. An explicit phrase authorizes permanent removal of a single verified custody file on local NTFS. WinCare verifies removal and reports the file's measured allocation before removal. The allocation does not measure the change in volume-wide free space. [Management coverage and recovery](Docs/Management-Coverage.md).

## WinCare 4.2.0-rc.1

The unified desktop adds inspection and governed previews for startup, scheduled tasks, services, installed applications, Explorer preferences and LSDR maintenance. The qualified execution scope is one-file pytest cache quarantine and restoration under an explicitly selected local project. The pinned LSDR 0.2.0-rc.7 engine is unchanged. [Management coverage and recovery](Docs/Management-Coverage.md).

## WinCare 4.1.0-rc.4

The desktop adds health profiles, symptom and Custom module selection, stored diagnostic runs, named baselines and comparisons. Inspector views expose scoped discovery, search, configurable history, process watch, connection investigation and saved report opening. Users can filter and inspect evidence or export the displayed response directly. The pinned LSDR 0.2.0-rc.7 engine corrects persisted comparison under Windows PowerShell 5.1. See [desktop coverage](Docs/Unified-UI-Coverage.md).

## WinCare 4.1.0-rc.3

RC3 makes the Standard profile the default and retains the optional Signed profile. Both profiles pin and verify their matching LSDR 0.2.0-rc.6 package. The signed profile enforces Authenticode and does not fall back to the standard engine. The host Windows PowerShell policy controls whether scripts can run.

The shell and LSDR continue to support read-only investigation. The management catalog is informational. Partial evidence coverage, partial PowerShell 7 AllSigned support in Inspector, unavailable live per-process network byte totals and the existing remediation restrictions remain.
