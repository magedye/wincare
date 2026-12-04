#requires -Version 5.1
<#
.SYNOPSIS
    WinCare DesktopLogic - Pure, unit-testable presentation, column specialization,
    structured evidence formatting, KPI cards, and navigation grouping logic.
#>
Set-StrictMode -Version Latest

function ConvertTo-WinCareRecordRow {
    [CmdletBinding()]
    param([object]$Entry,[string]$Label='Record',[string]$Origin='LSDR')
    $values=@{}
    foreach ($key in @('Kind','Name','DisplayName','GroupLabel','Label','Terminal','Project','ProjectPath','Source','Detail','State','Status','Id',
            'SentBytes','ReceivedBytes','Confidence','Attribution','Reason','ChangeType','RecordId','EndpointId','ChildId','targetKey','metricId','value','unit','evidenceId','Evidence',
            'ObservedUtc','Risk','Approval','AuditPeriod','IsHistorical','ActionId','ActionTarget','PurgeTarget','Reference')) {
        $property=$Entry.PSObject.Properties[$key]
        if ($property) { $values[$key]=$property.Value }
    }
    $name=$values['Name']
    if (-not $name) {
        $name=@($values['DisplayName'],$values['GroupLabel'],$values['Label'],$values['Terminal'],$values['Project'],$values['ProjectPath'],$values['Id'],
            $values['RecordId'],$values['EndpointId'],$values['ChildId'],$values['targetKey'],$values['metricId'],$values['evidenceId'] |
            Where-Object { $_ } | Select-Object -First 1) -join ''
    }
    $detail=$values['Detail']
    if (-not $detail) { $detail=$values['Reason'] }
    if ($values.ContainsKey('SentBytes')) { $detail="Sent $($values['SentBytes']) B, received $($values['ReceivedBytes']) B" }
    if ($values.ContainsKey('metricId')) { $detail="$($values['value']) $($values['unit'])" }
    if ($detail -is [string] -and $detail.Length -gt 320) { $detail=$detail.Substring(0,320)+'...' }
    [pscustomobject]@{
        Kind         = if ($Label -eq 'Snapshot change') {$Label} elseif ($values['Kind']) {$values['Kind']} else {$Label}
        Name         = if ($name) {$name} else {$Label}
        Source       = if ($values['Source']) {$values['Source']} else {$Origin}
        State        = @($values['State'],$values['Status'],$values['ChangeType'],$values['Confidence'],$values['Attribution'] | Where-Object {$_} | Select-Object -First 1) -join ''
        Detail       = $detail
        Id           = $values['Id']
        ObservedUtc  = $values['ObservedUtc']
        Risk         = $values['Risk']
        IsHistorical = [bool]$values['IsHistorical']
        Raw          = if ($values['Evidence']) {$values['Evidence']} else {$Entry}
    }
}

function ConvertTo-WinCareRows {
    [CmdletBinding()]
    param([object]$Response)
    if ($null -eq $Response -or $null -eq $Response.result) { return }
    if ($Response.feature -eq 'package') {
        foreach ($name in @('Release','Profile','Contract','InspectorSchema','HashStatus','SignatureStatus','AllSignedReady')) {
            [pscustomobject]@{Kind='Package';Name=$name;Source='LSDR';State=[string]$Response.result.$name;Detail=$null;Id=$name;ObservedUtc=$null;Risk=$null;IsHistorical=$false;Raw=$Response.result}
        }
        return
    }
    $packet=$Response.result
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

    $extension=$packet.extensions.inspector
    foreach ($key in @('query','host')) {
        $field=$extension.PSObject.Properties[$key]
        if ($field -and $field.Value) { [pscustomobject]@{Kind='Scope';Name=$key;Source='LSDR';State='';Detail='';Id=$key;ObservedUtc=$null;Risk=$null;IsHistorical=$false;Raw=$field.Value} }
    }
    foreach ($entry in @($extension.coverage)) {
        if ($null -eq $entry) { continue }
        [pscustomobject]@{Kind='Coverage';Name=$entry.Source;Source='LSDR';State=$entry.Status;Detail=$entry.Message;Id=$entry.Source;ObservedUtc=$null;Risk=$null;IsHistorical=$false;Raw=$entry}
    }
    foreach ($entry in @($packet.errors)) {
        if ($null -eq $entry) { continue }
        [pscustomobject]@{Kind='Error';Name=$entry.code;Source='LSDR';State='Unavailable';Detail=$entry.message;Id=$entry.code;ObservedUtc=$null;Risk=$null;IsHistorical=$false;Raw=$entry}
    }
    foreach ($entry in @($packet.findings)) {
        if ($null -eq $entry) { continue }
        [pscustomobject]@{Kind='Finding';Name=$entry.title;Source='LSDR';State=$entry.severity;Detail=$entry.summary;Id=$entry.findingId;ObservedUtc=$null;Risk=$entry.severity;IsHistorical=$false;Raw=$entry}
    }
    $sections=[ordered]@{srum='SRUM totals';comparison='Comparison';exports='Report files';inspection='Inspection details';
        resources='Sample summary';dashboard='Overview';applications='Application family';projects='Project attribution';projectPorts='Project port';
        terminals='Terminal';serviceRestarts='Service restart';repetitions='Repeated execution';relationships='Relationship';contextRecords='Context record'}
    foreach ($key in $sections.Keys) {
        $property=$extension.data.PSObject.Properties[$key]
        if ($property -and $property.Value) {
            foreach ($entry in @($property.Value)) { ConvertTo-WinCareRecordRow -Entry $entry -Label $sections[$key] }
        }
    }
    $comparison=$extension.data.PSObject.Properties['comparison']
    if ($comparison -and $comparison.Value) {
        foreach ($change in @($comparison.Value.Changes)) { ConvertTo-WinCareRecordRow -Entry $change -Label 'Snapshot change' }
    }
    $records=$extension.data.PSObject.Properties['records']
    if ($records) { foreach ($entry in @($records.Value)) { ConvertTo-WinCareRecordRow -Entry $entry } }
    foreach ($entry in @($packet.metrics)) { ConvertTo-WinCareRecordRow -Entry $entry -Label 'Metric' }
    foreach ($entry in @($extension.evidence)) { ConvertTo-WinCareRecordRow -Entry $entry -Label 'Evidence' }
}

function Get-WinCareColumnProfile {
    <#
    .SYNOPSIS
        Returns data-appropriate column headers and widths for each specialized WinCare feature.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param([Parameter(Mandatory)][string]$FeatureId)

    switch ($FeatureId) {
        'dashboard' {
            return @(
                @{ Header='Category'; Binding='Kind'; Width='130' }
                @{ Header='Overview Item'; Binding='Name'; Width='2*' }
                @{ Header='Origin'; Binding='Source'; Width='110' }
                @{ Header='Status'; Binding='State'; Width='110' }
                @{ Header='Summary'; Binding='Detail'; Width='3*' }
            )
        }
        'history-data' {
            return @(
                @{ Header='Record Type'; Binding='Kind'; Width='130' }
                @{ Header='Saved Run / Baseline'; Binding='Name'; Width='2*' }
                @{ Header='Source App'; Binding='Source'; Width='110' }
                @{ Header='Outcome'; Binding='State'; Width='105' }
                @{ Header='Timestamp & Counts'; Binding='Detail'; Width='3*' }
            )
        }
        'windows-services' {
            return @(
                @{ Header='Type'; Binding='Kind'; Width='110' }
                @{ Header='Service Name'; Binding='Name'; Width='2*' }
                @{ Header='Source'; Binding='Source'; Width='120' }
                @{ Header='State'; Binding='State'; Width='120' }
                @{ Header='Startup & Eligibility'; Binding='Detail'; Width='3*' }
            )
        }
        'network' {
            return @(
                @{ Header='Layer'; Binding='Kind'; Width='125' }
                @{ Header='Endpoint / Interface'; Binding='Name'; Width='2*' }
                @{ Header='Provider'; Binding='Source'; Width='110' }
                @{ Header='State'; Binding='State'; Width='110' }
                @{ Header='Address & Context'; Binding='Detail'; Width='3*' }
            )
        }
        'connections' {
            return @(
                @{ Header='Type'; Binding='Kind'; Width='105' }
                @{ Header='Protocol & Endpoint'; Binding='Name'; Width='2*' }
                @{ Header='State'; Binding='State'; Width='110' }
                @{ Header='Owning Process'; Binding='Detail'; Width='3*' }
            )
        }
        'srum' {
            return @(
                @{ Header='Bucket'; Binding='Kind'; Width='130' }
                @{ Header='Application / Period'; Binding='Name'; Width='2*' }
                @{ Header='Status'; Binding='State'; Width='110' }
                @{ Header='Exact Byte Totals'; Binding='Detail'; Width='3*' }
            )
        }
        'action-history' {
            return @(
                @{ Header='Record'; Binding='Kind'; Width='130' }
                @{ Header='Action'; Binding='Name'; Width='2*' }
                @{ Header='Result'; Binding='State'; Width='115' }
                @{ Header='Risk'; Binding='Risk'; Width='85' }
                @{ Header='Timestamp & Period'; Binding='Detail'; Width='2*' }
            )
        }
        'settings' {
            return @(
                @{ Header='Section'; Binding='Kind'; Width='130' }
                @{ Header='Category'; Binding='Name'; Width='150' }
                @{ Header='Status'; Binding='State'; Width='105' }
                @{ Header='Active Configuration'; Binding='Detail'; Width='4*' }
            )
        }
        'favorites' {
            return @(
                @{ Header='Type'; Binding='Kind'; Width='130' }
                @{ Header='Pinned Feature / Preset'; Binding='Name'; Width='2*' }
                @{ Header='Status'; Binding='State'; Width='100' }
                @{ Header='Description'; Binding='Detail'; Width='3*' }
            )
        }
        default {
            return @(
                @{ Header='Kind'; Binding='Kind'; Width='115' }
                @{ Header='Name'; Binding='Name'; Width='2*' }
                @{ Header='Source'; Binding='Source'; Width='120' }
                @{ Header='Status'; Binding='State'; Width='110' }
                @{ Header='Detail'; Binding='Detail'; Width='3*' }
            )
        }
    }
}

function Format-WinCareStructuredEvidence {
    <#
    .SYNOPSIS
        Formats a selected row's evidence into a clean, human-readable structured summary.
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
    if ($Row.Detail) { $null = $sb.AppendLine("Summary: $($Row.Detail)") }

    $raw = if ($Row.PSObject.Properties['Raw']) { $Row.Raw } else { $Row }
    if ($null -ne $raw -and $raw -isnot [string] -and $raw -isnot [ValueType]) {
        $null = $sb.AppendLine('')
        foreach ($prop in $raw.PSObject.Properties) {
            if ($prop.Name -in @('Raw','Evidence','payload_json','manifest_json')) { continue }
            $val = $prop.Value
            if ($null -eq $val) { continue }
            $valText = if ($val -is [string] -and $val -match '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}' -and $TimeFormat -eq 'Local') {
                $dto = [datetimeoffset]::MinValue
                if ([datetimeoffset]::TryParse($val, [ref]$dto)) { $dto.ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz') } else { $val }
            }
            elseif ($val -is [System.Array] -or $val -is [System.Collections.IList]) {
                if ($val.Count -eq 0) { '(none)' } else { ($val | Select-Object -First 8 | ForEach-Object { [string]$_ }) -join ', ' }
            }
            elseif ($val -is [PSCustomObject]) {
                ($val | ConvertTo-Json -Depth 3 -Compress)
            }
            else { [string]$val }

            if ($valText.Length -gt 240) { $valText = $valText.Substring(0, 240) + '...' }
            $null = $sb.AppendLine("  $($prop.Name): $valText")
        }
    }
    return $sb.ToString().TrimEnd()
}

function Get-WinCareDashboardSummaryCards {
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [AllowNull()][object[]]$Rows = @(),
        [AllowNull()][object]$Response = $null,
        [string]$FeatureId = ''
    )

    $arr = @($Rows | Where-Object { $null -ne $_ })
    $findingCount = @($arr | Where-Object { $_.Kind -match 'Finding|Error' }).Count
    $coverageGaps = @($arr | Where-Object { $_.Kind -eq 'Coverage' -and $_.State -ne 'Complete' }).Count
    $isHist = ($FeatureId -eq 'history-data') -or (@($arr | Where-Object { $_.PSObject.Properties['IsHistorical'] -and $_.IsHistorical }).Count -gt 0)
    $elapsed = if ($null -ne $Response -and $null -ne $Response.PSObject.Properties['elapsedMs']) { "$($Response.elapsedMs) ms" } else { 'Ready' }

    return @(
        [PSCustomObject]@{ Label='Records'; Value="$($arr.Count)"; Subtext=if($arr.Count -gt 0){'Loaded in view'}else{'Select Collect'} }
        [PSCustomObject]@{ Label='Findings / Alerts'; Value="$findingCount"; Subtext=if($findingCount -gt 0){'Review details'}else{'None detected'} }
        [PSCustomObject]@{ Label='Coverage'; Value=if($coverageGaps -eq 0){'Full'}else{"$coverageGaps partial"}; Subtext=if($coverageGaps -gt 0){'Check coverage rows'}else{'No provider gaps'} }
        [PSCustomObject]@{ Label='Observation Mode'; Value=if($isHist){'Historical'}else{'Live'}; Subtext=$elapsed }
    )
}

function Get-WinCareNavigationGroupName {
    param([Parameter(Mandatory)][string]$FeatureId)
    switch ($FeatureId) {
        {$_ -in @('dashboard','favorites')} { return 'Home' }
        {$_ -in @('history-data','runs','run','baseline','compare-runs','open-snapshot','compare')} { return 'History & Data' }
        {$_ -in @('system','diagnostics','scenario','diagnostic-catalog','resources','readiness')} { return 'Health & Diagnostics' }
        {$_ -in @('inventory','search','history','watch','projects','project-packages','record','script-inspection')} { return 'Investigations' }
        {$_ -in @('network','port','connections','srum')} { return 'Network & Usage' }
        {$_ -in @('startup-items','scheduled-tasks','windows-services','applications','workspace','cleanup-review','temporary-files','windows-settings','maintenance')} { return 'Management & Cleanup' }
        {$_ -in @('action-history','action-preview','action-apply')} { return 'Audit & Recovery' }
        default { return 'Settings & Engine' }
    }
}

Export-ModuleMember -Function ConvertTo-WinCareRecordRow,ConvertTo-WinCareRows,Get-WinCareColumnProfile,
    Format-WinCareStructuredEvidence,Get-WinCareDashboardSummaryCards,Get-WinCareNavigationGroupName
