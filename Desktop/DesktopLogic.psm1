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

$script:WinCareHistoricalFeatureIds = @('history-data','runs','run','compare-runs','open-snapshot','compare')

function ConvertTo-WinCareRows {
    [CmdletBinding()]
    param([object]$Response)
    if ($null -eq $Response -or $null -eq $Response.result) { return }
    $featProp = $Response.PSObject.Properties['feature']
    $featId = if ($null -ne $featProp -and $null -ne $featProp.Value) { [string]$featProp.Value } else { '' }
    $forceHistorical = ($featId -in $script:WinCareHistoricalFeatureIds)

    $emit = {
        param([object]$RowObj)
        if ($null -eq $RowObj) { return }
        if ($forceHistorical -and $RowObj.PSObject.Properties['IsHistorical']) {
            $RowObj.IsHistorical = $true
        }
        $RowObj
    }

    if ($featId -eq 'package') {
        foreach ($name in @('ExecutionMode','Release','Profile','SourceCommit','Contract','InspectorSchema','HashStatus','SignatureStatus','AllSignedReady')) {
            $prop = $Response.result.PSObject.Properties[$name]
            if ($null -eq $prop) { continue }
            $valStr = [string]$prop.Value
            & $emit ([pscustomobject]@{
                Kind='Package'; Name=$name; Source='LSDR'; State=$valStr; Detail=$null; Id=$name
                ObservedUtc=$null; Risk=$null; SeverityLevel=(Resolve-WinCareSeverityLevel -Kind 'Package' -State $valStr -Risk '')
                IsHistorical=$false; Raw=$Response.result
            })
        }
        return
    }
    $packet = $Response.result
    if ($packet.PSObject.Properties['provider']) {
        foreach ($entry in @($packet.coverage)) {
            if ($null -eq $entry) { continue }
            & $emit (ConvertTo-WinCareRecordRow -Entry ([pscustomobject]@{Kind='Coverage';Name=$entry.Source;Detail=$entry.Message;Status=$entry.Status;Evidence=$entry}) -Origin $packet.provider)
        }
        foreach ($entry in @($packet.records)) {
            if ($null -eq $entry) { continue }
            & $emit (ConvertTo-WinCareRecordRow -Entry $entry -Origin $packet.provider)
        }
        return
    }

    $extension = $packet.extensions.inspector
    foreach ($key in @('query','host')) {
        $field = $extension.PSObject.Properties[$key]
        if ($field -and $field.Value) {
            & $emit ([pscustomobject]@{Kind='Scope';Name=$key;Source='LSDR';State='';Detail='';Id=$key;ObservedUtc=$null;Risk=$null;SeverityLevel='Info';IsHistorical=$forceHistorical;Raw=$field.Value})
        }
    }
    foreach ($entry in @($extension.coverage)) {
        if ($null -eq $entry) { continue }
        & $emit ([pscustomobject]@{Kind='Coverage';Name=$entry.Source;Source='LSDR';State=$entry.Status;Detail=$entry.Message;Id=$entry.Source;ObservedUtc=$null;Risk=$null;SeverityLevel=(Resolve-WinCareSeverityLevel -Kind 'Coverage' -State ([string]$entry.Status) -Risk '');IsHistorical=$forceHistorical;Raw=$entry})
    }
    foreach ($entry in @($packet.errors)) {
        if ($null -eq $entry) { continue }
        & $emit ([pscustomobject]@{Kind='Error';Name=$entry.code;Source='LSDR';State='Unavailable';Detail=$entry.message;Id=$entry.code;ObservedUtc=$null;Risk='High';SeverityLevel='Error';IsHistorical=$forceHistorical;Raw=$entry})
    }
    foreach ($entry in @($packet.findings)) {
        if ($null -eq $entry) { continue }
        & $emit ([pscustomobject]@{Kind='Finding';Name=$entry.title;Source='LSDR';State=$entry.severity;Detail=$entry.summary;Id=$entry.findingId;ObservedUtc=$null;Risk=$entry.severity;SeverityLevel=(Resolve-WinCareSeverityLevel -Kind 'Finding' -State ([string]$entry.severity) -Risk ([string]$entry.severity));IsHistorical=$forceHistorical;Raw=$entry})
    }
    $sections = [ordered]@{srum='SRUM totals';comparison='Comparison';exports='Report files';inspection='Inspection details';
        resources='Sample summary';dashboard='Overview';applications='Application family';projects='Project attribution';projectPorts='Project port';
        terminals='Terminal';serviceRestarts='Service restart';repetitions='Repeated execution';relationships='Relationship';contextRecords='Context record'}
    foreach ($key in $sections.Keys) {
        $property = $extension.data.PSObject.Properties[$key]
        if ($property -and $property.Value) {
            foreach ($entry in @($property.Value)) { & $emit (ConvertTo-WinCareRecordRow -Entry $entry -Label $sections[$key]) }
        }
    }
    $comparison = $extension.data.PSObject.Properties['comparison']
    if ($comparison -and $comparison.Value) {
        foreach ($change in @($comparison.Value.Changes)) { & $emit (ConvertTo-WinCareRecordRow -Entry $change -Label 'Snapshot change') }
    }
    $records = $extension.data.PSObject.Properties['records']
    if ($records) { foreach ($entry in @($records.Value)) { & $emit (ConvertTo-WinCareRecordRow -Entry $entry) } }
    foreach ($entry in @($packet.metrics)) { & $emit (ConvertTo-WinCareRecordRow -Entry $entry -Label 'Metric') }
    foreach ($entry in @($extension.evidence)) { & $emit (ConvertTo-WinCareRecordRow -Entry $entry -Label 'Evidence') }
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
        [ValidateSet('Structured','Compact','Detailed')][string]$ViewMode = 'Structured',
        [string]$TemplateName = '',
        [hashtable]$Feature = $null
    )

    if ($ViewMode -eq 'Detailed') {
        return $script:WinCareColumnTemplates['GenericFallback']
    }
    if ($TemplateName -and $script:WinCareColumnTemplates.ContainsKey($TemplateName)) {
        return $script:WinCareColumnTemplates[$TemplateName]
    }
    if ($null -ne $Feature -and $Feature.ContainsKey('ColumnTemplate') -and $Feature['ColumnTemplate']) {
        $featTpl = [string]$Feature['ColumnTemplate']
        if ($script:WinCareColumnTemplates.ContainsKey($featTpl)) {
            return $script:WinCareColumnTemplates[$featTpl]
        }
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
            $dataQuality = Get-WinCareSafeProp -Obj $raw -Name 'dataQuality'
            $extensions = Get-WinCareSafeProp -Obj $raw -Name 'extensions'
            $assertionType = if (($null -ne $extensions) -and ($null -ne $extensions.PSObject.Properties['assertionType'])) { [string]$extensions.assertionType } else { '' }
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
                $qualityText = if ($dataQuality) { "  |  Data quality: $dataQuality" } else { '' }
                $assertionText = if ($assertionType) { "  |  Assertion: $assertionType" } else { '' }
                $null = $sb.AppendLine("Evidence Quality:$qualityText$assertionText")
                $null = $alreadyShown.Add('severity'); $null = $alreadyShown.Add('confidence')
                if ($dataQuality) { $null = $alreadyShown.Add('dataQuality') }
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
            $actionMode = Get-WinCareSafeProp -Obj $raw -Name 'actionMode'
            $target = Get-WinCareSafeProp -Obj $raw -Name 'target'
            $benefit = Get-WinCareSafeProp -Obj $raw -Name 'expectedBenefit'
            $prereqs = Get-WinCareSafeProp -Obj $raw -Name 'prerequisites'
            $support = Get-WinCareSafeProp -Obj $raw -Name 'supportingEvidence'
            $related = Get-WinCareSafeProp -Obj $raw -Name 'relatedFindingTitles'
            $reversibility = Get-WinCareSafeProp -Obj $raw -Name 'reversibility'
            $null = $sb.AppendLine('')
            $null = $sb.AppendLine("Action Availability: $(if($avail){$avail}else{'Guidance'})  |  Action Mode: $(if($actionMode){$actionMode}else{'Guidance'})  |  Remediation ID: $(if($remId){$remId}else{'None (manual investigation guidance)'})")
            if ($target) { $null = $sb.AppendLine("Actual Target: $target") }
            if ($related -and @($related).Count -gt 1) { $null = $sb.AppendLine("Related Findings: $((@($related) -join '; '))") }
            if ($rationale) { $null = $sb.AppendLine("Guidance / Rationale: $rationale") }
            if ($benefit) { $null = $sb.AppendLine("Expected Benefit: $benefit") }
            if ($prereqs) { $null = $sb.AppendLine("Risk / Prerequisites: $(Format-WinCareValueText -Val $prereqs -TimeFormat $TimeFormat)") }
            if ($support) { $null = $sb.AppendLine("Supporting Evidence: $(Format-WinCareValueText -Val $support -TimeFormat $TimeFormat)") }
            if ($reversibility) { $null = $sb.AppendLine("Reversibility: $reversibility") }
            if ($blocked) { $null = $sb.AppendLine("Restriction / Blocker: $blocked") }
            if ($verif) { $null = $sb.AppendLine("Post-Check Verification: $verif") }
            foreach ($k in @('availability','rationale','blockedReason','remediationId','verification','actionMode','target','expectedBenefit','prerequisites','supportingEvidence','relatedFindingTitles','reversibility')) { $null = $alreadyShown.Add($k) }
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
    $targetKey = [string](Get-WinCareSafeProp -Obj $raw -Name 'targetKey')
    $findingId = [string](Get-WinCareSafeProp -Obj $raw -Name 'findingId')
    if (-not $findingId -and $Row.PSObject.Properties['Id'] -and $Row.Id) { $findingId = [string]$Row.Id }
    $obsUtc = [string](Get-WinCareSafeProp -Obj $Row -Name 'ObservedUtc')
    if (-not $obsUtc) { $obsUtc = [string](Get-WinCareSafeProp -Obj $raw -Name 'observedUtc') }
    $isHist = [bool](Get-WinCareSafeProp -Obj $Row -Name 'IsHistorical')
    $evIds = @(Get-WinCareSafeProp -Obj $raw -Name 'evidenceIds' | Where-Object { $null -ne $_ -and [string]$_ -ne '' } | ForEach-Object { [string]$_ })
    if ($evIds.Count -eq 0 -and $findingId) { $evIds = @($findingId) }

    $targetId = ''; $label = ''; $entityType = if ($cat) { $cat } else { 'Finding' }
    if ($rule -match '^SVC\.' -or $cat -eq 'Services') {
        $targetId = 'windows-services'; $label = 'Investigate in Windows services'; $entityType = 'Service'
    }
    elseif ($cat -in @('CPU','Memory') -or $rule -match '^(CPU|MEM)\.' -or $mod -match 'CpuKernel|MemoryPressure') {
        $targetId = 'resources'; $label = 'Investigate in Resources'; $entityType = 'Resource'
    }
    elseif ($cat -eq 'ProcessService' -or $rule -match '^PROC\.' -or $mod -match 'ProcessService') {
        $targetId = 'inventory'; $label = 'Investigate in Processes & startup'; $entityType = 'Process'
    }
    elseif ($cat -eq 'Network' -or $rule -match '^NET\.|^PORT\.' -or $mod -match 'NetworkDns|PortsConnections') {
        $targetId = 'network'; $label = 'Investigate in Network'; $entityType = 'Network'
    }
    elseif ($cat -eq 'Disk' -or $rule -match '^DISK\.' -or $mod -match 'DiskHealth') {
        $targetId = 'system'; $label = 'Inspect in System health'; $entityType = 'Disk'
    }
    elseif ($cat -in @('EventCrash','Driver') -or $rule -match '^(EVT|DRV)\.' -or $mod -match 'EventCrash|DriverPnp') {
        $targetId = 'history'; $label = 'Investigate in History & terminals'; $entityType = 'Event'
    }
    elseif ($cat -eq 'Update' -or $rule -match '^UPD\.' -or $mod -match 'WindowsUpdate') {
        $targetId = 'maintenance'; $label = 'Review in Maintenance & repair'; $entityType = 'Update'
    }
    elseif ($cat -eq 'Security' -or $rule -match '^SEC\.' -or $mod -match 'SecurityPosture') {
        $targetId = 'readiness'; $label = 'Review in Readiness'; $entityType = 'Security'
    }
    else { return $null }

    $filterHint = if ($targetKey -and $targetKey.Length -le 80) { $targetKey } else { '' }
    return [pscustomobject]@{
        FeatureId      = $targetId
        Label          = $label
        EntityType     = $entityType
        EntityId       = if ($targetKey) { $targetKey } elseif ($findingId) { $findingId } else { [string]$Row.Name }
        FilterHint     = $filterHint
        ObservationRef = if ($findingId) { $findingId } else { $rule }
        EvidenceRefs   = $evIds
        ObservedAtUtc  = $obsUtc
        ScopeSummary   = [string]$Row.Name
        IsHistorical   = $isHist
    }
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
        [string]$Family = '',
        [switch]$IsCollecting
    )

    $lbl0 = 'Records'; $lbl1 = 'Findings / Alerts'; $lbl2 = 'Coverage'; $lbl3Idle = 'Observation State'; $lbl3Done = 'Observation Mode'
    switch ($Family) {
        'DiagnosticWorkbench'        { $lbl0 = 'Signals / Checks'; $lbl1 = 'Findings / Alerts'; $lbl2 = 'Source Coverage'; $lbl3Idle = 'Scan State'; $lbl3Done = 'Scan Mode' }
        'TelemetryMonitor'           { $lbl0 = 'Telemetry Rows'; $lbl1 = 'Resource Alerts'; $lbl2 = 'Sensor Coverage'; $lbl3Idle = 'Sample State'; $lbl3Done = 'Sample Mode' }
        'ManagementConsole'          { $lbl0 = 'Managed Targets'; $lbl1 = 'Alerts / Blocks'; $lbl2 = 'Target Coverage'; $lbl3Idle = 'Inspection State'; $lbl3Done = 'Target Mode' }
        'HistoryComparisonWorkspace' { $lbl0 = 'Stored Records'; $lbl1 = 'Saved Findings'; $lbl2 = 'Store Coverage'; $lbl3Idle = 'History State'; $lbl3Done = 'Observation Mode' }
        'GovernedActionAndSettings'  { $lbl0 = 'Records / Plans'; $lbl1 = 'Risks / Errors'; $lbl2 = 'Verification'; $lbl3Idle = 'Control State'; $lbl3Done = 'Control Mode' }
    }

    if ($IsCollecting) {
        return @(
            [PSCustomObject]@{ Label=$lbl0; Value='...'; Subtext='Collecting evidence'; Tone='Info' }
            [PSCustomObject]@{ Label=$lbl1; Value='Pending'; Subtext='Awaiting collection'; Tone='Info' }
            [PSCustomObject]@{ Label=$lbl2; Value='In progress'; Subtext='Querying local sources'; Tone='Info' }
            [PSCustomObject]@{ Label=$lbl3Idle; Value='Collecting'; Subtext='Cancel available for reads'; Tone='Info' }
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
            [PSCustomObject]@{ Label=$lbl0; Value='--'; Subtext='Not scanned yet'; Tone='Neutral' }
            [PSCustomObject]@{ Label=$lbl1; Value='Not scanned'; Subtext='Collect evidence first'; Tone='Neutral' }
            [PSCustomObject]@{ Label=$lbl2; Value='Not scanned'; Subtext='No sources queried'; Tone='Neutral' }
            [PSCustomObject]@{ Label=$lbl3Idle; Value='Not scanned'; Subtext=$sub; Tone='Neutral' }
        )
    }

    # Terminal non-success states: NEVER imply system health or full coverage!
    if ($respStatus -in @('Failed','Unavailable','Unsupported','Cancelled','TimedOut')) {
        $displayState = if ($respStatus -eq 'TimedOut') { 'Timed out' } else { $respStatus }
        $tone = if ($respStatus -in @('Failed','Unavailable')) { 'Error' } else { 'Warning' }
        return @(
            [PSCustomObject]@{ Label=$lbl0; Value="$($arr.Count)"; Subtext='Incomplete result'; Tone=$tone }
            [PSCustomObject]@{ Label=$lbl1; Value='Unavailable'; Subtext="Collection $displayState"; Tone=$tone }
            [PSCustomObject]@{ Label=$lbl2; Value='Unavailable'; Subtext='Not verified'; Tone=$tone }
            [PSCustomObject]@{ Label=$lbl3Idle; Value=$displayState; Subtext=$elapsed; Tone=$tone }
        )
    }

    $findingRows = @($arr | Where-Object { $_.Kind -match 'Finding|Error' })
    $findingCount = $findingRows.Count
    $highCount = @($findingRows | Where-Object { $_.State -in @('Critical','High') -or $_.Kind -eq 'Error' }).Count
    $coverageRows = @($arr | Where-Object { $_.Kind -eq 'Coverage' })
    $coverageGaps = @($coverageRows | Where-Object { $_.State -ne 'Complete' }).Count
    $isHist = ($FeatureId -in $script:WinCareHistoricalFeatureIds) -or (@($arr | Where-Object { $_.PSObject.Properties['IsHistorical'] -and $_.IsHistorical }).Count -gt 0)

    $card0 = [PSCustomObject]@{
        Label=$lbl0
        Value="$($arr.Count)"
        Subtext=if ($arr.Count -gt 0) { 'Loaded in view' } else { '0 records returned' }
        Tone=if ($arr.Count -gt 0) { 'Info' } else { 'Warning' }
    }

    $card1 = if ($arr.Count -eq 0) {
        [PSCustomObject]@{ Label=$lbl1; Value='No records'; Subtext='Empty output != healthy'; Tone='Warning' }
    } elseif ($findingCount -gt 0) {
        [PSCustomObject]@{
            Label=$lbl1
            Value="$findingCount"
            Subtext=if ($highCount -gt 0) { "$highCount high/critical or error" } else { 'Review selected evidence' }
            Tone=if ($highCount -gt 0) { 'Error' } else { 'Warning' }
        }
    } else {
        [PSCustomObject]@{ Label=$lbl1; Value='0 in scope'; Subtext='Within collected view only'; Tone='Ok' }
    }

    $card2 = if ($coverageGaps -gt 0) {
        [PSCustomObject]@{ Label=$lbl2; Value="$coverageGaps partial"; Subtext='Check coverage rows'; Tone='Warning' }
    } elseif ($coverageRows.Count -gt 0) {
        [PSCustomObject]@{ Label=$lbl2; Value='Complete'; Subtext="$($coverageRows.Count) source(s) checked"; Tone='Ok' }
    } elseif ($isHist) {
        [PSCustomObject]@{ Label=$lbl2; Value='Saved history'; Subtext='SQLite historical store'; Tone='Info' }
    } elseif ($respStatus -eq 'Partial') {
        [PSCustomObject]@{ Label=$lbl2; Value='Partial'; Subtext='Some sources unavailable'; Tone='Warning' }
    } elseif ($arr.Count -eq 0) {
        [PSCustomObject]@{ Label=$lbl2; Value='Unverified'; Subtext='No provider rows returned'; Tone='Warning' }
    } else {
        [PSCustomObject]@{ Label=$lbl2; Value='Observed'; Subtext='See row provenance'; Tone='Ok' }
    }

    $modeValue = if ($isHist) { 'Historical' }
        elseif ($respStatus -eq 'Partial') { 'Partial' }
        elseif ($respStatus -eq 'Completed') { 'Completed' }
        else { 'Live' }
    $modeTone = if ($isHist) { 'Info' } elseif ($respStatus -eq 'Partial') { 'Warning' } else { 'Ok' }
    $card3 = [PSCustomObject]@{ Label=$lbl3Done; Value=$modeValue; Subtext=$elapsed; Tone=$modeTone }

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
    elseif ($FeatureId -eq 'resources') {
        foreach ($r in $arr) {
            $raw = Get-WinCareSafeProp -Obj $r -Name 'Raw'
            if ($null -eq $raw) { continue }
            $mid = [string](Get-WinCareSafeProp -Obj $raw -Name 'metricId')
            $mval = Get-WinCareSafeProp -Obj $raw -Name 'value'
            $munit = [string](Get-WinCareSafeProp -Obj $raw -Name 'unit')
            if ($mid -and $null -ne $mval -and $munit -in @('%','percent','Percent')) {
                $pctVal = 0.0
                if ([double]::TryParse([string]$mval, [ref]$pctVal)) {
                    $pctVal = [math]::Round([math]::Min(100.0, [math]::Max(0.0, $pctVal)), 1)
                    $tone = if ($pctVal -ge 90) { 'Error' } elseif ($pctVal -ge 75) { 'Warning' } else { 'Ok' }
                    $lbl = if ($r.Name) { [string]$r.Name } else { $mid }
                    $meters.Add([pscustomobject]@{ Label=$lbl; Percent=$pctVal; Caption="$pctVal% measured ($mid)"; Tone=$tone })
                }
            }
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
    param(
        [Parameter(Mandatory)][string]$FeatureId,
        [hashtable]$Feature = $null
    )
    if ($null -ne $Feature -and $Feature.ContainsKey('Group') -and -not [string]::IsNullOrWhiteSpace([string]$Feature['Group'])) {
        return [string]$Feature['Group']
    }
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

function Resolve-WinCareWorkspaceLayout {
    <#
    .SYNOPSIS
        Composes declarative workspace visibility, adaptive inspector tabs, and action
        semantics from the unified feature catalog and presentation family registry.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][hashtable]$Feature,
        [hashtable]$Catalog = $null,
        [bool]$IsElevated = $false
    )

    $fid = [string]$Feature['Id']
    $familyName = if ($Feature.ContainsKey('Family') -and $Feature['Family']) { [string]$Feature['Family'] } else { 'InvestigationExplorer' }
    $familyDef = $null
    if ($null -ne $Catalog -and $Catalog.ContainsKey('PresentationFamilies') -and $Catalog.PresentationFamilies.ContainsKey($familyName)) {
        $familyDef = $Catalog.PresentationFamilies[$familyName]
    }

    $components = @(if ($Feature.ContainsKey('Components') -and $Feature['Components']) {
        $Feature['Components'] | ForEach-Object { [string]$_ }
    }
    elseif ($null -ne $familyDef -and $familyDef.ContainsKey('DefaultComponents')) {
        $familyDef['DefaultComponents'] | ForEach-Object { [string]$_ }
    }
    else {
        'SummaryCards','FilterToolbar','ResultsGrid','EvidenceInspector'
    })
    $compSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($c in $components) { $null = $compSet.Add($c) }

    $actions = @(if ($Feature.ContainsKey('Actions') -and $Feature['Actions']) {
        $Feature['Actions'] | ForEach-Object { [string]$_ }
    } else { 'Collect' })

    $inspectorTabs = @(if ($null -ne $familyDef -and $familyDef.ContainsKey('InspectorTabs')) {
        $familyDef['InspectorTabs'] | ForEach-Object { [string]$_ }
    } else { 'Summary','Provenance','RawJson' })

    $safetyClass = if ($Feature.ContainsKey('SafetyClass') -and $Feature['SafetyClass']) { [string]$Feature['SafetyClass'] } else { 'ReadOnly' }
    $primaryLabel = if ($Feature.ContainsKey('PrimaryActionLabel') -and $Feature['PrimaryActionLabel']) { [string]$Feature['PrimaryActionLabel'] } else { 'Collect' }
    $columnTpl = if ($Feature.ContainsKey('ColumnTemplate') -and $Feature['ColumnTemplate']) { [string]$Feature['ColumnTemplate'] } else { 'GenericFallback' }
    $supportsExport = if ($Feature.ContainsKey('SupportsExport')) { [bool]$Feature['SupportsExport'] } else { $compSet.Contains('ExportPanel') }
    $supportsHistory = if ($Feature.ContainsKey('SupportsHistory')) { [bool]$Feature['SupportsHistory'] } else { $false }

    $guidance = Get-WinCareFeatureGuidanceBanner -FeatureId $fid -IsElevated $IsElevated
    if ($null -eq $guidance -and $safetyClass -in @('GovernedWrite','ElevatedGovernedWrite','PreviewOnly') -and $compSet.Contains('GuidanceBanner')) {
        $guidance = [pscustomobject]@{
            Kind = 'Info'
            Text = 'Read-only inspection by default. Any state-changing action requires explicit target preview and separate approval.'
        }
    }

    $safetyLabel = switch ($safetyClass) {
        'ReadOnly'              { 'Read-only observation' }
        'CatalogOnly'           { 'Catalog reference only' }
        'HistoricalReadOnly'    { 'Historical read-only' }
        'LocalPreferences'      { 'Local preferences' }
        'PreviewOnly'           { 'Preview only (Step 1 of 2)' }
        'GovernedWrite'         { 'Read-only default | Governed action' }
        'ElevatedGovernedWrite' { 'Admin + Governed action' }
        default                 { $safetyClass }
    }
    $evidenceHeight = switch ($familyName) {
        'DiagnosticWorkbench'       { 166 }
        'GovernedActionAndSettings' { if ($fid -eq 'settings') { 104 } else { 166 } }
        default                     { 148 }
    }

    [pscustomobject]@{
        FeatureId             = $fid
        Family                = $familyName
        FamilyDisplayName     = if ($null -ne $familyDef -and $familyDef.ContainsKey('DisplayName')) { [string]$familyDef['DisplayName'] } else { $familyName }
        SafetyClass           = $safetyClass
        SafetyBadgeText       = $safetyLabel
        EvidencePanelHeight   = $evidenceHeight
        IsReadOnly            = ($safetyClass -in @('ReadOnly','CatalogOnly','HistoricalReadOnly','LocalPreferences'))
        PrimaryActionLabel    = $primaryLabel
        ColumnTemplate        = $columnTpl
        Components            = $components
        Actions               = $actions
        InspectorTabs         = $inspectorTabs
        ShowDashboardQuickBar = $compSet.Contains('GuidedWorkflowBar')
        ShowSettingsPanel     = $compSet.Contains('SettingsEditor')
        ShowHistoryBar        = $compSet.Contains('HistoryToolbar')
        ShowFavoritesBar      = $compSet.Contains('FavoritesToolbar')
        ShowVisualMeters      = $compSet.Contains('VisualMeters')
        ShowContextBanner     = $compSet.Contains('ContextBanner')
        ShowExportPanel       = $supportsExport
        SupportsExport        = $supportsExport
        SupportsHistory       = $supportsHistory
        GuidanceBanner        = $guidance
    }
}

function Format-WinCareEvidenceProvenance {
    <#
    .SYNOPSIS
        Formats the Provenance & Coverage tab of the Adaptive Evidence Inspector:
        freshness, Live vs Historical mode, source provider, coverage quality,
        and authorization/safety boundaries.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()][object]$Row,
        [AllowNull()][object]$Response = $null,
        [hashtable]$Feature = $null,
        [ValidateSet('Local','UTC')][string]$TimeFormat = 'Local'
    )

    if ($null -eq $Row) { return 'Select a row above to inspect provenance, freshness, coverage quality, and safety boundaries.' }
    $sb = [System.Text.StringBuilder]::new()
    $isHist = ($Row.PSObject.Properties['IsHistorical'] -and [bool]$Row.IsHistorical)
    $obsUtc = if ($Row.PSObject.Properties['ObservedUtc'] -and $Row.ObservedUtc) { [string]$Row.ObservedUtc } else { '' }
    $raw = if ($Row.PSObject.Properties['Raw']) { $Row.Raw } else { $Row }
    if (-not $obsUtc -and $null -ne $raw) {
        foreach ($tk in @('ObservedUtc','observedUtc','timestampUtc','completedAtUtc','RecordedUtc','CreatedUtc')) {
            $tv = Get-WinCareSafeProp -Obj $raw -Name $tk
            if ($tv) { $obsUtc = [string]$tv; break }
        }
    }

    $null = $sb.AppendLine("=== Provenance & Coverage: $($Row.Name) ===")
    $null = $sb.AppendLine("Record Kind: $($Row.Kind)  |  Record ID: $(if($Row.Id){$Row.Id}else{'(unassigned)'})")
    $null = $sb.AppendLine("Source Provider: $($Row.Source)  |  Observed Status: $(if($Row.State){$Row.State}else{'Observed'})")
    $null = $sb.AppendLine("Observation Semantics: $(if($isHist){'Historical Snapshot (Read-Only -- re-collect live before acting)'}else{'Live / Current Session Observation'})")

    if ($obsUtc) {
        $dto = [datetimeoffset]::MinValue
        if ([datetimeoffset]::TryParse($obsUtc, [ref]$dto)) {
            $ageMin = [math]::Round(([datetimeoffset]::UtcNow - $dto.ToUniversalTime()).TotalMinutes, 1)
            if ($TimeFormat -eq 'UTC') {
                $null = $sb.AppendLine("Observed Timestamp (UTC):   $($dto.ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss'))Z  (age: $ageMin min)")
                $null = $sb.AppendLine("Observed Timestamp (Local): $($dto.ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz'))")
            }
            else {
                $null = $sb.AppendLine("Observed Timestamp (Local): $($dto.ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz'))  (age: $ageMin min)")
                $null = $sb.AppendLine("Observed Timestamp (UTC):   $($dto.ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss'))Z")
            }
        }
        else {
            $null = $sb.AppendLine("Observed Timestamp: $obsUtc")
        }
    }
    else {
        $null = $sb.AppendLine('Observed Timestamp: Session-scoped (no per-record UTC timestamp emitted by collector)')
    }

    if ($null -ne $Feature) {
        $fam = if ($Feature.ContainsKey('Family')) { [string]$Feature['Family'] } else { 'Standard' }
        $sc = if ($Feature.ContainsKey('SafetyClass')) { [string]$Feature['SafetyClass'] } else { 'ReadOnly' }
        $rt = if ($Feature.ContainsKey('Route')) { [string]$Feature['Route'] } else { '' }
        $null = $sb.AppendLine('')
        $null = $sb.AppendLine("Catalog Feature: $($Feature['Id'])  |  Route: $rt  |  Family: $fam")
        $null = $sb.AppendLine("Safety Boundary: $sc  |  Exportable: $(if($Feature.ContainsKey('SupportsExport') -and $Feature['SupportsExport']){'Yes (ShareSafe)'}else{'Restricted/No'})")
    }

    if ($null -ne $Response) {
        $rStatus = [string](Get-WinCareSafeProp -Obj $Response -Name 'status')
        $rMs = Get-WinCareSafeProp -Obj $Response -Name 'elapsedMs'
        $rMsg = [string](Get-WinCareSafeProp -Obj $Response -Name 'message')
        $null = $sb.AppendLine('')
        $null = $sb.AppendLine("Response Status: $(if($rStatus){$rStatus}else{'Unknown'})  |  Elapsed: $(if($null -ne $rMs){"$rMs ms"}else{'n/a'})")
        if ($rMsg) { $null = $sb.AppendLine("Collector Note: $rMsg") }
    }

    $null = $sb.AppendLine('')
    $null = $sb.AppendLine('Data Quality & Authorization Invariants:')
    $null = $sb.AppendLine('  - Partial or Unavailable telemetry indicates permission/OS/hardware limits, never a confirmed fault.')
    $null = $sb.AppendLine('  - Historical records, favorites, presets, and context links NEVER authorize state changes.')
    if ($null -ne $raw -and $raw -isnot [string] -and $raw -isnot [ValueType]) {
        $actId = Get-WinCareSafeProp -Obj $raw -Name 'ActionId'
        $actTarget = Get-WinCareSafeProp -Obj $raw -Name 'ActionTarget'
        $blocked = Get-WinCareSafeProp -Obj $raw -Name 'blockedReason'
        $reason = Get-WinCareSafeProp -Obj $raw -Name 'Reason'
        if ($actId) {
            $eligNote = if ($isHist) { 'Blocked on historical row (re-collect live first)' } else { "Preview-first via $actId (Target: $actTarget)" }
            $null = $sb.AppendLine("  - Action Eligibility: $eligNote")
        }
        else {
            $null = $sb.AppendLine('  - Action Eligibility: Read-only observation (no direct state-changing action bound)')
        }
        if ($blocked) { $null = $sb.AppendLine("  - Restriction / Blocker: $blocked") }
        elseif ($reason -and $Row.State -in @('Restricted','Unavailable','Blocked','RequiresAdmin','Catalog only')) {
            $null = $sb.AppendLine("  - Operational Restriction: $reason")
        }
    }
    return $sb.ToString().TrimEnd()
}

$script:WinCareForbiddenContextFields = @(
    'PlanId','ApprovalPhrase','ApproveText','ConfirmPlanId','AuthorizationToken',
    'ApprovalToken','AutoExecute','ExecuteAction','Force','BypassApproval',
    'ActionApply','ActionTarget','ActionId','TerminateId','PurgeTarget'
)

function New-WinCareNavigationContext {
    <#
    .SYNOPSIS
        Constructs a structured, read-only Context Envelope for cross-feature navigation.
        Never carries approval tokens, plan IDs, or execution directives.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SourceFeatureId,
        [Parameter(Mandatory)][string]$TargetFeatureId,
        [string]$EntityType = '',
        [string]$EntityId = '',
        [string]$FilterHint = '',
        [string]$ObservationRef = '',
        [string[]]$EvidenceRefs = @(),
        [string]$ObservedAtUtc = '',
        [string]$ScopeSummary = '',
        [bool]$IsHistorical = $false,
        [string]$SourceLabel = '',
        [hashtable]$ReturnState = $null
    )

    $obs = if (-not [string]::IsNullOrWhiteSpace($ObservedAtUtc)) { $ObservedAtUtc }
        elseif (-not $IsHistorical) { [datetimeoffset]::UtcNow.ToString('o') }
        else { '' }

    $safeReturn = if ($null -ne $ReturnState) {
        [pscustomobject]@{
            FeatureId  = if ($ReturnState.ContainsKey('FeatureId')) { [string]$ReturnState['FeatureId'] } else { $SourceFeatureId }
            FilterText = if ($ReturnState.ContainsKey('FilterText')) { [string]$ReturnState['FilterText'] } else { '' }
            KindFilter = if ($ReturnState.ContainsKey('KindFilter')) { [string]$ReturnState['KindFilter'] } else { 'All kinds' }
        }
    }
    else {
        [pscustomobject]@{ FeatureId = $SourceFeatureId; FilterText = ''; KindFilter = 'All kinds' }
    }

    [pscustomobject]@{
        schemaVersion   = '1.0'
        contextId       = 'ctx-' + [guid]::NewGuid().ToString('N').Substring(0, 12)
        sourceFeatureId = $SourceFeatureId.Trim()
        targetFeatureId = $TargetFeatureId.Trim()
        entityType      = $EntityType.Trim()
        entityId        = $EntityId.Trim()
        filterHint      = $FilterHint.Trim()
        observationRef  = $ObservationRef.Trim()
        evidenceRefs    = @($EvidenceRefs | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { [string]$_ })
        observedAtUtc   = $obs
        scopeSummary    = $ScopeSummary.Trim()
        isHistorical    = $IsHistorical
        sourceLabel     = if ($SourceLabel) { $SourceLabel.Trim() } else { $SourceFeatureId.Trim() }
        returnState     = $safeReturn
    }
}

function Test-WinCareNavigationContext {
    <#
    .SYNOPSIS
        Validates a Context Envelope fail-closed: rejects authorization/execution fields,
        rejects direct action-apply navigation, verifies catalog target resolution, and
        flags stale or historical context explicitly.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()][object]$Context,
        [hashtable]$Catalog = $null,
        [int]$MaxAgeMinutes = 15
    )

    $fail = {
        param([string]$Status, [string]$Reason)
        [pscustomobject]@{
            IsValid                 = $false
            ResolutionStatus        = $Status
            Reason                  = $Reason
            IsStale                 = $false
            IsHistorical            = $false
            RequiresFreshCollection = $true
            FreshnessNote           = $Reason
            SourceFeatureId         = ''
            TargetFeatureId         = ''
            SafeFilterHint          = ''
            SafeInputHint           = ''
        }
    }

    if ($null -eq $Context) { return (& $fail 'Invalid' 'Navigation context envelope is null.') }

    # Recursive (depth-bounded) scan for forbidden authorization/execution fields
    $findForbidden = {
        param([object]$Node, [int]$Depth)
        if ($null -eq $Node -or $Depth -gt 4 -or $Node -is [string] -or $Node -is [ValueType]) { return $null }
        if ($Node -is [System.Collections.IDictionary]) {
            foreach ($k in $Node.Keys) {
                $ks = [string]$k
                if ($script:WinCareForbiddenContextFields -contains $ks) { return $ks }
                $sub = & $findForbidden $Node[$k] ($Depth + 1)
                if ($null -ne $sub) { return $sub }
            }
            return $null
        }
        if ($Node -is [System.Collections.IEnumerable]) {
            foreach ($el in $Node) {
                $sub = & $findForbidden $el ($Depth + 1)
                if ($null -ne $sub) { return $sub }
            }
            return $null
        }
        foreach ($p in $Node.PSObject.Properties) {
            if ($script:WinCareForbiddenContextFields -contains $p.Name) { return $p.Name }
            $sub = & $findForbidden $p.Value ($Depth + 1)
            if ($null -ne $sub) { return $sub }
        }
        return $null
    }
    $forbidHit = & $findForbidden $Context 0
    if ($null -ne $forbidHit) {
        return (& $fail 'RejectedSecurity' "Navigation context must not carry authorization or execution field '$forbidHit'.")
    }

    $readField = {
        param([string]$Key)
        if ($Context -is [System.Collections.IDictionary]) {
            if ($Context.Contains($Key)) { return $Context[$Key] }
            return $null
        }
        return (Get-WinCareSafeProp -Obj $Context -Name $Key)
    }

    $srcId = ([string](& $readField 'sourceFeatureId')).Trim()
    $tgtId = ([string](& $readField 'targetFeatureId')).Trim()
    if ([string]::IsNullOrWhiteSpace($srcId)) { return (& $fail 'Invalid' 'Navigation context requires sourceFeatureId.') }
    if ([string]::IsNullOrWhiteSpace($tgtId)) { return (& $fail 'Invalid' 'Navigation context requires targetFeatureId.') }

    if ($tgtId -ieq 'action-apply' -or $tgtId -ieq 'action-preview') {
        return (& $fail 'RejectedSecurity' "Contextual navigation cannot target '$tgtId' directly; use explicit target review and approval.")
    }

    $sourceFeature = $null
    $targetFeature = $null
    if ($null -ne $Catalog -and $Catalog.ContainsKey('Items')) {
        $sourceFeature = $Catalog.Items | Where-Object { $_.Id -ceq $srcId } | Select-Object -First 1
        $targetFeature = $Catalog.Items | Where-Object { $_.Id -ceq $tgtId } | Select-Object -First 1
        if ($null -eq $targetFeature -or ($targetFeature.ContainsKey('AutomationOnly') -and $targetFeature['AutomationOnly'])) {
            return (& $fail 'Unresolved' "Target feature '$tgtId' is not registered for interactive navigation.")
        }
        if ($targetFeature.Route -ieq 'ActionApply' -or $targetFeature.Route -ieq 'ActionPreview') {
            return (& $fail 'RejectedSecurity' "Target feature '$tgtId' binds to protected route '$($targetFeature.Route)'.")
        }
    }

    # Validate returnState target if present
    $retObj = & $readField 'returnState'
    if ($null -ne $retObj) {
        $retFid = if ($retObj -is [System.Collections.IDictionary]) {
            if ($retObj.Contains('FeatureId')) { ([string]$retObj['FeatureId']).Trim() } else { '' }
        } else {
            ([string](Get-WinCareSafeProp -Obj $retObj -Name 'FeatureId')).Trim()
        }
        if ($retFid) {
            if ($retFid -ieq 'action-apply' -or $retFid -ieq 'action-preview') {
                return (& $fail 'RejectedSecurity' "Context returnState cannot target '$retFid'.")
            }
            if ($null -ne $Catalog -and $Catalog.ContainsKey('Items')) {
                $retFeat = $Catalog.Items | Where-Object { $_.Id -ceq $retFid } | Select-Object -First 1
                if ($null -eq $retFeat -or ($retFeat.ContainsKey('AutomationOnly') -and $retFeat['AutomationOnly'])) {
                    return (& $fail 'Unresolved' "Context returnState feature '$retFid' is not registered for interactive navigation.")
                }
                if ($retFeat.Route -ieq 'ActionApply' -or $retFeat.Route -ieq 'ActionPreview') {
                    return (& $fail 'RejectedSecurity' "Context returnState feature '$retFid' binds to protected route '$($retFeat.Route)'.")
                }
            }
        }
    }

    # Force IsHistorical whenever source feature is HistoricalReadOnly (prevents historical->live leakage!)
    $isHist = [bool](& $readField 'isHistorical') -or
        ($srcId -in $script:WinCareHistoricalFeatureIds) -or
        ($null -ne $sourceFeature -and $sourceFeature.ContainsKey('SafetyClass') -and [string]$sourceFeature['SafetyClass'] -ceq 'HistoricalReadOnly')
    $obsRaw = [string](& $readField 'observedAtUtc')
    $isStale = $false
    $freshNote = 'Fresh read-only navigation context.'

    if ($isHist) {
        $freshNote = 'Originated from historical snapshot (read-only). Re-collect live evidence before taking action.'
    }
    elseif ([string]::IsNullOrWhiteSpace($obsRaw)) {
        $isStale = $true
        $freshNote = 'Observation timestamp missing; treat context as stale and collect fresh evidence on target view.'
    }
    else {
        $dto = [datetimeoffset]::MinValue
        if (-not [datetimeoffset]::TryParse($obsRaw, [ref]$dto)) {
            $isStale = $true
            $freshNote = 'Observation timestamp could not be parsed; treat context as stale and re-collect.'
        }
        else {
            $ageMin = ([datetimeoffset]::UtcNow - $dto.ToUniversalTime()).TotalMinutes
            if ($ageMin -lt -5.0) {
                $isStale = $true
                $freshNote = 'Observation timestamp is in the future; treat context as stale and collect fresh evidence.'
            }
            elseif ($ageMin -gt [double]$MaxAgeMinutes) {
                $isStale = $true
                $freshNote = "Context observation is $([math]::Round($ageMin, 1)) min old (stale); collect fresh evidence on target view."
            }
        }
    }

    $rawFilter = [string](& $readField 'filterHint')
    $safeFilter = (($rawFilter -replace '[\r\n\t\x00-\x1F]', ' ').Trim())
    if ($safeFilter.Length -gt 120) { $safeFilter = $safeFilter.Substring(0, 120) }

    $safeInput = ''
    if ($tgtId -eq 'port' -and $safeFilter -match '^\d{1,5}$') {
        $pNum = [int]$safeFilter
        if ($pNum -ge 1 -and $pNum -le 65535) { $safeInput = [string]$pNum }
    }
    elseif ($tgtId -eq 'search' -and $safeFilter) {
        $safeInput = $safeFilter
    }

    [pscustomobject]@{
        IsValid                 = $true
        ResolutionStatus        = if ($isHist) { 'Historical' } elseif ($isStale) { 'Stale' } else { 'Resolved' }
        Reason                  = ''
        IsStale                 = $isStale
        IsHistorical            = $isHist
        RequiresFreshCollection = ($isHist -or $isStale)
        FreshnessNote           = $freshNote
        SourceFeatureId         = $srcId
        TargetFeatureId         = $tgtId
        SafeFilterHint          = $safeFilter
        SafeInputHint           = $safeInput
    }
}

Export-ModuleMember -Function ConvertTo-WinCareRecordRow,ConvertTo-WinCareRows,Filter-WinCareRows,Get-WinCareColumnProfile,
    Format-WinCareStructuredEvidence,Format-WinCareEvidenceProvenance,Get-WinCareFindingInvestigationTarget,
    Get-WinCareDashboardSummaryCards,Get-WinCareOverviewMetrics,Get-WinCareFeatureGuidanceBanner,
    Get-WinCareNavigationGroupName,Resolve-WinCareWorkspaceLayout,New-WinCareNavigationContext,Test-WinCareNavigationContext
