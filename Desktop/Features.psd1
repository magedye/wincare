@{
    Version = '2.0.0-rc.1'
    Items = @(
        @{ Id='dashboard'; Name='Dashboard'; Route='Dashboard'; Input='None'; Seconds=30; Description='Overview of stored health diagnostics, recent historical runs, engine status, and quick navigation.' }
        @{ Id='favorites'; Name='Favorites'; Route='Favorites'; Input='None'; Seconds=20; Description='Quick access to pinned WinCare features and saved view presets without automatically collecting data.' }
        @{ Id='history-data'; Name='History & data'; Route='HistoryData'; Input='HistoryQuery'; Seconds=45; Description='Browse, search, compare, tag, pin, archive, import, back up, restore, and maintain shared SQLite history.' }
        @{ Id='settings'; Name='Settings'; Route='Settings'; Input='SettingsAction'; Seconds=20; Description='Configure WinCare appearance, navigation, display, diagnostics, reports, performance, favorites, storage, and security.' }
        @{ Id='readiness'; Name='Readiness'; Route='Readiness'; Input='None'; Seconds=45; Description='Check permissions and evidence sources.' }
        @{ Id='system'; Name='System health'; Route='System'; Input='None'; Seconds=20; Description='Review Windows uptime, available physical memory and local disk capacity.' }
        @{ Id='diagnostics'; Name='Health diagnostics'; Route='Diagnostics'; Input='OptionalModules'; Seconds=900; Description='Run a Windows health profile. For Custom, select modules in Diagnostic catalog or enter their IDs.' }
        @{ Id='scenario'; Name='Diagnose a symptom'; Route='Scenario'; Input='Scenario'; Seconds=600; Description='Run the diagnostic scope assigned to a symptom. Select a symptom in Diagnostic catalog or enter its ID.' }
        @{ Id='diagnostic-catalog'; Name='Diagnostic catalog'; Route='DiagnosticCatalog'; Input='None'; Seconds=45; Description='Browse trusted modules and symptom scenarios. Select diagnostic modules or a scenario and choose Use selection.' }
        @{ Id='runs'; Name='Diagnostic run history'; Route='Runs'; Input='None'; Seconds=45; Description='Review the latest 50 health diagnostics and saved baselines. Open a run, save it as a baseline, or select comparison inputs.' }
        @{ Id='run'; Name='Saved diagnostic run'; Route='Run'; Input='Run'; Seconds=45; Description='Open a health diagnostic by its run ID, or open a selection from Diagnostic run history.' }
        @{ Id='baseline'; Name='Save diagnostic baseline'; Route='Baseline'; Input='Baseline'; Seconds=45; Description='Save an existing diagnostic as a named reference for comparison.' }
        @{ Id='compare-runs'; Name='Compare diagnostic runs'; Route='CompareRuns'; Input='RunPair'; Seconds=60; Description='Compare a run or baseline with a later run of the same diagnostic scope.' }
        @{ Id='resources'; Name='Resources'; Route='Resources'; Input='None'; Seconds=75; Description='Measure CPU and memory over a selected sampling window.' }
        @{ Id='inventory'; Name='Processes and startup'; Route='Scan'; Input='None'; Seconds=180; Description='Collect processes, application families, startup entries, services, scheduled tasks and related evidence.' }
        @{ Id='search'; Name='Search system evidence'; Route='Search'; Input='Query'; Seconds=180; Description='Search across discovery providers, including paths and sanitized evidence.' }
        @{ Id='history'; Name='History and terminals'; Route='History'; Input='None'; Seconds=210; Description='Investigate terminal and process activity within a selected window using the available logs.' }
        @{ Id='watch'; Name='Watch process starts'; Route='Watch'; Input='None'; Seconds=70; Description='Observe future process starts for a bounded interval. Observation ends automatically.' }
        @{ Id='projects'; Name='Projects and runtimes'; Route='Projects'; Input='OptionalRoot'; Seconds=180; Description='Review evidence-based project attribution and associated ports.' }
        @{ Id='network'; Name='Network'; Route='Network'; Input='None'; Seconds=140; Description='Inspect interfaces, routes, connections and DNS. Live per-process byte totals are unavailable.' }
        @{ Id='port'; Name='Port lookup'; Route='Port'; Input='Port'; Seconds=140; Description='Look up connections and owners for a local TCP or UDP port.' }
        @{ Id='connections'; Name='Connection investigation'; Route='Connections'; Input='None'; Seconds=90; Description='Filter Windows endpoints or check a port range. An unused port is an observation and is never reserved.' }
        @{ Id='record'; Name='Current record inspection'; Route='Inspect'; Input='Record'; Seconds=100; Description='Recheck an exact current record and display sanitized command inspection. Use Selected evidence to review the original observation.' }
        @{ Id='script-inspection'; Name='Inspect a local script'; Route='Inspect'; Input='Script'; Seconds=60; Description='Review inspection metadata for a selected text script. WinCare never executes or displays its contents.' }
        @{ Id='open-snapshot'; Name='Open Inspector report'; Route='OpenSnapshot'; Input='Json'; Seconds=60; Description='Open a saved Inspector JSON report, preserving its original view, scope and observation time.' }
        @{ Id='srum'; Name='SRUM import'; Route='Srum'; Input='Csv'; Seconds=60; Description='Review usage supplied by a local, previously exported SRUM CSV.' }
        @{ Id='applications'; Name='Installed applications'; Route='Applications'; Input='None'; Seconds=45; Description='Inspect installed applications and review removal of eligible current-user MSI and AppX registrations.' }
        @{ Id='workspace'; Name='Storage and workspace'; Route='Workspace'; Input='Root'; Seconds=25; Description='Inspect a selected workspace for storage, developer caches and review candidates.' }
        @{ Id='project-packages'; Name='Project packages'; Route='ProjectPackages'; Input='Root'; Seconds=25; Description='Read declared Node and Python dependencies from supported manifests in a selected project root.' }
        @{ Id='report'; Name='Export new snapshot'; Route='Report'; Input='Folder'; Seconds=180; AutomationOnly=$true; Description='Collect a snapshot and save local HTML, JSON and CSV reports to the selected folder.' }
        @{ Id='compare'; Name='Compare snapshots'; Route='Compare'; Input='Pair'; Seconds=240; Description='Compare two comparable JSON snapshots up to 16 MiB each. Large reports may take several minutes.' }
        @{ Id='package'; Name='Engine verification'; Route='Package'; Input='None'; Seconds=45; Description='Verify the pinned LSDR engine and its distribution profile.' }
        @{ Id='management'; Name='Legacy management catalog'; Route='Management'; Input='None'; Seconds=15; Description='Review legacy customization and application management capabilities and their availability.' }
        @{ Id='startup-items'; Name='Startup entries'; Route='Startup'; Input='None'; Seconds=30; Description='Review, disable and restore eligible current-user Run registrations.' }
        @{ Id='scheduled-tasks'; Name='Scheduled tasks'; Route='Tasks'; Input='None'; Seconds=40; Description='Review task identity and triggers, then enable or disable an eligible current-user task.' }
        @{ Id='windows-services'; Name='Windows services'; Route='Services'; Input='None'; Seconds=35; Description='Review startup mode and running state. Eligible standalone services can be changed from an explicitly elevated session.' }
        @{ Id='cleanup-review'; Name='Cleanup review'; Route='CleanupReview'; Input='Root'; Seconds=30; Description='Find generated pytest, Python bytecode and TypeScript caches. Review exact files for quarantine, recovery or permanent removal.' }
        @{ Id='temporary-files'; Name='Temporary files'; Route='TemporaryFiles'; Input='None'; Seconds=30; Description='Review individual .tmp files in the local user Temp folder after 48 hours. Permanent cleanup uses the verified LSDR engine.' }
        @{ Id='windows-settings'; Name='Windows customization'; Route='SettingsWin'; Input='None'; Seconds=20; Description='Review and change file extension visibility, hidden file visibility and taskbar alignment.' }
        @{ Id='maintenance'; Name='Maintenance and repair'; Route='Maintenance'; Input='None'; Seconds=40; Description='Review available LSDR remediation previews, permissions and recovery limitations.' }
        @{ Id='action-preview'; Name='Action preview'; Route='ActionPreview'; Input='ActionPair'; Seconds=45; Description='Review an exact target and the expected outcome. Only qualified actions can advance to approval.' }
        @{ Id='action-apply'; Name='Apply a reviewed action'; Route='ActionApply'; Input='ActionPair'; Seconds=60; Description='Confirm the reviewed action or enter its exact approval phrase when requested. A review can be used once within five minutes.' }
        @{ Id='action-history'; Name='Action history and recovery'; Route='ActionHistory'; Input='None'; Seconds=40; Description='Review the cross-month audit chain, verified results and active recovery records.' }
    )
    Settings = @{
        HistoryData = @(
            @{Key='Operation';Label='Action';Default='List';Choices=@('List','Open','Compare','Pin','Unpin','Archive','Unarchive','Annotate','Baseline','Delete','Integrity','Backup','Restore','ImportLegacy','Retention')},
            @{Key='RecordKind';Label='Kind';Default='All';Choices=@('All','DiagnosticScan','Inspector.Scan','Inspector.Network','Inspector.Projects','Inspector.History','Inspector.Resources','SrumImport','WinCare.system','WinCare.applications','WinCare.workspace')},
            @{Key='PinnedOnly';Label='Pinned only';Default='No';Choices=@('No','Yes')},
            @{Key='IncludeArchived';Label='Show archived';Default='No';Choices=@('No','Yes')},
            @{Key='Query';Label='Search history';Default=''},
            @{Key='DisplayName';Label='Display name';Default=''},
            @{Key='Notes';Label='Notes';Default=''},
            @{Key='Tags';Label='Tags (comma)';Default=''}
        )
        Diagnostics = @(@{Key='Profile';Label='Health profile';Default='Quick';Choices=@('Quick','Standard','Full','Custom')})
        Scan = @(@{Key='Profile';Label='Discovery profile';Default='Quick';Choices=@('Quick','Standard','Full')},
            @{Key='Source';Label='Discovery source';Default='All sources';Choices=@('All sources','Processes','Startup','ScheduledTasks','Services','Applications','TCP','UDP','DNS','DoH')})
        Resources = @(@{Key='Seconds';Label='Sample seconds';Default='2';Minimum=1;Maximum=30})
        Connections = @(@{Key='protocol';Label='Protocol';Default='Both';Choices=@('Both','TCP','UDP')},
            @{Key='connectionScope';Label='Connection state';Default='Listening';Choices=@('Listening','Established','All')},
            @{Key='localPort';Label='Local port';Default='';Minimum=1;Maximum=65535},
            @{Key='remotePort';Label='Remote port';Default='';Minimum=1;Maximum=65535},
            @{Key='owningProcessId';Label='Owning PID';Default='';Minimum=0;Maximum=2147483647},
            @{Key='rangeStart';Label='Free-port range start';Default='';Minimum=1;Maximum=65535},
            @{Key='rangeEnd';Label='Free-port range end';Default='';Minimum=1;Maximum=65535})
        Watch = @(@{Key='Seconds';Label='Watch seconds';Default='10';Minimum=1;Maximum=30})
        History = @(@{Key='Window';Label='Evidence window';Default='Last30Minutes';Choices=@('Last5Minutes','Last30Minutes','LastHour','Last24Hours','Last7Days','Boot','Logon','Custom')},
            @{Key='MaxEvents';Label='Maximum events';Default='2000';Minimum=100;Maximum=10000},
            @{Key='StartUtc';Label='Start UTC (custom)';Default='';Utc=$true},@{Key='EndUtc';Label='End UTC (custom)';Default='';Utc=$true},
            @{Key='IncludePowerShell';Label='Include PowerShell events';Default='No';Choices=@('No','Yes')})
        Srum = @(@{Key='SrumTimeBasis';Label='CSV time basis';Default='Unspecified';Choices=@('Unspecified','UTC')},
            @{Key='StartUtc';Label='From UTC (optional)';Default='';Utc=$true},@{Key='EndUtc';Label='To UTC (optional)';Default='';Utc=$true})
    }
}
