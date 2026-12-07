@{
    PresentationFamilies = @{
        OverviewSurface = @{
            DisplayName       = 'Overview & Quick Launch'
            Description       = 'Home overview, guided workflow launch, and navigation-only favorites.'
            DefaultComponents = @('SummaryCards','VisualMeters','FilterToolbar','ResultsGrid','EvidenceInspector')
            InspectorTabs     = @('Summary','Provenance','RawJson')
        }
        DiagnosticWorkbench = @{
            DisplayName       = 'Diagnostic Workbench'
            Description       = 'Readiness, health profiles, symptom diagnosis, and capability catalogs with findings & coverage analysis.'
            DefaultComponents = @('SummaryCards','VisualMeters','GuidanceBanner','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            InspectorTabs     = @('Summary','Provenance','RawJson')
        }
        TelemetryMonitor = @{
            DisplayName       = 'Telemetry Monitor'
            Description       = 'Real-evidence hardware, capacity, and resource sampling with live measurement meters.'
            DefaultComponents = @('SummaryCards','VisualMeters','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            InspectorTabs     = @('Summary','Provenance','RawJson')
        }
        InvestigationExplorer = @{
            DisplayName       = 'Investigation Explorer'
            Description       = 'Process, startup, timeline, project, network, port, script, and SRUM deep investigation with adaptive inspector.'
            DefaultComponents = @('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            InspectorTabs     = @('Summary','Provenance','RawJson')
        }
        ManagementConsole = @{
            DisplayName       = 'Governed Management Console'
            Description       = 'Target inventories, safe cleanup review, customization, and maintenance with proactive safety banners and preview gates.'
            DefaultComponents = @('SummaryCards','GuidanceBanner','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector')
            InspectorTabs     = @('Summary','Provenance','RawJson')
        }
        HistoryComparisonWorkspace = @{
            DisplayName       = 'History & Comparison Workspace'
            Description       = 'Shared SQLite historical records, saved diagnostic runs, baselines, and before/after comparison.'
            DefaultComponents = @('SummaryCards','HistoricalBanner','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            InspectorTabs     = @('Summary','Provenance','RawJson')
        }
        GovernedActionAndSettings = @{
            DisplayName       = 'Governed Action, Audit & Settings'
            Description       = 'Two-step action preview/approval, cross-month audit/recovery, engine verification, and Settings Center.'
            DefaultComponents = @('SummaryCards','GuidanceBanner','FilterToolbar','ResultsGrid','EvidenceInspector')
            InspectorTabs     = @('Summary','Provenance','RawJson')
        }
    }
    Components = @(
        'SummaryCards','GuidedWorkflowBar','VisualMeters','GuidanceBanner','HistoricalBanner',
        'ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel',
        'SettingsEditor','HistoryToolbar','FavoritesToolbar'
    )
    Actions = @(
        'Collect','Export','UseSelection','OpenRun','SaveBaseline','ComparePair',
        'InspectCurrent','InvestigateContext','PreviewAction','PreviewTerminate',
        'PreviewPurge','PrepareApproval','HistoryOps','FavoriteOps','SettingsOps','None'
    )
    SupportedRoutes = @(
        'Dashboard','Favorites','HistoryData','Settings','Readiness','System','Diagnostics','Scenario',
        'DiagnosticCatalog','Runs','Run','Baseline','CompareRuns','Resources','Scan','Search','History',
        'Watch','Projects','Network','Apni','Port','Connections','Inspect','OpenSnapshot','Srum','Applications',
        'Workspace','ProjectPackages','Report','Compare','Package','Management','Startup','Tasks',
        'Services','CleanupReview','TemporaryFiles','SettingsWin','Maintenance','ActionPreview',
        'ActionApply','ActionHistory'
    )
    Items = @(
        @{
            Id='dashboard'; Name='Dashboard'; Group='Home'; Family='OverviewSurface'; Route='Dashboard'; Input='None'; Seconds=30
            PrimaryActionLabel='Refresh overview'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$false; ColumnTemplate='Overview'
            Components=@('SummaryCards','GuidedWorkflowBar','VisualMeters','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Overview of stored health diagnostics, recent historical runs, engine status, and quick navigation.'
        }
        @{
            Id='favorites'; Name='Favorites'; Group='Home'; Family='OverviewSurface'; Route='Favorites'; Input='None'; Seconds=20
            PrimaryActionLabel='Refresh favorites'; SafetyClass='ReadOnly'; SupportsExport=$false; SupportsHistory=$false; ColumnTemplate='FavoritesList'
            Components=@('SummaryCards','FavoritesToolbar','FilterToolbar','ResultsGrid','EvidenceInspector')
            Actions=@('Collect','FavoriteOps')
            Description='Quick access to pinned WinCare features and saved view presets without automatically collecting data.'
        }
        @{
            Id='history-data'; Name='History & data'; Group='History & Data'; Family='HistoryComparisonWorkspace'; Route='HistoryData'; Input='HistoryQuery'; Seconds=45
            PrimaryActionLabel='Load / Run'; SafetyClass='HistoricalReadOnly'; SupportsExport=$true; SupportsHistory=$false; ColumnTemplate='HistoryRuns'
            Components=@('SummaryCards','HistoricalBanner','HistoryToolbar','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','HistoryOps','ComparePair')
            Description='Browse, search, compare, tag, pin, archive, import, back up, restore, and maintain shared SQLite history.'
        }
        @{
            Id='settings'; Name='Settings'; Group='Settings & Engine'; Family='GovernedActionAndSettings'; Route='Settings'; Input='SettingsAction'; Seconds=20
            PrimaryActionLabel='Refresh preferences'; SafetyClass='LocalPreferences'; SupportsExport=$false; SupportsHistory=$false; ColumnTemplate='SettingsMatrix'
            Components=@('SummaryCards','SettingsEditor','FilterToolbar','ResultsGrid','EvidenceInspector')
            Actions=@('Collect','SettingsOps')
            Description='Configure WinCare appearance, navigation, display, diagnostics, reports, performance, favorites, storage, and security.'
        }
        @{
            Id='readiness'; Name='Readiness'; Group='Health & Diagnostics'; Family='DiagnosticWorkbench'; Route='Readiness'; Input='None'; Seconds=45
            PrimaryActionLabel='Check readiness'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='DiagnosticsAndFindings'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','InvestigateContext')
            Description='Check permissions and evidence sources.'
        }
        @{
            Id='system'; Name='System health'; Group='Health & Diagnostics'; Family='TelemetryMonitor'; Route='System'; Input='None'; Seconds=20
            PrimaryActionLabel='Check system'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='ResourceTelemetry'
            Components=@('SummaryCards','VisualMeters','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Review Windows uptime, available physical memory and local disk capacity.'
        }
        @{
            Id='diagnostics'; Name='Health diagnostics'; Group='Health & Diagnostics'; Family='DiagnosticWorkbench'; Route='Diagnostics'; Input='OptionalModules'; Seconds=900
            PrimaryActionLabel='Run diagnostics'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='DiagnosticsAndFindings'
            Components=@('SummaryCards','VisualMeters','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','InvestigateContext')
            Description='Run a Windows health profile. For Custom, select modules in Diagnostic catalog or enter their IDs.'
        }
        @{
            Id='scenario'; Name='Diagnose a symptom'; Group='Health & Diagnostics'; Family='DiagnosticWorkbench'; Route='Scenario'; Input='Scenario'; Seconds=600
            PrimaryActionLabel='Run symptom scan'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='DiagnosticsAndFindings'
            Components=@('SummaryCards','VisualMeters','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','InvestigateContext')
            Description='Run the diagnostic scope assigned to a symptom. Select a symptom in Diagnostic catalog or enter its ID.'
        }
        @{
            Id='diagnostic-catalog'; Name='Diagnostic catalog'; Group='Health & Diagnostics'; Family='DiagnosticWorkbench'; Route='DiagnosticCatalog'; Input='None'; Seconds=45
            PrimaryActionLabel='Load catalog'; SafetyClass='CatalogOnly'; SupportsExport=$true; SupportsHistory=$false; ColumnTemplate='CatalogCapabilities'
            Components=@('SummaryCards','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','UseSelection')
            Description='Browse trusted modules and symptom scenarios. Select diagnostic modules or a scenario and choose Use selection.'
        }
        @{
            Id='runs'; Name='Diagnostic run history'; Group='History & Data'; Family='HistoryComparisonWorkspace'; Route='Runs'; Input='None'; Seconds=45
            PrimaryActionLabel='Load runs'; SafetyClass='HistoricalReadOnly'; SupportsExport=$true; SupportsHistory=$false; ColumnTemplate='HistoryRuns'
            Components=@('SummaryCards','HistoricalBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','OpenRun','SaveBaseline','ComparePair')
            Description='Review the latest 50 health diagnostics and saved baselines. Open a run, save it as a baseline, or select comparison inputs.'
        }
        @{
            Id='run'; Name='Saved diagnostic run'; Group='History & Data'; Family='HistoryComparisonWorkspace'; Route='Run'; Input='Run'; Seconds=45
            PrimaryActionLabel='Open saved run'; SafetyClass='HistoricalReadOnly'; SupportsExport=$true; SupportsHistory=$false; ColumnTemplate='HistoryRuns'
            Components=@('SummaryCards','VisualMeters','HistoricalBanner','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','InvestigateContext')
            Description='Open a health diagnostic by its run ID, or open a selection from Diagnostic run history.'
        }
        @{
            Id='baseline'; Name='Save diagnostic baseline'; Group='History & Data'; Family='HistoryComparisonWorkspace'; Route='Baseline'; Input='Baseline'; Seconds=45
            PrimaryActionLabel='Save baseline'; SafetyClass='LocalPreferences'; SupportsExport=$true; SupportsHistory=$false; ColumnTemplate='HistoryRuns'
            Components=@('SummaryCards','HistoricalBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Save an existing diagnostic as a named reference for comparison.'
        }
        @{
            Id='compare-runs'; Name='Compare diagnostic runs'; Group='History & Data'; Family='HistoryComparisonWorkspace'; Route='CompareRuns'; Input='RunPair'; Seconds=60
            PrimaryActionLabel='Compare runs'; SafetyClass='HistoricalReadOnly'; SupportsExport=$true; SupportsHistory=$false; ColumnTemplate='Comparisons'
            Components=@('SummaryCards','HistoricalBanner','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','InvestigateContext')
            Description='Compare a run or baseline with a later run of the same diagnostic scope.'
        }
        @{
            Id='resources'; Name='Resources'; Group='Health & Diagnostics'; Family='TelemetryMonitor'; Route='Resources'; Input='None'; Seconds=75
            PrimaryActionLabel='Sample resources'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='ResourceTelemetry'
            Components=@('SummaryCards','VisualMeters','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Measure CPU and memory over a selected sampling window.'
        }
        @{
            Id='inventory'; Name='Processes and startup'; Group='Investigations'; Family='InvestigationExplorer'; Route='Scan'; Input='None'; Seconds=180
            PrimaryActionLabel='Collect inventory'; SafetyClass='GovernedWrite'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='ProcessesAndFamilies'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','InspectCurrent','PreviewAction','PreviewTerminate')
            Description='Collect processes, application families, startup entries, services, scheduled tasks and related evidence.'
        }
        @{
            Id='search'; Name='Search system evidence'; Group='Investigations'; Family='InvestigationExplorer'; Route='Search'; Input='Query'; Seconds=180
            PrimaryActionLabel='Search evidence'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='ProcessesAndFamilies'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','InspectCurrent')
            Description='Search across discovery providers, including paths and sanitized evidence.'
        }
        @{
            Id='history'; Name='History and terminals'; Group='Investigations'; Family='InvestigationExplorer'; Route='History'; Input='None'; Seconds=210
            PrimaryActionLabel='Collect timeline'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$false; ColumnTemplate='EventTimelines'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Investigate terminal and process activity within a selected window using the available logs.'
        }
        @{
            Id='watch'; Name='Watch process starts'; Group='Investigations'; Family='InvestigationExplorer'; Route='Watch'; Input='None'; Seconds=70
            PrimaryActionLabel='Start bounded watch'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='EventTimelines'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Observe future process starts for a bounded interval. Observation ends automatically.'
        }
        @{
            Id='projects'; Name='Projects and runtimes'; Group='Investigations'; Family='InvestigationExplorer'; Route='Projects'; Input='OptionalRoot'; Seconds=180
            PrimaryActionLabel='Inspect projects'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='ProjectsAndPackages'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','InspectCurrent')
            Description='Review evidence-based project attribution and associated ports.'
        }
        @{
            Id='network'; Name='Network'; Group='Network & Usage'; Family='InvestigationExplorer'; Route='Network'; Input='None'; Seconds=140
            PrimaryActionLabel='Inspect network'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='NetworkTopology'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Inspect interfaces, routes, connections and DNS. Live per-process byte totals are unavailable.'
        }
        @{
            Id='port'; Name='Port lookup'; Group='Network & Usage'; Family='InvestigationExplorer'; Route='Port'; Input='Port'; Seconds=140
            PrimaryActionLabel='Look up port'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='NetworkTopology'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','InspectCurrent')
            Description='Look up connections and owners for a local TCP or UDP port.'
        }
        @{
            Id='connections'; Name='Connection investigation'; Group='Network & Usage'; Family='InvestigationExplorer'; Route='Connections'; Input='None'; Seconds=90
            PrimaryActionLabel='Query connections'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='ConnectionEndpoints'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Filter Windows endpoints or check a port range. An unused port is an observation and is never reserved.'
        }
        @{
            Id='record'; Name='Current record inspection'; Group='Investigations'; Family='InvestigationExplorer'; Route='Inspect'; Input='Record'; Seconds=100
            PrimaryActionLabel='Recheck record'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='ProcessesAndFamilies'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Recheck an exact current record and display sanitized command inspection. Use Selected evidence to review the original observation.'
        }
        @{
            Id='script-inspection'; Name='Inspect a local script'; Group='Investigations'; Family='InvestigationExplorer'; Route='Inspect'; Input='Script'; Seconds=60
            PrimaryActionLabel='Inspect script metadata'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='ProcessesAndFamilies'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Review inspection metadata for a selected text script. WinCare never executes or displays its contents.'
        }
        @{
            Id='open-snapshot'; Name='Open Inspector report'; Group='History & Data'; Family='HistoryComparisonWorkspace'; Route='OpenSnapshot'; Input='Json'; Seconds=60
            PrimaryActionLabel='Open report'; SafetyClass='HistoricalReadOnly'; SupportsExport=$true; SupportsHistory=$false; ColumnTemplate='Comparisons'
            Components=@('SummaryCards','HistoricalBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Open a saved Inspector JSON report, preserving its original view, scope and observation time.'
        }
        @{
            Id='srum'; Name='SRUM import'; Group='Network & Usage'; Family='InvestigationExplorer'; Route='Srum'; Input='Csv'; Seconds=60
            PrimaryActionLabel='Import SRUM CSV'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='SrumUsage'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Review usage supplied by a local, previously exported SRUM CSV.'
        }
        @{
            Id='applications'; Name='Installed applications'; Group='Management & Cleanup'; Family='ManagementConsole'; Route='Applications'; Input='None'; Seconds=45
            PrimaryActionLabel='List applications'; SafetyClass='GovernedWrite'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='InstalledSoftware'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','PreviewAction')
            Description='Inspect installed applications and review removal of eligible current-user MSI and AppX registrations.'
        }
        @{
            Id='workspace'; Name='Storage and workspace'; Group='Management & Cleanup'; Family='ManagementConsole'; Route='Workspace'; Input='Root'; Seconds=25
            PrimaryActionLabel='Measure workspace'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='StorageAndCleanup'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Inspect a selected workspace for storage, developer caches and review candidates.'
        }
        @{
            Id='project-packages'; Name='Project packages'; Group='Investigations'; Family='InvestigationExplorer'; Route='ProjectPackages'; Input='Root'; Seconds=25
            PrimaryActionLabel='Read manifests'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='ProjectsAndPackages'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Read declared Node and Python dependencies from supported manifests in a selected project root.'
        }
        @{
            Id='report'; Name='Export new snapshot'; Group='History & Data'; Family='HistoryComparisonWorkspace'; Route='Report'; Input='Folder'; Seconds=180; AutomationOnly=$true
            PrimaryActionLabel='Export snapshot'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='Comparisons'
            Components=@('SummaryCards','ResultsGrid','EvidenceInspector')
            Actions=@('Collect','Export')
            Description='Collect a snapshot and save local HTML, JSON and CSV reports to the selected folder.'
        }
        @{
            Id='compare'; Name='Compare snapshots'; Group='History & Data'; Family='HistoryComparisonWorkspace'; Route='Compare'; Input='Pair'; Seconds=240
            PrimaryActionLabel='Compare snapshots'; SafetyClass='HistoricalReadOnly'; SupportsExport=$true; SupportsHistory=$false; ColumnTemplate='Comparisons'
            Components=@('SummaryCards','HistoricalBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Compare two comparable JSON snapshots up to 16 MiB each. Large reports may take several minutes.'
        }
        @{
            Id='package'; Name='Engine verification'; Group='Settings & Engine'; Family='GovernedActionAndSettings'; Route='Package'; Input='None'; Seconds=45
            PrimaryActionLabel='Verify engine'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$false; ColumnTemplate='EngineAndMaintenance'
            Components=@('SummaryCards','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Verify the pinned LSDR engine and its distribution profile.'
        }
        @{
            Id='management'; Name='Legacy management catalog'; Group='Settings & Engine'; Family='DiagnosticWorkbench'; Route='Management'; Input='None'; Seconds=15
            PrimaryActionLabel='Load catalog'; SafetyClass='CatalogOnly'; SupportsExport=$true; SupportsHistory=$false; ColumnTemplate='CatalogCapabilities'
            Components=@('SummaryCards','GuidanceBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Review legacy customization and application management capabilities and their availability.'
        }
        @{
            Id='startup-items'; Name='Startup entries'; Group='Management & Cleanup'; Family='ManagementConsole'; Route='Startup'; Input='None'; Seconds=30
            PrimaryActionLabel='Inspect startup'; SafetyClass='GovernedWrite'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='AutorunsAndTasks'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','PreviewAction')
            Description='Review, disable and restore eligible current-user Run registrations.'
        }
        @{
            Id='scheduled-tasks'; Name='Scheduled tasks'; Group='Management & Cleanup'; Family='ManagementConsole'; Route='Tasks'; Input='None'; Seconds=40
            PrimaryActionLabel='Inspect tasks'; SafetyClass='GovernedWrite'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='AutorunsAndTasks'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','PreviewAction')
            Description='Review task identity and triggers, then enable or disable an eligible current-user task.'
        }
        @{
            Id='windows-services'; Name='Windows services'; Group='Management & Cleanup'; Family='ManagementConsole'; Route='Services'; Input='None'; Seconds=35
            PrimaryActionLabel='Inspect services'; SafetyClass='ElevatedGovernedWrite'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='ServicesControl'
            Components=@('SummaryCards','GuidanceBanner','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','PreviewAction')
            Description='Review startup mode and running state. Eligible standalone services can be changed from an explicitly elevated session.'
        }
        @{
            Id='cleanup-review'; Name='Cleanup review'; Group='Management & Cleanup'; Family='ManagementConsole'; Route='CleanupReview'; Input='Root'; Seconds=30
            PrimaryActionLabel='Scan cleanup targets'; SafetyClass='GovernedWrite'; SupportsExport=$false; SupportsHistory=$false; ColumnTemplate='StorageAndCleanup'
            Components=@('SummaryCards','GuidanceBanner','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector')
            Actions=@('Collect','PreviewAction')
            Description='Find generated pytest, Python bytecode and TypeScript caches. Review exact files for quarantine, recovery or permanent removal.'
        }
        @{
            Id='temporary-files'; Name='Temporary files'; Group='Management & Cleanup'; Family='ManagementConsole'; Route='TemporaryFiles'; Input='None'; Seconds=30
            PrimaryActionLabel='Scan temp files'; SafetyClass='GovernedWrite'; SupportsExport=$false; SupportsHistory=$false; ColumnTemplate='StorageAndCleanup'
            Components=@('SummaryCards','GuidanceBanner','FilterToolbar','ResultsGrid','EvidenceInspector')
            Actions=@('Collect','PreviewAction')
            Description='Review individual .tmp files in the local user Temp folder after 48 hours. Permanent cleanup uses the verified LSDR engine.'
        }
        @{
            Id='windows-settings'; Name='Windows customization'; Group='Management & Cleanup'; Family='ManagementConsole'; Route='SettingsWin'; Input='None'; Seconds=20
            PrimaryActionLabel='Inspect settings'; SafetyClass='GovernedWrite'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='WindowsPreferences'
            Components=@('SummaryCards','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','PreviewAction')
            Description='Review and change file extension visibility, hidden file visibility and taskbar alignment.'
        }
        @{
            Id='maintenance'; Name='Maintenance and repair'; Group='Management & Cleanup'; Family='ManagementConsole'; Route='Maintenance'; Input='None'; Seconds=40
            PrimaryActionLabel='Review maintenance'; SafetyClass='GovernedWrite'; SupportsExport=$true; SupportsHistory=$false; ColumnTemplate='EngineAndMaintenance'
            Components=@('SummaryCards','GuidanceBanner','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','PreviewAction')
            Description='Review available LSDR remediation previews, permissions and recovery limitations.'
        }
        @{
            Id='action-preview'; Name='Action preview'; Group='Audit & Recovery'; Family='GovernedActionAndSettings'; Route='ActionPreview'; Input='ActionPair'; Seconds=45
            PrimaryActionLabel='Preview action'; SafetyClass='PreviewOnly'; SupportsExport=$false; SupportsHistory=$false; ColumnTemplate='ActionLifecycle'
            Components=@('SummaryCards','GuidanceBanner','FilterToolbar','ResultsGrid','EvidenceInspector')
            Actions=@('Collect','PrepareApproval')
            Description='Review an exact target and the expected outcome. Only qualified actions can advance to approval.'
        }
        @{
            Id='action-apply'; Name='Apply a reviewed action'; Group='Audit & Recovery'; Family='GovernedActionAndSettings'; Route='ActionApply'; Input='ActionPair'; Seconds=60
            PrimaryActionLabel='Confirm & apply'; SafetyClass='GovernedWrite'; SupportsExport=$false; SupportsHistory=$false; ColumnTemplate='ActionLifecycle'
            Components=@('SummaryCards','GuidanceBanner','FilterToolbar','ResultsGrid','EvidenceInspector')
            Actions=@('Collect')
            Description='Confirm the reviewed action or enter its exact approval phrase when requested. A review can be used once within five minutes.'
        }
        @{
            Id='action-history'; Name='Action history and recovery'; Group='Audit & Recovery'; Family='GovernedActionAndSettings'; Route='ActionHistory'; Input='None'; Seconds=40
            PrimaryActionLabel='Load action history'; SafetyClass='GovernedWrite'; SupportsExport=$true; SupportsHistory=$false; ColumnTemplate='ActionLifecycle'
            Components=@('SummaryCards','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export','PreviewAction','PreviewPurge')
            Description='Review the cross-month audit chain, verified results and active recovery records.'
        }
        @{
            Id='apni-investigation'; Name='APNI investigation'; Group='Network & Usage'; Family='InvestigationExplorer'; Route='Apni'; Input='None'; Seconds=300
            PrimaryActionLabel='Start bounded observation'; SafetyClass='ReadOnly'; SupportsExport=$true; SupportsHistory=$true; ColumnTemplate='NetworkTopology'
            Components=@('SummaryCards','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Run a bounded observation and inspect provider, ownership, coverage, and live process-byte measurement status. Live rankings remain unavailable until a verified byte provider is demonstrated.'
        }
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
