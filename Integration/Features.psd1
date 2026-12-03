@{
    Version = '4.1.0-rc.3'
    Items = @(
        @{ Id='readiness'; Name='Readiness'; Route='Readiness'; Input='None'; Seconds=45; Description='Check permissions and evidence sources.' }
        @{ Id='system'; Name='System health'; Route='System'; Input='None'; Seconds=20; Description='Review Windows uptime, available physical memory and local disk capacity.' }
        @{ Id='resources'; Name='Resources'; Route='Resources'; Input='None'; Seconds=75; Description='Measure CPU and memory over a short sampling window.' }
        @{ Id='inventory'; Name='Processes and startup'; Route='Scan'; Input='None'; Seconds=180; Description='Collect processes, application families, startup entries, services and scheduled tasks in one snapshot.' }
        @{ Id='history'; Name='History and terminals'; Route='History'; Input='None'; Seconds=100; Description='Investigate terminal and process activity from available logs in the last 30 minutes.' }
        @{ Id='projects'; Name='Projects and runtimes'; Route='Projects'; Input='OptionalRoot'; Seconds=180; Description='Review evidence-based project attribution and associated ports.' }
        @{ Id='network'; Name='Network'; Route='Network'; Input='None'; Seconds=140; Description='Inspect interfaces, routes, connections and DNS. Live per-process byte totals are unavailable.' }
        @{ Id='port'; Name='Port lookup'; Route='Port'; Input='Port'; Seconds=140; Description='Look up connections and owners for a local TCP or UDP port.' }
        @{ Id='record'; Name='Record details'; Route='Inspect'; Input='Record'; Seconds=100; Description='Inspect a specific LSDR record by its identifier.' }
        @{ Id='srum'; Name='SRUM import'; Route='Srum'; Input='Csv'; Seconds=60; Description='Review usage supplied by a local, previously exported SRUM CSV.' }
        @{ Id='applications'; Name='Installed applications'; Route='Applications'; Input='None'; Seconds=45; Description='Review registered desktop applications and current-user AppX packages.' }
        @{ Id='workspace'; Name='Storage and workspace'; Route='Workspace'; Input='Root'; Seconds=25; Description='Inspect a selected workspace for storage, developer caches and review candidates.' }
        @{ Id='report'; Name='Export report'; Route='Report'; Input='Folder'; Seconds=180; Description='Collect a snapshot and save local HTML, JSON and CSV reports to the selected folder.' }
        @{ Id='compare'; Name='Compare snapshots'; Route='Compare'; Input='Pair'; Seconds=240; Description='Compare two comparable JSON snapshots up to 16 MiB each. Large reports may take several minutes.' }
        @{ Id='package'; Name='Engine verification'; Route='Package'; Input='None'; Seconds=45; Description='Verify the pinned LSDR engine and its distribution profile.' }
        @{ Id='management'; Name='Management catalog'; Route='Management'; Input='None'; Seconds=15; Description='Review legacy customization and application management capabilities and their availability.' }
    )
}
