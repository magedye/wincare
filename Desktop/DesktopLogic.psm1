#requires -Version 5.1
<#
.SYNOPSIS
    WinCare DesktopLogic - Pure, unit-testable presentation, column specialization,
    truthful state/KPI logic, actionable evidence formatting, finding navigation,
    fast row filtering, and real-evidence visual metric extraction.
#>
Set-StrictMode -Version Latest

function Get-WinCareSafeProp {
    param([object]$Obj, [string]$Name)
    if ($null -eq $Obj) { return $null }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    return ,$p.Value
}

function Resolve-WinCareSeverityLevel {
    param([string]$Kind, [string]$State, [string]$Risk)
    $s = if ($State) { $State.Trim() } else { '' }
    $r = if ($Risk) { $Risk.Trim() } else { '' }
    $k = if ($Kind) { $Kind.Trim() } else { '' }
    if ($k -eq 'Error' -or $s -in @('Critical','High','Failed','Blocked','TimedOut','Timed out','Mismatch','Invalid') -or $r -in @('Critical','High')) {
        return 'Error'
    }
    if ($s -in @('Medium','Partial','Warning','Degraded','Cancelled','Unavailable','Unsupported','RequiresAdmin','Restricted','Information only','Catalog only') -or $r -eq 'Medium') {
        return 'Warning'
    }
    if ($s -in @('Completed','Complete','Passed','Available','Running','Active','Ready','Matched','Healthy','Observed','Saved','Configured','Low','Verified')) {
        return 'Ok'
    }
    if ($k -in @('Recommendation','Scope','Overview','Baseline','Saved run','Engine','Preferences')) {
        return 'Info'
    }
    return 'Neutral'
}

function ConvertTo-WinCareRecordRow {
    [CmdletBinding()]
    param([object]$Entry,[string]$Label='Record',[string]$Origin='LSDR')

    if ($null -eq $Entry) { return $null }
    $props = $Entry.PSObject.Properties

    $kindVal = $null
    $p = $props['Kind']; if ($null -ne $p -and $p.Value) { $kindVal = [string]$p.Value }

    $name = $null
    foreach ($nk in @('Name','DisplayName','GroupLabel','Label','Terminal','Project','ProjectPath','Id','RecordId','EndpointId','ChildId','targetKey','metricId','evidenceId')) {
        $np = $props[$nk]
        if ($null -ne $np -and $null -ne $np.Value -and [string]$np.Value -ne '') {
            $name = [string]$np.Value
            break
        }
    }

    $source = $Origin
    $sp = $props['Source']; if ($null -ne $sp -and $sp.Value) { $source = [string]$sp.Value }

    $state = ''
    foreach ($sk in @('State','Status','ChangeType','Confidence','Attribution')) {
        $stp = $props[$sk]
        if ($null -ne $stp -and $null -ne $stp.Value -and [string]$stp.Value -ne '') {
            $state = [string]$stp.Value
            break
        }
    }

    $detail = $null
    $dp = $props['Detail']; if ($null -ne $dp -and $null -ne $dp.Value) { $detail = [string]$dp.Value }
    if (-not $detail) {
        $rp = $props['Reason']; if ($null -ne $rp -and $null -ne $rp.Value) { $detail = [string]$rp.Value }
    }
    $sentP = $props['SentBytes']
    if ($null -ne $sentP) {
        $recvP = $props['ReceivedBytes']
        $recvVal = if ($null -ne $recvP) { $recvP.Value } else { 0 }
        $detail = "Sent $($sentP.Value) B, received $recvVal B"
    }
    $metP = $props['metricId']
    if ($null -ne $metP) {
        $valP = $props['value']; $unitP = $props['unit']
        $vStr = if ($null -ne $valP) { $valP.Value } else { '' }
        $uStr = if ($null -ne $unitP) { $unitP.Value } else { '' }
        $detail = "$vStr $uStr".Trim()
    }
    if ($detail -is [string] -and $detail.Length -gt 320) { $detail = $detail.Substring(0, 320) + '...' }

    $observed = ''
    foreach ($ok in @('ObservedUtc','timestampUtc','observed_utc','completedAtUtc')) {
        $op = $props[$ok]
        if ($null -ne $op -and $null -ne $op.Value -and [string]$op.Value -ne '') {
            $observed = [string]$op.Value
            break
        }
    }

    $risk = ''
    foreach ($rk in @('Risk','riskLevel','severity')) {
        $rkp = $props[$rk]
        if ($null -ne $rkp -and $null -ne $rkp.Value -and [string]$rkp.Value -ne '') {
            $risk = [string]$rkp.Value
            break
        }
    }

    $idVal = $null
    $ip = $props['Id']; if ($null -ne $ip) { $idVal = $ip.Value }

    $isHist = $false
    $hp = $props['IsHistorical']; if ($null -ne $hp) { $isHist = [bool]$hp.Value }

    $rawObj = $Entry
    $ep = $props['Evidence']; if ($null -ne $ep -and $null -ne $ep.Value) { $rawObj = $ep.Value }

    $finalKind = if ($Label -eq 'Snapshot change') { $Label } elseif ($kindVal) { $kindVal } else { $Label }
    $finalName = if ($name) { $name } else { $Label }
    $sevLevel = Resolve-WinCareSeverityLevel -Kind $finalKind -State $state -Risk $risk

    [pscustomobject]@{
        Kind          = $finalKind
        Name          = $finalName
        Source        = $source
        State         = $state
        Detail        = $detail
        Id            = $idVal
        ObservedUtc   = $observed
        Risk          = $risk
        SeverityLevel = $sevLevel
        IsHistorical  = $isHist
        Raw           = $rawObj
    }
}

function ConvertTo-WinCareRows {
    [CmdletBinding()]
    param([object]$Response)
    if ($null -eq $Response -or $null -eq $Response.result) { return }
    if ($Response.feature -eq 'package') {
        foreach ($name in @('ExecutionMode','Release','Profile','SourceCommit','Contract','InspectorSchema','HashStatus','SignatureStatus','AllSignedReady')) {
            $prop = $Response.result.PSObject.Properties[$name]
            if ($null -eq $prop) { continue }
            $valStr = [string]$prop.Value
            [pscustomobject]@{
                Kind='Package'; Name=$name; Source='LSDR'; State=$valStr; Detail=$null; Id=$name
                ObservedUtc=$null; Risk=$null; SeverityLevel=(Resolve-WinCareSeverityLevel -Kind 'Package' -State $valStr -Risk '')
                IsHistorical=$false; Raw=$Response.result
            }
        }
        return
    }
    $packet = $Response.result
    if ($packet.PSObject.Properties['provider']) {
        foreach ($entry in @($packet.coverage)) {
            if ($null -eq $entry) { continue }
            ConvertTo-WinCareRecordRow -Entry ([pscustomobject]@{Kind='Coverage';Name=$entry.Source;Detail=$entry.Message;Status=$entry.Status;Evidence=$entry}) -Origin $packet.provider
        }
        foreach ($entry in @($packet.records)) {
            if ($null -eq $entry) { continue }
            ConvertTo-WinCareRecordRow -Entry $entry -Origin $packet.provider
        }
        return
    }

    $extension = $packet.extensions.inspector
    foreach ($key in @('query','host')) {
        $field = $extension.PSObject.Properties[$key]
        if ($field -and $field.Value) {
            [pscustomobject]@{Kind='Scope';Name=$key;Source='LSDR';State='';Detail='';Id=$key;ObservedUtc=$null;Risk=$null;SeverityLevel='Info';IsHistorical=$false;Raw=$field.Value}
        }
    }
    foreach ($entry in @($extension.coverage)) {
        if ($null -eq $entry) { continue }
        [pscustomobject]@{Kind='Coverage';Name=$entry.Source;Source='LSDR';State=$entry.Status;Detail=$entry.Message;Id=$entry.Source;ObservedUtc=$null;Risk=$null;SeverityLevel=(Resolve-WinCareSeverityLevel -Kind 'Coverage' -State ([string]$entry.Status) -Risk '');IsHistorical=$false;Raw=$entry}
    }
    foreach ($entry in @($packet.errors)) {
        if ($null -eq $entry) { continue }
        [pscustomobject]@{Kind='Error';Name=$entry.code;Source='LSDR';State='Unavailable';Detail=$entry.message;Id=$entry.code;ObservedUtc=$null;Risk='High';SeverityLevel='Error';IsHistorical=$false;Raw=$entry}
    }
    foreach ($entry in @($packet.findings)) {
        if ($null -eq $entry) { continue }
        [pscustomobject]@{Kind='Finding';Name=$entry.title;Source='LSDR';State=$entry.severity;Detail=$entry.summary;Id=$entry.findingId;ObservedUtc=$null;Risk=$entry.severity;SeverityLevel=(Resolve-WinCareSeverityLevel -Kind 'Finding' -State ([string]$entry.severity) -Risk ([string]$entry.severity));IsHistorical=$false;Raw=$entry}
    }
    $sections = [ordered]@{srum='SRUM totals';comparison='Comparison';exports='Report files';inspection='Inspection details';
        resources='Sample summary';dashboard='Overview';applications='Application family';projects='Project attribution';projectPorts='Project port';
        terminals='Terminal';serviceRestarts='Service restart';repetitions='Repeated execution';relationships='Relationship';contextRecords='Context record'}
    foreach ($key in $sections.Keys) {
        $property = $extension.data.PSObject.Properties[$key]
        if ($property -and $property.Value) {
            foreach ($entry in @($property.Value)) { ConvertTo-WinCareRecordRow -Entry $entry -Label $sections[$key] }
        }
    }
    $comparison = $extension.data.PSObject.Properties['comparison']
    if ($comparison -and $comparison.Value) {
        foreach ($change in @($comparison.Value.Changes)) { ConvertTo-WinCareRecordRow -Entry $change -Label 'Snapshot change' }
    }
    $records = $extension.data.PSObject.Properties['records']
    if ($records) { foreach ($entry in @($records.Value)) { ConvertTo-WinCareRecordRow -Entry $entry } }
    foreach ($entry in @($packet.metrics)) { ConvertTo-WinCareRecordRow -Entry $entry -Label 'Metric' }
    foreach ($entry in @($extension.evidence)) { ConvertTo-WinCareRecordRow -Entry $entry -Label 'Evidence' }
}

function Filter-WinCareRows {
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [AllowNull()][object[]]$Rows = @(),
        [string]$Kind = '',
        [string]$Query = '',
        [int]$MaxRows = 500
    )
    if ($null -eq $Rows -or $Rows.Count -eq 0) { return @() }
    $limit = [Math]::Max(50, $MaxRows)
    $useKind = (-not [string]::IsNullOrEmpty($Kind)) -and ($Kind -ne 'All kinds')
    $q = if ($null -ne $Query) { $Query.Trim() } else { '' }
    $useQuery = $q.Length -gt 0
    $cmp = [StringComparison]::OrdinalIgnoreCase
    $out = [System.Collections.Generic.List[object]]::new([Math]::Min($Rows.Count, $limit))

    foreach ($row in $Rows) {
        if ($null -eq $row) { continue }
        $props = $row.PSObject.Properties
        $kp = $props['Kind']
        $rKind = if ($null -ne $kp -and $null -ne $kp.Value) { [string]$kp.Value } else { '' }
        if ($useKind -and $rKind -ne $Kind) { continue }
        if ($useQuery) {
            $matched = $false
            $np = $props['Name']
            if ($null -ne $np -and $null -ne $np.Value -and ([string]$np.Value).IndexOf($q, $cmp) -ge 0) { $matched = $true }
            else {
                $dp = $props['Detail']
                if ($null -ne $dp -and $null -ne $dp.Value -and ([string]$dp.Value).IndexOf($q, $cmp) -ge 0) { $matched = $true }
                elseif ($rKind.Length -gt 0 -and $rKind.IndexOf($q, $cmp) -ge 0) { $matched = $true }
                else {
                    $stp = $props['State']
                    if ($null -ne $stp -and $null -ne $stp.Value -and ([string]$stp.Value).IndexOf($q, $cmp) -ge 0) { $matched = $true }
                    else {
                        $srp = $props['Source']
                        if ($null -ne $srp -and $null -ne $srp.Value -and ([string]$srp.Value).IndexOf($q, $cmp) -ge 0) { $matched = $true }
                    }
                }
            }
            if (-not $matched) { continue }
        }
        $out.Add($row)
        if ($out.Count -ge $limit) { break }
    }
    return $out.ToArray()
}

$script:WinCareColumnTemplates = @{
    Overview = @(
        @{ Header='Category'; Binding='Kind'; Width='130' }
        @{ Header='Overview Item'; Binding='Name'; Width='2*' }
        @{ Header='Origin'; Binding='Source'; Width='110' }
        @{ Header='Status'; Binding='State'; Width='115' }
        @{ Header='Summary'; Binding='Detail'; Width='3*' }
    )
    HistoryRuns = @(
        @{ Header='Record Type'; Binding='Kind'; Width='135' }
        @{ Header='Saved Run / Baseline'; Binding='Name'; Width='2*' }
        @{ Header='Source App'; Binding='Source'; Width='110' }
        @{ Header='Outcome'; Binding='State'; Width='110' }
        @{ Header='Timestamp & Counts'; Binding='Detail'; Width='3*' }
    )
    Comparisons = @(
        @{ Header='Diff / Section'; Binding='Kind'; Width='135' }
        @{ Header='Target / Rule'; Binding='Name'; Width='2*' }
        @{ Header='Scope / Origin'; Binding='Source'; Width='115' }
        @{ Header='Delta / Change'; Binding='State'; Width='115' }
        @{ Header='Comparison Summary'; Binding='Detail'; Width='3*' }
    )
    SettingsMatrix = @(
        @{ Header='Section'; Binding='Kind'; Width='135' }
        @{ Header='Preference Category'; Binding='Name'; Width='155' }
        @{ Header='Status'; Binding='State'; Width='105' }
        @{ Header='Active Configuration'; Binding='Detail'; Width='4*' }
    )
    FavoritesList = @(
        @{ Header='Entry Type'; Binding='Kind'; Width='130' }
        @{ Header='Pinned Feature / Preset'; Binding='Name'; Width='2*' }
        @{ Header='Availability'; Binding='State'; Width='110' }
        @{ Header='Purpose & Filter'; Binding='Detail'; Width='3*' }
    )
    DiagnosticsAndFindings = @(
        @{ Header='Signal / Type'; Binding='Kind'; Width='125' }
        @{ Header='Finding / Metric / Check'; Binding='Name'; Width='2*' }
        @{ Header='Module / Provider'; Binding='Source'; Width='125' }
        @{ Header='Severity / State'; Binding='State'; Width='115' }
        @{ Header='Evidence Summary'; Binding='Detail'; Width='3*' }
    )
    CatalogCapabilities = @(
        @{ Header='Capability Kind'; Binding='Kind'; Width='135' }
        @{ Header='Module / Symptom / Entry'; Binding='Name'; Width='2*' }
        @{ Header='Domain'; Binding='Source'; Width='115' }
        @{ Header='Availability'; Binding='State'; Width='125' }
        @{ Header='Scope & Constraints'; Binding='Detail'; Width='3*' }
    )
    ResourceTelemetry = @(
        @{ Header='Telemetry Bucket'; Binding='Kind'; Width='135' }
        @{ Header='Component / Sample'; Binding='Name'; Width='2*' }
        @{ Header='Collector'; Binding='Source'; Width='110' }
        @{ Header='Health / Level'; Binding='State'; Width='115' }
        @{ Header='Measured Reading'; Binding='Detail'; Width='3*' }
    )
    ProcessesAndFamilies = @(
        @{ Header='Entity Type'; Binding='Kind'; Width='135' }
        @{ Header='Process / Application'; Binding='Name'; Width='2*' }
        @{ Header='Collector'; Binding='Source'; Width='110' }
        @{ Header='Attribution / State'; Binding='State'; Width='120' }
        @{ Header='Executable Path & Origin'; Binding='Detail'; Width='3*' }
    )
    EventTimelines = @(
        @{ Header='Timeline Entry'; Binding='Kind'; Width='135' }
        @{ Header='Terminal / Actor'; Binding='Name'; Width='2*' }
        @{ Header='Log Source'; Binding='Source'; Width='115' }
        @{ Header='Activity / State'; Binding='State'; Width='115' }
        @{ Header='Window, Ancestry & Count'; Binding='Detail'; Width='3*' }
    )
    ProjectsAndPackages = @(
        @{ Header='Artifact / Ecosystem'; Binding='Kind'; Width='140' }
        @{ Header='Project / Dependency'; Binding='Name'; Width='2*' }
        @{ Header='Manifest / Source'; Binding='Source'; Width='120' }
        @{ Header='Attribution'; Binding='State'; Width='115' }
        @{ Header='Runtime, Version & Path'; Binding='Detail'; Width='3*' }
    )
    NetworkTopology = @(
        @{ Header='Network Layer'; Binding='Kind'; Width='125' }
        @{ Header='Endpoint / Interface'; Binding='Name'; Width='2*' }
        @{ Header='Provider'; Binding='Source'; Width='110' }
        @{ Header='State'; Binding='State'; Width='110' }
        @{ Header='Address & Owner Context'; Binding='Detail'; Width='3*' }
    )
    ConnectionEndpoints = @(
        @{ Header='Protocol / Metric'; Binding='Kind'; Width='120' }
        @{ Header='Endpoint / Counter'; Binding='Name'; Width='2*' }
        @{ Header='State'; Binding='State'; Width='110' }
        @{ Header='Owning Process / Value'; Binding='Detail'; Width='3*' }
    )
    SrumUsage = @(
        @{ Header='Usage Bucket'; Binding='Kind'; Width='130' }
        @{ Header='Application / Period'; Binding='Name'; Width='2*' }
        @{ Header='Status'; Binding='State'; Width='110' }
        @{ Header='Exact Byte Totals'; Binding='Detail'; Width='3*' }
    )
    InstalledSoftware = @(
        @{ Header='Package Type'; Binding='Kind'; Width='120' }
        @{ Header='Installed Application'; Binding='Name'; Width='2*' }
        @{ Header='Publisher / Store'; Binding='Source'; Width='125' }
        @{ Header='Removal Scope'; Binding='State'; Width='120' }
        @{ Header='Version & Registration'; Binding='Detail'; Width='3*' }
    )
    AutorunsAndTasks = @(
        @{ Header='Registration Kind'; Binding='Kind'; Width='135' }
        @{ Header='Entry / Task Name'; Binding='Name'; Width='2*' }
        @{ Header='Hive / Task Path'; Binding='Source'; Width='125' }
        @{ Header='State & Scope'; Binding='State'; Width='120' }
        @{ Header='Command, Triggers & Eligibility'; Binding='Detail'; Width='3*' }
    )
    ServicesControl = @(
        @{ Header='Service Kind'; Binding='Kind'; Width='115' }
        @{ Header='Service Name'; Binding='Name'; Width='2*' }
        @{ Header='Provider'; Binding='Source'; Width='110' }
        @{ Header='Running State'; Binding='State'; Width='120' }
        @{ Header='Startup Mode & Eligibility'; Binding='Detail'; Width='3*' }
    )
    StorageAndCleanup = @(
        @{ Header='Item Class'; Binding='Kind'; Width='130' }
        @{ Header='Target / Cache Artifact'; Binding='Name'; Width='2*' }
        @{ Header='Boundary / Scope'; Binding='Source'; Width='120' }
        @{ Header='Review Status'; Binding='State'; Width='115' }
        @{ Header='Size, Path & Exclusions'; Binding='Detail'; Width='3*' }
    )
    WindowsPreferences = @(
        @{ Header='Preference Type'; Binding='Kind'; Width='135' }
        @{ Header='Windows Setting'; Binding='Name'; Width='2*' }
        @{ Header='Registry Scope'; Binding='Source'; Width='120' }
        @{ Header='Current Value'; Binding='State'; Width='115' }
        @{ Header='Behavior & Recovery'; Binding='Detail'; Width='3*' }
    )
    EngineAndMaintenance = @(
        @{ Header='Verification / Fix'; Binding='Kind'; Width='135' }
        @{ Header='Proof / Remediation'; Binding='Name'; Width='2*' }
        @{ Header='Authority / Profile'; Binding='Source'; Width='120' }
        @{ Header='Readiness / Risk'; Binding='State'; Width='125' }
        @{ Header='Digest, Preconditions & Notes'; Binding='Detail'; Width='3*' }
    )
    ActionLifecycle = @(
        @{ Header='Lifecycle Stage'; Binding='Kind'; Width='135' }
        @{ Header='Action / Target'; Binding='Name'; Width='2*' }
        @{ Header='Outcome / State'; Binding='State'; Width='120' }
        @{ Header='Risk'; Binding='Risk'; Width='85' }
        @{ Header='Verification, Timestamp & Period'; Binding='Detail'; Width='2*' }
    )
    GenericFallback = @(
        @{ Header='Kind'; Binding='Kind'; Width='115' }
        @{ Header='Name'; Binding='Name'; Width='2*' }
        @{ Header='Source'; Binding='Source'; Width='120' }
        @{ Header='Status'; Binding='State'; Width='110' }
        @{ Header='Detail'; Binding='Detail'; Width='3*' }
    )
}

$script:WinCareFeatureTemplateMap = @{
    'dashboard'          = 'Overview'
    'favorites'          = 'FavoritesList'
    'history-data'       = 'HistoryRuns'
    'runs'               = 'HistoryRuns'
    'run'                = 'HistoryRuns'
    'baseline'           = 'HistoryRuns'
    'compare-runs'       = 'Comparisons'
    'compare'            = 'Comparisons'
    'open-snapshot'      = 'Comparisons'
    'report'             = 'Comparisons'
    'settings'           = 'SettingsMatrix'
    'readiness'          = 'DiagnosticsAndFindings'
    'diagnostics'        = 'DiagnosticsAndFindings'
    'scenario'           = 'DiagnosticsAndFindings'
    'diagnostic-catalog' = 'CatalogCapabilities'
    'management'         = 'CatalogCapabilities'
    'system'             = 'ResourceTelemetry'
    'resources'          = 'ResourceTelemetry'
    'inventory'          = 'ProcessesAndFamilies'
    'search'             = 'ProcessesAndFamilies'
    'record'             = 'ProcessesAndFamilies'
    'script-inspection'  = 'ProcessesAndFamilies'
    'history'            = 'EventTimelines'
    'watch'              = 'EventTimelines'
    'projects'           = 'ProjectsAndPackages'
    'project-packages'   = 'ProjectsAndPackages'
    'network'            = 'NetworkTopology'
    'port'               = 'NetworkTopology'
    'connections'        = 'ConnectionEndpoints'
    'srum'               = 'SrumUsage'
    'applications'       = 'InstalledSoftware'
    'startup-items'      = 'AutorunsAndTasks'
    'scheduled-tasks'    = 'AutorunsAndTasks'
    'windows-services'   = 'ServicesControl'
    'workspace'          = 'StorageAndCleanup'
    'cleanup-review'     = 'StorageAndCleanup'
    'temporary-files'    = 'StorageAndCleanup'
    'windows-settings'   = 'WindowsPreferences'
    'maintenance'        = 'EngineAndMaintenance'
    'package'            = 'EngineAndMaintenance'
    'action-history'     = 'ActionLifecycle'
    'action-preview'     = 'ActionLifecycle'
    'action-apply'       = 'ActionLifecycle'
}

function Get-WinCareColumnProfile {
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)][string]$FeatureId,
        [ValidateSet('Structured','Compact','Detailed')][string]$ViewMode = 'Structured'
    )

    if ($ViewMode -eq 'Detailed') {
        return $script:WinCareColumnTemplates['GenericFallback']
    }
    if ($script:WinCareFeatureTemplateMap.ContainsKey($FeatureId)) {
        $tplName = $script:WinCareFeatureTemplateMap[$FeatureId]
        return $script:WinCareColumnTemplates[$tplName]
    }
    return $script:WinCareColumnTemplates['GenericFallback']
}

function Format-WinCareValueText {
    param([object]$Val, [string]$TimeFormat = 'Local')
    if ($null -eq $Val) { return '' }
    if ($Val -is [string] -and $Val -match '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}' -and $TimeFormat -eq 'Local') {
        $dto = [datetimeoffset]::MinValue
        if ([datetimeoffset]::TryParse($Val, [ref]$dto)) { return $dto.ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz') }
        return $Val
    }
    if ($Val -is [System.Array] -or $Val -is [System.Collections.IList]) {
        if ($Val.Count -eq 0) { return '(none)' }
        $parts = [System.Collections.Generic.List[string]]::new()
        $shown = 0
        foreach ($item in $Val) {
            if ($shown -ge 8) { $parts.Add("... (+$($Val.Count - 8) more)"); break }
            if ($item -is [PSCustomObject]) { $parts.Add(($item | ConvertTo-Json -Depth 2 -Compress)) }
            else { $parts.Add([string]$item) }
            $shown++
        }
        return ($parts -join '; ')
    }
    if ($Val -is [PSCustomObject]) {
        return ($Val | ConvertTo-Json -Depth 3 -Compress)
    }
    return [string]$Val
}

function Format-WinCareStructuredEvidence {
    <#
    .SYNOPSIS
        Formats a selected row's evidence into a clean, actionable structured summary,
        distinguishing facts from hypotheses, limitations, and action availability.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()][object]$Row,
        [ValidateSet('Local','UTC')][string]$TimeFormat = 'Local'
    )

    if ($null -eq $Row) { return 'Select a row above to inspect structured evidence, provenance, and coverage.' }
    $sb = [System.Text.StringBuilder]::new()
    $null = $sb.AppendLine("=== $($Row.Kind): $($Row.Name) ===")
    $modeLabel = if ($Row.PSObject.Properties['IsHistorical'] -and $Row.IsHistorical) { 'Historical Snapshot (Read-Only)' } else { 'Live Observation' }
    $null = $sb.AppendLine("Mode: $modeLabel  |  Source: $($Row.Source)  |  Status: $($Row.State)")
    if ($Row.Detail) { $null = $sb.AppendLine("Observed Summary: $($Row.Detail)") }

    $raw = if ($Row.PSObject.Properties['Raw']) { $Row.Raw } else { $Row }
    $alreadyShown = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($skip in @('Raw','Evidence','payload_json','manifest_json')) { $null = $alreadyShown.Add($skip) }

    if ($null -ne $raw -and $raw -isnot [string] -and $raw -isnot [ValueType]) {
        if ($Row.Kind -in @('Finding','New finding','Recurring rule','No longer observed')) {
            $category = Get-WinCareSafeProp -Obj $raw -Name 'category'
            $targetKey = Get-WinCareSafeProp -Obj $raw -Name 'targetKey'
            $confidence = Get-WinCareSafeProp -Obj $raw -Name 'confidence'
            $severity = Get-WinCareSafeProp -Obj $raw -Name 'severity'
            $possibleCauses = Get-WinCareSafeProp -Obj $raw -Name 'possibleCauses'
            $impact = Get-WinCareSafeProp -Obj $raw -Name 'impact'
            $recommendation = Get-WinCareSafeProp -Obj $raw -Name 'recommendation'
            $limitations = Get-WinCareSafeProp -Obj $raw -Name 'limitations'

            $null = $sb.AppendLine('')
            if ($category -or $targetKey) {
                $null = $sb.AppendLine("Affected Component: $(if($category){$category}else{'System'}) $(if($targetKey){"($targetKey)"})")
                $null = $alreadyShown.Add('category'); $null = $alreadyShown.Add('targetKey')
            }
            if ($severity -or $confidence) {
                $epistemic = if ($confidence -eq 'Confirmed') { 'Multi-source corroborated observation' }
                    elseif ($confidence) { "Confidence=$confidence (interpret as hypothesis until corroborated)" }
                    else { 'Single observation' }
                $null = $sb.AppendLine("Severity & Certainty: $(if($severity){$severity}else{$Row.State})  |  $epistemic")
                $null = $alreadyShown.Add('severity'); $null = $alreadyShown.Add('confidence')
            }
            if ($possibleCauses) {
                $null = $sb.AppendLine("Possible Causes (Hypotheses): $(Format-WinCareValueText -Val $possibleCauses -TimeFormat $TimeFormat)")
                $null = $alreadyShown.Add('possibleCauses')
            }
            if ($impact) {
                $null = $sb.AppendLine("Potential Impact: $(Format-WinCareValueText -Val $impact -TimeFormat $TimeFormat)")
                $null = $alreadyShown.Add('impact')
            }
            if ($recommendation) {
                $null = $sb.AppendLine("Recommended Direction: $(Format-WinCareValueText -Val $recommendation -TimeFormat $TimeFormat)")
                $null = $alreadyShown.Add('recommendation')
            }
            if ($limitations) {
                $null = $sb.AppendLine("Diagnostic Limitations: $(Format-WinCareValueText -Val $limitations -TimeFormat $TimeFormat)")
                $null = $alreadyShown.Add('limitations')
            }
            $navHint = Get-WinCareFindingInvestigationTarget -Row $Row
            if ($null -ne $navHint) {
                $null = $sb.AppendLine("Next Investigation View: $($navHint.Label) (action availability requires explicit preview/approval where applicable)")
            }
        }
        elseif ($Row.Kind -eq 'Recommendation') {
            $avail = Get-WinCareSafeProp -Obj $raw -Name 'availability'
            $rationale = Get-WinCareSafeProp -Obj $raw -Name 'rationale'
            $blocked = Get-WinCareSafeProp -Obj $raw -Name 'blockedReason'
            $remId = Get-WinCareSafeProp -Obj $raw -Name 'remediationId'
            $verif = Get-WinCareSafeProp -Obj $raw -Name 'verification'
            $null = $sb.AppendLine('')
            $null = $sb.AppendLine("Action Availability: $(if($avail){$avail}else{'Guidance'})  |  Remediation ID: $(if($remId){$remId}else{'None (manual investigation guidance)'})")
            if ($rationale) { $null = $sb.AppendLine("Guidance / Rationale: $rationale") }
            if ($blocked) { $null = $sb.AppendLine("Restriction / Blocker: $blocked") }
            if ($verif) { $null = $sb.AppendLine("Post-Check Verification: $verif") }
            foreach ($k in @('availability','rationale','blockedReason','remediationId','verification')) { $null = $alreadyShown.Add($k) }
        }
        elseif ($Row.Kind -eq 'Coverage' -and $Row.State -ne 'Complete') {
            $null = $sb.AppendLine('')
            $null = $sb.AppendLine('Evidence Limitation Notice: Partial or Unavailable coverage reflects missing permissions, OS API limits, or unsupported telemetry — NOT a confirmed system failure.')
        }

        $null = $sb.AppendLine('')
        foreach ($prop in $raw.PSObject.Properties) {
            if ($alreadyShown.Contains($prop.Name)) { continue }
            $val = $prop.Value
            if ($null -eq $val) { continue }
            $valText = Format-WinCareValueText -Val $val -TimeFormat $TimeFormat
            if ($valText.Length -gt 240) { $valText = $valText.Substring(0, 240) + '...' }
            $null = $sb.AppendLine("  $($prop.Name): $valText")
        }
    }
    return $sb.ToString().TrimEnd()
}

function Get-WinCareFindingInvestigationTarget {
    [CmdletBinding()]
    param([AllowNull()][object]$Row)
    if ($null -eq $Row) { return $null }
    if ($Row.Kind -notin @('Finding','New finding','Recurring rule','No longer observed')) { return $null }
    $raw = if ($Row.PSObject.Properties['Raw']) { $Row.Raw } else { $Row }
    $cat = [string](Get-WinCareSafeProp -Obj $raw -Name 'category')
    $rule = [string](Get-WinCareSafeProp -Obj $raw -Name 'ruleId')
    $mod = [string](Get-WinCareSafeProp -Obj $raw -Name 'moduleId')

    if ($rule -match '^SVC\.' -or $cat -eq 'Services') {
        return [pscustomobject]@{ FeatureId = 'windows-services'; Label = 'Investigate in Windows services' }
    }
    if ($cat -in @('CPU','Memory') -or $rule -match '^(CPU|MEM)\.' -or $mod -match 'CpuKernel|MemoryPressure') {
        return [pscustomobject]@{ FeatureId = 'resources'; Label = 'Investigate in Resources' }
    }
    if ($cat -eq 'ProcessService' -or $rule -match '^PROC\.' -or $mod -match 'ProcessService') {
        return [pscustomobject]@{ FeatureId = 'inventory'; Label = 'Investigate in Processes & startup' }
    }
    if ($cat -eq 'Network' -or $rule -match '^NET\.|^PORT\.' -or $mod -match 'NetworkDns|PortsConnections') {
        return [pscustomobject]@{ FeatureId = 'network'; Label = 'Investigate in Network' }
    }
    if ($cat -eq 'Disk' -or $rule -match '^DISK\.' -or $mod -match 'DiskHealth') {
        return [pscustomobject]@{ FeatureId = 'system'; Label = 'Inspect in System health' }
    }
    if ($cat -in @('EventCrash','Driver') -or $rule -match '^(EVT|DRV)\.' -or $mod -match 'EventCrash|DriverPnp') {
        return [pscustomobject]@{ FeatureId = 'history'; Label = 'Investigate in History & terminals' }
    }
    if ($cat -eq 'Update' -or $rule -match '^UPD\.' -or $mod -match 'WindowsUpdate') {
        return [pscustomobject]@{ FeatureId = 'maintenance'; Label = 'Review in Maintenance & repair' }
    }
    if ($cat -eq 'Security' -or $rule -match '^SEC\.' -or $mod -match 'SecurityPosture') {
        return [pscustomobject]@{ FeatureId = 'readiness'; Label = 'Review in Readiness' }
    }
    return $null
}

function Get-WinCareDashboardSummaryCards {
    <#
    .SYNOPSIS
        Produces 4 truthful KPI cards across all 10 explicit product states:
        Not scanned, Collecting, Completed, Partial, Unavailable, Unsupported,
        Failed, Cancelled, Timed out, and Historical.
        Never claims Full coverage or None detected before evidence is collected.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [AllowNull()][object[]]$Rows = @(),
        [AllowNull()][object]$Response = $null,
        [string]$FeatureId = '',
        [switch]$IsCollecting
    )

    if ($IsCollecting) {
        return @(
            [PSCustomObject]@{ Label='Records'; Value='...'; Subtext='Collecting evidence'; Tone='Info' }
            [PSCustomObject]@{ Label='Findings / Alerts'; Value='Pending'; Subtext='Awaiting collection'; Tone='Info' }
            [PSCustomObject]@{ Label='Coverage'; Value='In progress'; Subtext='Querying local sources'; Tone='Info' }
            [PSCustomObject]@{ Label='Observation State'; Value='Collecting'; Subtext='Cancel available for reads'; Tone='Info' }
        )
    }

    $arr = @($Rows | Where-Object { $null -ne $_ })
    $respStatus = if ($null -ne $Response -and $null -ne $Response.PSObject.Properties['status']) { [string]$Response.status } else { '' }
    $elapsed = if ($null -ne $Response -and $null -ne $Response.PSObject.Properties['elapsedMs']) { "$($Response.elapsedMs) ms" } else { 'No run yet' }

    # Pre-scan / idle state: NEVER display "Full" coverage or "None detected"!
    if ($null -eq $Response -and $arr.Count -eq 0) {
        $sub = if ($FeatureId -eq 'favorites') { 'Navigation-only view' }
            elseif ($FeatureId -eq 'settings') { 'Local preferences' }
            else { 'Select Collect to observe' }
        return @(
            [PSCustomObject]@{ Label='Records'; Value='--'; Subtext='Not scanned yet'; Tone='Neutral' }
            [PSCustomObject]@{ Label='Findings / Alerts'; Value='Not scanned'; Subtext='Collect evidence first'; Tone='Neutral' }
            [PSCustomObject]@{ Label='Coverage'; Value='Not scanned'; Subtext='No sources queried'; Tone='Neutral' }
            [PSCustomObject]@{ Label='Observation State'; Value='Not scanned'; Subtext=$sub; Tone='Neutral' }
        )
    }

    # Terminal non-success states: NEVER imply system health or full coverage!
    if ($respStatus -in @('Failed','Unavailable','Unsupported','Cancelled','TimedOut')) {
        $displayState = if ($respStatus -eq 'TimedOut') { 'Timed out' } else { $respStatus }
        $tone = if ($respStatus -in @('Failed','Unavailable')) { 'Error' } else { 'Warning' }
        return @(
            [PSCustomObject]@{ Label='Records'; Value="$($arr.Count)"; Subtext='Incomplete result'; Tone=$tone }
            [PSCustomObject]@{ Label='Findings / Alerts'; Value='Unavailable'; Subtext="Collection $displayState"; Tone=$tone }
            [PSCustomObject]@{ Label='Coverage'; Value='Unavailable'; Subtext='Not verified'; Tone=$tone }
            [PSCustomObject]@{ Label='Observation State'; Value=$displayState; Subtext=$elapsed; Tone=$tone }
        )
    }

    $findingRows = @($arr | Where-Object { $_.Kind -match 'Finding|Error' })
    $findingCount = $findingRows.Count
    $highCount = @($findingRows | Where-Object { $_.State -in @('Critical','High') -or $_.Kind -eq 'Error' }).Count
    $coverageRows = @($arr | Where-Object { $_.Kind -eq 'Coverage' })
    $coverageGaps = @($coverageRows | Where-Object { $_.State -ne 'Complete' }).Count
    $isHist = ($FeatureId -eq 'history-data') -or (@($arr | Where-Object { $_.PSObject.Properties['IsHistorical'] -and $_.IsHistorical }).Count -gt 0)

    $card0 = [PSCustomObject]@{
        Label='Records'
        Value="$($arr.Count)"
        Subtext=if ($arr.Count -gt 0) { 'Loaded in view' } else { '0 records returned' }
        Tone=if ($arr.Count -gt 0) { 'Info' } else { 'Warning' }
    }

    $card1 = if ($arr.Count -eq 0) {
        [PSCustomObject]@{ Label='Findings / Alerts'; Value='No records'; Subtext='Empty output != healthy'; Tone='Warning' }
    } elseif ($findingCount -gt 0) {
        [PSCustomObject]@{
            Label='Findings / Alerts'
            Value="$findingCount"
            Subtext=if ($highCount -gt 0) { "$highCount high/critical or error" } else { 'Review selected evidence' }
            Tone=if ($highCount -gt 0) { 'Error' } else { 'Warning' }
        }
    } else {
        [PSCustomObject]@{ Label='Findings / Alerts'; Value='0 in scope'; Subtext='Within collected view only'; Tone='Ok' }
    }

    $card2 = if ($coverageGaps -gt 0) {
        [PSCustomObject]@{ Label='Coverage'; Value="$coverageGaps partial"; Subtext='Check coverage rows'; Tone='Warning' }
    } elseif ($coverageRows.Count -gt 0) {
        [PSCustomObject]@{ Label='Coverage'; Value='Complete'; Subtext="$($coverageRows.Count) source(s) checked"; Tone='Ok' }
    } elseif ($isHist) {
        [PSCustomObject]@{ Label='Coverage'; Value='Saved history'; Subtext='SQLite historical store'; Tone='Info' }
    } elseif ($respStatus -eq 'Partial') {
        [PSCustomObject]@{ Label='Coverage'; Value='Partial'; Subtext='Some sources unavailable'; Tone='Warning' }
    } elseif ($arr.Count -eq 0) {
        [PSCustomObject]@{ Label='Coverage'; Value='Unverified'; Subtext='No provider rows returned'; Tone='Warning' }
    } else {
        [PSCustomObject]@{ Label='Coverage'; Value='Observed'; Subtext='See row provenance'; Tone='Ok' }
    }

    $modeValue = if ($isHist) { 'Historical' }
        elseif ($respStatus -eq 'Partial') { 'Partial' }
        elseif ($respStatus -eq 'Completed') { 'Completed' }
        else { 'Live' }
    $modeTone = if ($isHist) { 'Info' } elseif ($respStatus -eq 'Partial') { 'Warning' } else { 'Ok' }
    $card3 = [PSCustomObject]@{ Label='Observation Mode'; Value=$modeValue; Subtext=$elapsed; Tone=$modeTone }

    return @($card0, $card1, $card2, $card3)
}

function Get-WinCareOverviewMetrics {
    <#
    .SYNOPSIS
        Extracts truthful, real-evidence visual bars (0-100%) from actual collected
        observations. Never fabricates measurements when evidence is absent.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [string]$FeatureId = '',
        [AllowNull()][object[]]$Rows = @(),
        [AllowNull()][object]$Response = $null
    )
    $meters = [System.Collections.Generic.List[object]]::new()
    $arr = @($Rows | Where-Object { $null -ne $_ })
    if ($arr.Count -eq 0) { return @() }
    $respStatus = [string](Get-WinCareSafeProp -Obj $Response -Name 'status')
    if ($respStatus -in @('Failed','Unavailable','Unsupported','Cancelled','TimedOut')) { return @() }

    if ($FeatureId -eq 'system') {
        foreach ($r in $arr) {
            $rKind = [string](Get-WinCareSafeProp -Obj $r -Name 'Kind')
            $rName = [string](Get-WinCareSafeProp -Obj $r -Name 'Name')
            $raw = Get-WinCareSafeProp -Obj $r -Name 'Raw'
            if ($rKind -eq 'System' -and $null -ne $raw) {
                $tot = Get-WinCareSafeProp -Obj $raw -Name 'TotalMemoryKiB'
                $free = Get-WinCareSafeProp -Obj $raw -Name 'FreeMemoryKiB'
                if ($null -ne $tot -and [double]$tot -gt 0 -and $null -ne $free) {
                    $usedPct = [math]::Round((([double]$tot - [double]$free) / [double]$tot) * 100.0, 1)
                    $freeG = [math]::Round(([double]$free / 1048576.0), 1)
                    $totG = [math]::Round(([double]$tot / 1048576.0), 1)
                    $tone = if ($usedPct -ge 90) { 'Error' } elseif ($usedPct -ge 78) { 'Warning' } else { 'Ok' }
                    $meters.Add([pscustomobject]@{ Label='Physical Memory (RAM)'; Percent=$usedPct; Caption="$usedPct% used ($freeG / $totG GiB free)"; Tone=$tone })
                }
            }
            elseif ($rKind -eq 'Volume' -and $null -ne $raw) {
                $totB = Get-WinCareSafeProp -Obj $raw -Name 'Bytes'
                $freeB = Get-WinCareSafeProp -Obj $raw -Name 'FreeBytes'
                if ($null -ne $totB -and [double]$totB -gt 0 -and $null -ne $freeB) {
                    $usedPct = [math]::Round((([double]$totB - [double]$freeB) / [double]$totB) * 100.0, 1)
                    $freeG = [math]::Round(([double]$freeB / 1GB), 1)
                    $totG = [math]::Round(([double]$totB / 1GB), 1)
                    $tone = if ($usedPct -ge 92) { 'Error' } elseif ($usedPct -ge 82) { 'Warning' } else { 'Ok' }
                    $meters.Add([pscustomobject]@{ Label="Local Disk $rName"; Percent=$usedPct; Caption="$usedPct% used ($freeG / $totG GiB free)"; Tone=$tone })
                }
            }
        }
    }
    elseif ($FeatureId -in @('diagnostics','scenario','run')) {
        $modRows = @($arr | Where-Object { [string](Get-WinCareSafeProp -Obj $_ -Name 'Kind') -eq 'Module result' })
        $usableMods = 0
        if ($modRows.Count -gt 0) {
            $fullMods = @($modRows | Where-Object {
                [string](Get-WinCareSafeProp -Obj $_ -Name 'State') -eq 'Completed' -and
                [string](Get-WinCareSafeProp -Obj $_ -Name 'Detail') -eq 'Complete'
            }).Count
            $usableMods = @($modRows | Where-Object {
                [string](Get-WinCareSafeProp -Obj $_ -Name 'State') -in @('Completed','Partial')
            }).Count
            $pct = [math]::Round(($fullMods / [double]$modRows.Count) * 100.0, 1)
            $tone = if ($fullMods -eq $modRows.Count) { 'Ok' } elseif ($usableMods -gt 0) { 'Warning' } else { 'Error' }
            $meters.Add([pscustomobject]@{ Label='Diagnostic Module Coverage'; Percent=$pct; Caption="$fullMods complete / $usableMods executed of $($modRows.Count) modules"; Tone=$tone })
        }
        if ($modRows.Count -eq 0 -or $usableMods -gt 0) {
            $findings = @($arr | Where-Object { [string](Get-WinCareSafeProp -Obj $_ -Name 'Kind') -eq 'Finding' })
            $hi = @($findings | Where-Object { [string](Get-WinCareSafeProp -Obj $_ -Name 'State') -in @('Critical','High') }).Count
            $med = @($findings | Where-Object { [string](Get-WinCareSafeProp -Obj $_ -Name 'State') -eq 'Medium' }).Count
            $low = @($findings | Where-Object { [string](Get-WinCareSafeProp -Obj $_ -Name 'State') -in @('Low','Info','Informational') }).Count
            # Monotonic severity indicator (never shrinks when more findings are added)
            $fPct = if ($hi -gt 0) { 100.0 } elseif ($med -gt 0) { 60.0 } elseif ($low -gt 0) { 25.0 } else { 0.0 }
            $fTone = if ($hi -gt 0) { 'Error' } elseif ($med -gt 0) { 'Warning' } elseif ($findings.Count -gt 0) { 'Info' } else { 'Ok' }
            $meters.Add([pscustomobject]@{ Label='Diagnostic Findings Breakdown'; Percent=$fPct; Caption="High/Crit: $hi | Medium: $med | Low/Info: $low"; Tone=$fTone })
        }
    }
    elseif ($FeatureId -eq 'dashboard') {
        $engRow = $arr | Where-Object { [string](Get-WinCareSafeProp -Obj $_ -Name 'Kind') -eq 'Engine' } | Select-Object -First 1
        if ($null -ne $engRow) {
            $eState = [string](Get-WinCareSafeProp -Obj $engRow -Name 'State')
            $eName = [string](Get-WinCareSafeProp -Obj $engRow -Name 'Name')
            $ok = $eState -eq 'Passed'
            $meters.Add([pscustomobject]@{ Label='Engine Verification'; Percent=if($ok){100}else{0}; Caption="$eName -- $eState"; Tone=if($ok){'Ok'}else{'Error'} })
        }
        $histRows = @($arr | Where-Object {
            [string](Get-WinCareSafeProp -Obj $_ -Name 'Kind') -notin @('Engine','Preferences','Overview','Restriction') -and
            [string](Get-WinCareSafeProp -Obj $_ -Name 'Id') -ne 'db-summary'
        })
        $dbSummary = $arr | Where-Object { [string](Get-WinCareSafeProp -Obj $_ -Name 'Id') -eq 'db-summary' } | Select-Object -First 1
        $histCaption = if ($null -ne $dbSummary) { [string](Get-WinCareSafeProp -Obj $dbSummary -Name 'Detail') } elseif ($histRows.Count -gt 0) { "$($histRows.Count) recent stored run(s) loaded" } else { 'No stored diagnostic runs yet -- run System Health or Quick Scan' }
        $meters.Add([pscustomobject]@{ Label='Historical Store Activity'; Percent=if($histRows.Count -gt 0){100}else{0}; Caption=$histCaption; Tone='Info' })
    }

    return $meters.ToArray()
}

function Get-WinCareFeatureGuidanceBanner {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$FeatureId,
        [bool]$IsElevated = $false
    )
    switch ($FeatureId) {
        'windows-services' {
            if ($IsElevated) {
                return [pscustomobject]@{ Kind='Info'; Text='Elevated session: eligible standalone Local Service changes can be previewed and explicitly approved. Protected and dependent services remain blocked.' }
            }
            return [pscustomobject]@{ Kind='Warn'; Text='Standard user session: Windows services are read-only here. Start WinCare as Administrator to preview or apply eligible standalone service changes.' }
        }
        'management' {
            return [pscustomobject]@{ Kind='Info'; Text='Catalog-only reference view: lists customization and application definitions without modifying Windows state. Qualified actions live under Management & Cleanup.' }
        }
        'maintenance' {
            return [pscustomobject]@{ Kind='Warn'; Text='Governed maintenance scope: only qualified low-risk LSDR actions (e.g., DNS cache flush, scoped temp cleanup) can advance to approval. Unqualified/high-risk repairs remain restricted.' }
        }
        'cleanup-review' {
            return [pscustomobject]@{ Kind='Info'; Text='Safe cleanup boundary: reviews exact generated pytest, CPython bytecode, and TypeScript incremental caches only. Items move to reversible quarantine before any permanent deletion.' }
        }
        'temporary-files' {
            return [pscustomobject]@{ Kind='Info'; Text='Scoped temporary-file review: direct .tmp files under user Temp aged 48+ hours (<= 32 MiB) only. Requires explicit preview and approval.' }
        }
        'action-preview' {
            return [pscustomobject]@{ Kind='Warn'; Text='Step 1 of 2 (Preview): no system changes occur here. Inspect exact target identity and proposed effect, then choose Review approval to proceed.' }
        }
        'action-apply' {
            return [pscustomobject]@{ Kind='Warn'; Text='Step 2 of 2 (Governed Execution): approvals are single-use, expire in 5 minutes, verify fresh target identity, write hash-chained audit records, and store DPAPI recovery custody.' }
        }
        default { return $null }
    }
}

function Get-WinCareNavigationGroupName {
    param([Parameter(Mandatory)][string]$FeatureId)
    switch ($FeatureId) {
        {$_ -in @('dashboard','favorites')} { return 'Home' }
        {$_ -in @('system','diagnostics','scenario','diagnostic-catalog','resources','readiness')} { return 'Health & Diagnostics' }
        {$_ -in @('inventory','search','history','watch','projects','project-packages','record','script-inspection')} { return 'Investigations' }
        {$_ -in @('network','port','connections','srum')} { return 'Network & Usage' }
        {$_ -in @('startup-items','scheduled-tasks','windows-services','applications','workspace','cleanup-review','temporary-files','windows-settings','maintenance')} { return 'Management & Cleanup' }
        {$_ -in @('history-data','runs','run','baseline','compare-runs','open-snapshot','compare')} { return 'History & Data' }
        {$_ -in @('action-history','action-preview','action-apply')} { return 'Audit & Recovery' }
        default { return 'Settings & Engine' }
    }
}

Export-ModuleMember -Function ConvertTo-WinCareRecordRow,ConvertTo-WinCareRows,Filter-WinCareRows,Get-WinCareColumnProfile,
    Format-WinCareStructuredEvidence,Get-WinCareFindingInvestigationTarget,Get-WinCareDashboardSummaryCards,
    Get-WinCareOverviewMetrics,Get-WinCareFeatureGuidanceBanner,Get-WinCareNavigationGroupName
