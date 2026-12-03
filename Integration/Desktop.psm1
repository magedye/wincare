#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Requests.psm1') -DisableNameChecking

function ConvertTo-WinCareRecordRow {
    param([object]$Entry,[string]$Label='Record',[string]$Origin='LSDR')
    $values=@{}
    foreach ($key in @('Kind','Name','DisplayName','GroupLabel','Label','Terminal','Project','ProjectPath','Source','Detail','State','Status','Id',
            'SentBytes','ReceivedBytes','Confidence','Attribution','Reason','ChangeType','RecordId','EndpointId','ChildId','targetKey','metricId','value','unit','evidenceId','Evidence')) {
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
        Kind=if ($Label -eq 'Snapshot change') {$Label} elseif ($values['Kind']) {$values['Kind']} else {$Label}
        Name=if ($name) {$name} else {$Label}
        Source=if ($values['Source']) {$values['Source']} else {$Origin}
        State=@($values['State'],$values['Status'],$values['ChangeType'],$values['Confidence'],$values['Attribution'] | Where-Object {$_} | Select-Object -First 1) -join ''
        Detail=$detail; Id=$values['Id']; Raw=if ($values['Evidence']) {$values['Evidence']} else {$Entry}
    }
}

function ConvertTo-WinCareRows {
    param([object]$Response)
    if ($null -eq $Response.result) { return }
    if ($Response.feature -eq 'package') {
        foreach ($name in @('Release','Profile','Contract','InspectorSchema','HashStatus','SignatureStatus','AllSignedReady')) {
            [pscustomobject]@{Kind='Package';Name=$name;Source='LSDR';State=[string]$Response.result.$name;Detail=$null;Raw=$Response.result}
        }
        return
    }
    $packet=$Response.result
    if ($packet.PSObject.Properties['provider']) {
        foreach ($entry in $packet.coverage) {
            ConvertTo-WinCareRecordRow -Entry ([pscustomobject]@{Kind='Coverage';Name=$entry.Source;Detail=$entry.Message;Status=$entry.Status;Evidence=$entry}) -Origin $packet.provider
        }
        foreach ($entry in $packet.records) { ConvertTo-WinCareRecordRow -Entry $entry -Origin $packet.provider }
        return
    }

    $extension=$packet.extensions.inspector
    foreach ($key in @('query','host')) {
        $field=$extension.PSObject.Properties[$key]
        if ($field -and $field.Value) { [pscustomobject]@{Kind='Scope';Name=$key;Source='LSDR';State='';Detail='';Raw=$field.Value} }
    }
    foreach ($entry in $extension.coverage) {
        [pscustomobject]@{Kind='Coverage';Name=$entry.Source;Source='LSDR';State=$entry.Status;Detail=$entry.Message;Raw=$entry}
    }
    foreach ($entry in $packet.errors) {
        [pscustomobject]@{Kind='Error';Name=$entry.code;Source='LSDR';State='Unavailable';Detail=$entry.message;Raw=$entry}
    }
    foreach ($entry in $packet.findings) {
        [pscustomobject]@{Kind='Finding';Name=$entry.title;Source='LSDR';State=$entry.severity;Detail=$entry.summary;Raw=$entry}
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
        foreach ($change in $comparison.Value.Changes) { ConvertTo-WinCareRecordRow -Entry $change -Label 'Snapshot change' }
    }
    $records=$extension.data.PSObject.Properties['records']
    if ($records) { foreach ($entry in $records.Value) { ConvertTo-WinCareRecordRow -Entry $entry } }
    foreach ($entry in $packet.metrics) { ConvertTo-WinCareRecordRow -Entry $entry -Label 'Metric' }
    foreach ($entry in $extension.evidence) { ConvertTo-WinCareRecordRow -Entry $entry -Label 'Evidence' }
}

function New-WinCareWindow {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$EngineRoot)
    Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
    $catalog=Get-WinCareCatalog
    [xml]$layout=@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WinCare" Width="1080" Height="720" MinWidth="800" MinHeight="560"
        WindowStartupLocation="CenterScreen" Background="#F3F6FA" FontFamily="Segoe UI" FontSize="13">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="216"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <Border Background="#11283D" Grid.Column="0" Padding="18">
      <DockPanel>
        <StackPanel DockPanel.Dock="Top" Margin="0,0,0,16">
          <TextBlock Text="WinCare" Foreground="White" FontSize="27" FontWeight="SemiBold"/>
          <TextBlock Text="Windows management" Foreground="#D2E1EF"/>
        </StackPanel>
        <TextBlock x:Name="Version" DockPanel.Dock="Bottom" Foreground="#D2E1EF" Margin="0,12,0,0"/>
        <ListBox x:Name="Navigation" DisplayMemberPath="Name" AutomationProperties.Name="Features" VirtualizingPanel.IsVirtualizingWhenGrouping="True">
          <ListBox.GroupStyle>
            <GroupStyle>
              <GroupStyle.HeaderTemplate>
                <DataTemplate><TextBlock Text="{Binding Name}" FontWeight="SemiBold" Margin="5,8,0,3" Foreground="#233B51"/></DataTemplate>
              </GroupStyle.HeaderTemplate>
            </GroupStyle>
          </ListBox.GroupStyle>
        </ListBox>
      </DockPanel>
    </Border>
    <Grid Grid.Column="1" Margin="24,20">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/><RowDefinition Height="Auto"/><RowDefinition Height="115"/><RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>
      <StackPanel Grid.Row="0">
        <TextBlock x:Name="Heading" FontSize="26" Foreground="#11283D" FontWeight="SemiBold"/>
        <TextBlock x:Name="Description" Margin="0,4,0,9" TextWrapping="Wrap"/>
      </StackPanel>
      <StackPanel Grid.Row="1">
        <TextBlock x:Name="InputLabel"/>
        <DockPanel Margin="0,2,0,4">
          <Button x:Name="Browse" DockPanel.Dock="Right" Content="Browse..." Margin="6,0,0,0" Padding="8,0"/>
          <TextBox x:Name="Input" AutomationProperties.Name="Request input"/>
        </DockPanel>
        <TextBlock x:Name="OtherLabel"/>
        <DockPanel Margin="0,2,0,4">
          <Button x:Name="BrowseOther" DockPanel.Dock="Right" Content="Browse..." AutomationProperties.Name="Browse for after snapshot" Margin="6,0,0,0" Padding="8,0"/>
          <TextBox x:Name="Other" AutomationProperties.Name="Second request input"/>
        </DockPanel>
        <WrapPanel x:Name="OptionsPanel" Margin="0,0,0,4"/>
        <TextBlock x:Name="ApprovalHint" TextWrapping="Wrap" Visibility="Collapsed" Margin="0,2,0,5"/>
        <DockPanel Margin="0,4,0,8">
          <Button x:Name="Collect" Content="_Collect" Width="94" Height="29" Margin="0,0,8,0"/>
          <Button x:Name="Cancel" Content="Ca_ncel" Width="82" Height="29" Margin="0,0,12,0" IsEnabled="False"/>
          <ComboBox x:Name="Kinds" AutomationProperties.Name="Result kind" Width="124" Margin="0,0,10,0"/>
          <TextBlock Text="Filter" VerticalAlignment="Center" Margin="0,0,7,0"/>
          <TextBox x:Name="Filter" AutomationProperties.Name="Filter results" VerticalContentAlignment="Center"/>
        </DockPanel>
        <ProgressBar x:Name="Busy" Height="4" Margin="0,0,0,4" Visibility="Collapsed" IsIndeterminate="True"/>
      </StackPanel>
      <TextBlock x:Name="Status" Grid.Row="2" TextWrapping="Wrap" Margin="0,0,0,8"/>
      <DataGrid Grid.Row="3" x:Name="Results" IsReadOnly="True" AutoGenerateColumns="False" CanUserAddRows="False" EnableRowVirtualization="True" AutomationProperties.Name="Diagnostic results">
        <DataGrid.Columns>
          <DataGridTextColumn Header="Kind" Binding="{Binding Kind}" Width="100"/>
          <DataGridTextColumn Header="Name" Binding="{Binding Name}" Width="2*"/>
          <DataGridTextColumn Header="Source" Binding="{Binding Source}" Width="*"/>
          <DataGridTextColumn Header="Status" Binding="{Binding State}" Width="100"/>
          <DataGridTextColumn Header="Detail" Binding="{Binding Detail}" Width="2*"/>
        </DataGrid.Columns>
      </DataGrid>
      <WrapPanel Grid.Row="4" Margin="0,5,0,4">
        <TextBlock Text="Selected evidence" VerticalAlignment="Center" Margin="0,0,10,0" FontWeight="SemiBold"/>
        <Button x:Name="UseSelection" Content="Use selection" Margin="0,0,6,0" Padding="6,1" Visibility="Collapsed"/>
        <Button x:Name="OpenRun" Content="Open run" Margin="0,0,6,0" Padding="6,1" Visibility="Collapsed"/>
        <Button x:Name="SaveBaseline" Content="Save as baseline" Margin="0,0,6,0" Padding="6,1" Visibility="Collapsed"/>
        <Button x:Name="UseBefore" Content="Set as before" Margin="0,0,6,0" Padding="6,1" Visibility="Collapsed"/>
        <Button x:Name="UseAfter" Content="Set as after" Margin="0,0,6,0" Padding="6,1" Visibility="Collapsed"/>
        <Button x:Name="InspectCurrent" Content="Inspect current record" Padding="6,1" Visibility="Collapsed"/>
        <ComboBox x:Name="ServiceOperation" Width="124" Margin="6,0,0,0" Visibility="Collapsed" AutomationProperties.Name="Service operation"/>
        <Button x:Name="PreviewAction" Content="Preview action" Margin="6,0,0,0" Padding="6,1" Visibility="Collapsed"/>
        <Button x:Name="PreviewTerminate" Content="Preview termination" Margin="6,0,0,0" Padding="6,1" Visibility="Collapsed"/>
        <Button x:Name="PreviewPurge" Content="Review permanent removal" Margin="6,0,0,0" Padding="6,1" Visibility="Collapsed"/>
        <Button x:Name="PrepareApproval" Content="Review approval" Margin="6,0,0,0" Padding="6,1" Visibility="Collapsed"/>
      </WrapPanel>
      <TextBox Grid.Row="5" x:Name="Evidence" IsReadOnly="True" VerticalScrollBarVisibility="Auto" TextWrapping="Wrap" AutomationProperties.Name="Selected evidence"/>
      <Expander Grid.Row="6" x:Name="ReportPanel" Header="Export displayed evidence" IsEnabled="False" Margin="0,7,0,0">
        <DockPanel Margin="0,4,0,0">
          <Button x:Name="Export" Content="_Export" DockPanel.Dock="Right" Padding="10,2"/>
          <Button x:Name="BrowseExport" Content="Browse..." AutomationProperties.Name="Browse for export folder" DockPanel.Dock="Right" Margin="6,0" Padding="6,2"/>
          <TextBox x:Name="ExportFolder" AutomationProperties.Name="Existing local export folder"/>
        </DockPanel>
      </Expander>
    </Grid>
  </Grid>
</Window>
'@
    $reader=[Xml.XmlNodeReader]::new($layout)
    try { $window=[Windows.Markup.XamlReader]::Load($reader) } finally { $reader.Close() }
    $view=@{}
    foreach ($name in @('Version','Navigation','Heading','Description','InputLabel','Input','OtherLabel','Other','Collect','Cancel','Filter','Busy','Status','Results','Evidence',
            'Browse','BrowseOther','OptionsPanel','Kinds','UseSelection','OpenRun','SaveBaseline','UseBefore','UseAfter','InspectCurrent','ReportPanel','Export','ExportFolder','BrowseExport',
            'ApprovalHint','PreviewAction','PreviewTerminate','PreviewPurge','PrepareApproval','ServiceOperation')) {
        $view[$name]=$window.FindName($name)
    }
    $dispatcher=@{Active=$null; Cache=[ordered]@{}; Closing=$false; Last=$null; Collection=$null;
        Page=$null; Inputs=@{}; Options=@{}; Exporting=$false; ExportResult=$null; ConfirmationId=$null}
    $window.Tag=$dispatcher
    $view.ServiceOperation.ItemsSource=@('Start','Stop','Restart','Automatic','Manual','Disabled')
    $view.ServiceOperation.SelectedIndex=0
    $view.Version.Text='Release candidate ' + $catalog.Version
    $timer=[Windows.Threading.DispatcherTimer]::new()
    $timer.Interval=[timespan]::FromMilliseconds(80)
    $makeRows=(Get-Command ConvertTo-WinCareRows).ScriptBlock
    $start=(Get-Command Start-WinCareRequest).ScriptBlock
    $receive=(Get-Command Receive-WinCareRequest).ScriptBlock
    $stop=(Get-Command Stop-WinCareRequest).ScriptBlock
    $filterRows={
        param($row)
        if ($view.Kinds.SelectedItem -and $view.Kinds.SelectedItem -ne 'All kinds' -and $row.Kind -ne $view.Kinds.SelectedItem) { return $false }
        $text=$view.Filter.Text.Trim()
        if (-not $text) { return $true }
        $id=$row.PSObject.Properties['Id']
        $key=if ($id) {$id.Value} else {''}
        return ((@($row.Kind,$row.Name,$row.Source,$row.State,$row.Detail,$key) -join ' ').IndexOf($text,[StringComparison]::OrdinalIgnoreCase) -ge 0)
    }.GetNewClosure()
    $display={
        param($response)
        $dispatcher.Last=$response
        $view.Evidence.Clear()
        $wrapper=[Collections.ObjectModel.ObservableCollection[object]]::new()
        foreach ($row in (& $makeRows $response)) { $wrapper.Add($row) }
        $kind=$view.Kinds.SelectedItem
        $view.Kinds.ItemsSource=@('All kinds')+@($wrapper | ForEach-Object Kind | Sort-Object -Unique)
        $view.Kinds.SelectedItem=if ($kind -in $view.Kinds.ItemsSource) {$kind} else {'All kinds'}
        $dispatcher.Collection=[Windows.Data.CollectionViewSource]::GetDefaultView($wrapper)
        $dispatcher.Collection.Filter=[Predicate[object]]$filterRows
        $view.Results.ItemsSource=$dispatcher.Collection
        $time='';$quality=''
        if ($response.result -and $response.result.PSObject.Properties['completedAtUtc']) {
            $time=' | Observed: ' + ([datetimeoffset]$response.result.completedAtUtc).ToString('u')
            $quality=' | Quality: ' + $response.result.dataQuality
        }
        $view.Collect.Content=switch ($dispatcher.Page) {
            'baseline' {'_Save'} 'action-preview' {'_Preview'} 'action-apply' {'_Apply'}
            default {if ($response.result) {'_Refresh'} else {'_Collect'}}
        }
        $view.Status.Text=('{0}{1}{2} | {3} rows | {4} ms {5}' -f $response.status,$quality,$time,$wrapper.Count,$response.elapsedMs,$response.message).Trim()
        $private=$response.result -and $response.result.PSObject.Properties['privateEvidence'] -and $response.result.privateEvidence
        $view.ReportPanel.IsEnabled=$response.status -in @('Completed','Partial') -and $null -ne $response.result -and $response.feature -ne 'package' -and -not $private
        if ($dispatcher.Page -in @('action-preview','action-apply') -and $view.Results.Items.Count -gt 0) { $view.Results.SelectedIndex=0 }
    }.GetNewClosure()
    $view.Filter.Add_TextChanged({ if ($dispatcher.Collection) { $dispatcher.Collection.Refresh() } }.GetNewClosure())
    $view.Kinds.Add_SelectionChanged({ if ($dispatcher.Collection) { $dispatcher.Collection.Refresh() } }.GetNewClosure())
    $getAction={
        param($row)
        if (-not $row) { return }
        $raw=$row.Raw
        if ($raw.PSObject.Properties['ActionId'] -and $raw.ActionId -and $raw.PSObject.Properties['ActionTarget']) {
            return [pscustomobject]@{Id=$raw.ActionId;Target=[string]$raw.ActionTarget}
        }
        if ($row.Kind -eq 'Process' -and $dispatcher.Page -in @('inventory','search','projects','port') -and
            $raw.PSObject.Properties['ProcessId'] -and $raw.PSObject.Properties['CreationDate'] -and $raw.CreationDate) {
            $date=[string]$raw.CreationDate
            if ($raw.CreationDate -is [datetime]) { $date=$raw.CreationDate.ToUniversalTime().ToString('o') }
            if ($date -match '^[0-9T:.Z+-]{16,35}$') {
                return [pscustomobject]@{Id='WinCare.Process.Close';Target="$($raw.ProcessId)|$date"}
            }
        }
        if ($row.Kind -eq 'Recommendation' -and $raw.PSObject.Properties['canPreview'] -and $raw.canPreview -and
            $raw.PSObject.Properties['remediationId'] -and $raw.remediationId -match '^LSDR\.REM\.[A-Za-z]+$') {
            $target=if ($raw.remediationId -ceq 'LSDR.REM.RestartAllowedService' -and $raw.PSObject.Properties['target']) {[string]$raw.target} else {''}
            return [pscustomobject]@{Id=$raw.remediationId;Target=$target}
        }
    }.GetNewClosure()
    $view.Results.Add_SelectionChanged({
        $row=$view.Results.SelectedItem
        if ($row) { $view.Evidence.Text=($row.Raw | ConvertTo-Json -Depth 20) } else { $view.Evidence.Clear() }
        $saved=$row -and $row.Kind -eq 'Saved run'
        $baseline=$row -and $row.Kind -eq 'Baseline'
        $selection=$row -and $dispatcher.Page -eq 'diagnostic-catalog' -and $row.Kind -in @('Diagnostic','Scenario')
        $current=$row -and $dispatcher.Page -in @('inventory','search','projects','port') -and $row.PSObject.Properties['Id'] -and
            $row.Id -match '^[\w.:/-]{1,128}$' -and $row.Kind -in @('Process','Task','Service','Startup','TCP','UDP','DNS','DoH','Application')
        $view.UseSelection.Visibility=if ($selection) {'Visible'} else {'Collapsed'}
        $view.UseBefore.Visibility=if ($saved -or $baseline) {'Visible'} else {'Collapsed'}
        $view.OpenRun.Visibility=$view.UseAfter.Visibility=$view.SaveBaseline.Visibility=if ($saved) {'Visible'} else {'Collapsed'}
        $view.InspectCurrent.Visibility=if ($current) {'Visible'} else {'Collapsed'}
        $action=& $getAction $row
        $view.PreviewAction.Visibility=if ($action) {'Visible'} else {'Collapsed'}
        $view.ServiceOperation.Visibility=if ($action -and $action.Id -eq 'WinCare.Service.Manage') {'Visible'} else {'Collapsed'}
        $view.PreviewTerminate.Visibility=if ($action -and $action.Id -eq 'WinCare.Process.Close') {'Visible'} else {'Collapsed'}
        $view.PreviewPurge.Visibility=if ($row -and $row.Raw.PSObject.Properties['PurgeTarget'] -and $row.Raw.PurgeTarget) {'Visible'} else {'Collapsed'}
        $view.PrepareApproval.Visibility=if ($row -and $dispatcher.Page -eq 'action-preview' -and
            $row.Raw.PSObject.Properties['PlanId'] -and $row.Raw.PlanId) {'Visible'} else {'Collapsed'}
    }.GetNewClosure())
    $readOptions={
        $values=@{}
        foreach ($key in $dispatcher.Options.Keys) {
            $control=$dispatcher.Options[$key]
            $values[$key]=if ($control -is [Windows.Controls.ComboBox]) {[string]$control.SelectedItem} else {$control.Text}
        }
        return $values
    }.GetNewClosure()
    $view.Navigation.Add_SelectionChanged({
        $item=$view.Navigation.SelectedItem
        if (-not $item) { return }
        if ($dispatcher.Page) {
            $otherValue=if ($dispatcher.Page -eq 'action-apply') {''} else {$view.Other.Text}
            $dispatcher.Inputs[$dispatcher.Page]=@{Input=$view.Input.Text;Other=$otherValue;Options=(&$readOptions)}
        }
        $dispatcher.Page=$item.Id
        $dispatcher.ConfirmationId=$null
        $remembered=$dispatcher.Inputs[$item.Id]
        $view.Heading.Text=$item.Name
        $view.Description.Text=$item.Description
        $view.ApprovalHint.Text=''
        $view.ApprovalHint.Visibility='Collapsed'
        $view.Input.Text=if ($remembered) {$remembered.Input} else {''}
        $view.Other.Text=if ($remembered) {$remembered.Other} else {''}
        $view.InputLabel.Text=switch ($item.Input) {
            'Root' {'Local folder path'} 'OptionalRoot' {'Local project root (optional)'} 'Csv' {'Local SRUM CSV file'}
            'Pair' {'Before snapshot JSON path'} 'Json' {'Inspector JSON report path'} 'Script' {'Local text script path'} 'Folder' {'Existing local export folder'} 'Port' {'Local port number'}
            'Record' {'Inspector record identifier'} 'OptionalModules' {'Custom module IDs (comma-separated)'} 'Scenario' {'Symptom ID'}
            'Run' {'Run ID'} 'Baseline' {'Run ID'} 'RunPair' {'Before run ID or baseline name'} 'Query' {'Search phrase'} default {''}
            'ActionPair' {if ($item.Id -eq 'action-preview') {'Action ID'} else {'Review ID'}}
        }
        $view.OtherLabel.Text=switch ($item.Input) {
            'Pair' {'After snapshot JSON path'} 'Baseline' {'Baseline name'} 'RunPair' {'After run ID'}
            'ActionPair' {if ($item.Id -eq 'action-preview') {'Exact target'} else {'Approval phrase'}}
            default {''}
        }
        $view.InputLabel.Visibility=$view.Input.Visibility=if ($item.Input -eq 'None') { 'Collapsed' } else { 'Visible' }
        $view.OtherLabel.Visibility=$view.Other.Visibility=if ($view.OtherLabel.Text) {'Visible'} else {'Collapsed'}
        [Windows.Automation.AutomationProperties]::SetName($view.Input,$view.InputLabel.Text)
        [Windows.Automation.AutomationProperties]::SetName($view.Other,$view.OtherLabel.Text)
        $view.Browse.Visibility=if ($item.Input -in @('Root','OptionalRoot','Csv','Json','Script','Pair','Folder')) {'Visible'} else {'Collapsed'}
        $view.BrowseOther.Visibility=if ($item.Input -eq 'Pair') {'Visible'} else {'Collapsed'}
        $view.OptionsPanel.Children.Clear()
        $dispatcher.Options=@{}
        if ($catalog.Settings.ContainsKey($item.Route)) {
            foreach ($setting in $catalog.Settings[$item.Route]) {
                $group=[Windows.Controls.StackPanel]::new()
                $group.Margin='0,0,10,3'
                $label=[Windows.Controls.TextBlock]::new()
                $label.Text=$setting.Label
                $null=$group.Children.Add($label)
                $value=if ($remembered -and $remembered.Options.ContainsKey($setting.Key)) {$remembered.Options[$setting.Key]} else {$setting.Default}
                if ($setting.ContainsKey('Choices')) {
                    $control=[Windows.Controls.ComboBox]::new()
                    $control.ItemsSource=$setting.Choices
                    $control.SelectedItem=$value
                } else {
                    $control=[Windows.Controls.TextBox]::new()
                    $control.MinWidth=if ($setting.ContainsKey('Utc')) {150} else {90}
                    $control.Text=$value
                    if ($setting.ContainsKey('Utc')) { $control.ToolTip='Example: 2026-01-31T08:30Z' }
                }
                $control.Name='Setting'+$setting.Key
                [Windows.Automation.AutomationProperties]::SetName($control,$setting.Label)
                $dispatcher.Options[$setting.Key]=$control
                $null=$group.Children.Add($control)
                $null=$view.OptionsPanel.Children.Add($group)
            }
        }
        $view.Filter.Clear()
        $view.Kinds.SelectedItem='All kinds'
        $view.Evidence.Clear()
        if ($dispatcher.Cache.Contains($item.Id)) { & $display $dispatcher.Cache[$item.Id] }
        else {
            $view.Results.ItemsSource=$null
            $dispatcher.Collection=$null
            $dispatcher.Last=$null
            $view.ReportPanel.IsEnabled=$false
            $view.Kinds.ItemsSource=@('All kinds')
            $view.Kinds.SelectedIndex=0
            $view.Collect.Content=switch ($item.Id) {
                'baseline' {'_Save'} 'action-preview' {'_Preview'} 'action-apply' {'_Apply'}
                {$_ -in @('run','open-snapshot')} {'_Open'} default {'_Collect'}
            }
            $view.Status.Text=''
        }
    }.GetNewClosure())
    $begin={
        param([object]$ExportResponse)
        if ($dispatcher.Active -or -not $dispatcher.Page) { return }
        try {
            if ($ExportResponse) {
                $dispatcher.Active=& $start -Feature $dispatcher.Page -EngineRoot $EngineRoot -InputValue $view.ExportFolder.Text -ExportResponse $ExportResponse
            } else {
                $approval=$view.Other.Text
                if ($dispatcher.Page -eq 'action-apply' -and $dispatcher.ConfirmationId -and $dispatcher.ConfirmationId -ceq $view.Input.Text) {
                    $approval="CONFIRM $($dispatcher.ConfirmationId)"
                }
                $dispatcher.Active=& $start -Feature $dispatcher.Page -EngineRoot $EngineRoot -InputValue $view.Input.Text -OtherInput $approval -Options (&$readOptions)
            }
            $dispatcher.Exporting=$null -ne $ExportResponse
            $view.Navigation.IsEnabled=$view.Collect.IsEnabled=$view.Input.IsEnabled=$view.Other.IsEnabled=$false
            $view.Browse.IsEnabled=$view.BrowseOther.IsEnabled=$view.OptionsPanel.IsEnabled=$view.ReportPanel.IsEnabled=$false
            foreach ($key in @('UseSelection','OpenRun','SaveBaseline','UseBefore','UseAfter','InspectCurrent','PreviewAction','PreviewTerminate','PreviewPurge','PrepareApproval')) { $view[$key].IsEnabled=$false }
            $view.Cancel.IsEnabled=$dispatcher.Page -ne 'action-apply'
            if ($dispatcher.Page -eq 'action-apply') {
                $dispatcher.ConfirmationId=$null
                $view.Other.Clear()
                $view.InputLabel.Visibility=$view.Input.Visibility=$view.OtherLabel.Visibility=$view.Other.Visibility='Visible'
                $view.ApprovalHint.Visibility='Collapsed'
            }
            $view.Busy.Visibility='Visible'
            $view.Status.Text=if ($ExportResponse) {'Exporting evidence...'} elseif ($dispatcher.Page -eq 'action-apply') {'Applying and verifying the reviewed action...'} else {'Collecting evidence...'}
            $timer.Start()
        } catch { $view.Status.Text='The request could not start.' }
    }.GetNewClosure()
    $view.Collect.Add_Click({ & $begin }.GetNewClosure())
    $view.Export.Add_Click({ & $begin $dispatcher.Last }.GetNewClosure())
    $pickFolder={
        param($control)
        Add-Type -AssemblyName System.Windows.Forms
        $picker=[System.Windows.Forms.FolderBrowserDialog]::new()
        try {
            $picker.ShowNewFolderButton=$false
            if ($picker.ShowDialog() -eq 'OK') { $control.Text=$picker.SelectedPath }
        } finally { $picker.Dispose() }
    }.GetNewClosure()
    $pickFile={
        param($control,[string]$filter)
        $picker=[Microsoft.Win32.OpenFileDialog]::new()
        $picker.CheckFileExists=$true
        $picker.Filter=$filter
        if ($picker.ShowDialog($window)) { $control.Text=$picker.FileName }
    }.GetNewClosure()
    $view.Browse.Add_Click({
        switch ($view.Navigation.SelectedItem.Input) {
            'Csv' {& $pickFile $view.Input 'CSV files (*.csv)|*.csv'}
            {$_ -in @('Json','Pair')} {& $pickFile $view.Input 'JSON files (*.json)|*.json'}
            'Script' {& $pickFile $view.Input 'Script files|*.ps1;*.psm1;*.psd1;*.cmd;*.bat;*.vbs;*.js'}
            default {& $pickFolder $view.Input}
        }
    }.GetNewClosure())
    $view.BrowseOther.Add_Click({ & $pickFile $view.Other 'JSON files (*.json)|*.json' }.GetNewClosure())
    $view.BrowseExport.Add_Click({ & $pickFolder $view.ExportFolder }.GetNewClosure())
    $navigate={
        param($target)
        $view.Navigation.SelectedItem=$view.Navigation.Items | Where-Object Id -CEQ $target | Select-Object -First 1
        $view.Navigation.ScrollIntoView($view.Navigation.SelectedItem)
    }.GetNewClosure()
    $view.UseSelection.Add_Click({
        $row=$view.Results.SelectedItem
        if ($row.Kind -eq 'Scenario') {
            & $navigate scenario
            $view.Input.Text=$row.Id
        } else {
            $ids=@($view.Results.SelectedItems | Where-Object Kind -eq Diagnostic | ForEach-Object Id)
            & $navigate diagnostics
            $dispatcher.Options.Profile.SelectedItem='Custom'
            $view.Input.Text=$ids -join ','
        }
    }.GetNewClosure())
    $view.InspectCurrent.Add_Click({ $id=$view.Results.SelectedItem.Id; & $navigate record; $view.Input.Text=$id }.GetNewClosure())
    $view.OpenRun.Add_Click({ $id=$view.Results.SelectedItem.Id; & $navigate run; $view.Input.Text=$id; & $begin }.GetNewClosure())
    $view.SaveBaseline.Add_Click({ $id=$view.Results.SelectedItem.Id; & $navigate baseline; $view.Input.Text=$id }.GetNewClosure())
    $view.UseBefore.Add_Click({ $id=$view.Results.SelectedItem.Id; & $navigate compare-runs; $view.Input.Text=$id }.GetNewClosure())
    $view.UseAfter.Add_Click({ $id=$view.Results.SelectedItem.Id; & $navigate compare-runs; $view.Other.Text=$id }.GetNewClosure())
    $openPreview={
        param([switch]$Terminate)
        $action=& $getAction $view.Results.SelectedItem
        if (-not $action) { return }
        $id=if ($Terminate) {'WinCare.Process.Terminate'} else {$action.Id}
        $target=if($id -eq 'WinCare.Service.Manage'){"$($action.Target)|$($view.ServiceOperation.SelectedItem)"}else{$action.Target}
        & $navigate action-preview
        $view.Input.Text=$id
        $view.Other.Text=$target
        if ($id -ne 'LSDR.REM.RestartAllowedService' -or $action.Target) { & $begin }
    }.GetNewClosure()
    $view.PreviewAction.Add_Click({ & $openPreview }.GetNewClosure())
    $view.PreviewTerminate.Add_Click({ & $openPreview -Terminate }.GetNewClosure())
    $view.PreviewPurge.Add_Click({
        $target=$view.Results.SelectedItem.Raw.PurgeTarget
        & $navigate action-preview
        $view.Input.Text='WinCare.Cache.Purge'
        $view.Other.Text=$target
        & $begin
    }.GetNewClosure())
    $view.PrepareApproval.Add_Click({
        $plan=$view.Results.SelectedItem.Raw
        if (-not $plan.PlanId) { return }
        & $navigate action-apply
        $view.Input.Text=$plan.PlanId
        $view.Other.Clear()
        $effect=$plan.Name + '. ' + $plan.Detail
        if ($plan.ConfirmWithButton) {
            $dispatcher.ConfirmationId=$plan.PlanId
            $view.InputLabel.Visibility=$view.Input.Visibility=$view.OtherLabel.Visibility=$view.Other.Visibility='Collapsed'
            $view.Collect.Content='Confirm and _apply'
            $target=if($plan.Target.PSObject.Properties['RegistryValue']) {
                "$($plan.Target.Name); $($plan.Target.RegistryValue) from $($plan.Target.CurrentValue) to $($plan.Target.ProposedValue)."
            } else { $plan.Target.Path }
            $view.ApprovalHint.Text="$effect Target: $target"
        } else {
            $target=if ($plan.Target.PSObject.Properties['CustodyPath']) {
                " Target: $($plan.Target.CustodyPath)"
            } elseif ($plan.ActionId -like 'WinCare.Process.*') {
                " Target: $($plan.Target.Name) (PID $($plan.Target.ProcessId))."
            } elseif ($plan.ActionId -like 'WinCare.Task.*') {
                " Target: $($plan.Target.Path); enabled from $($plan.Target.Enabled) to $($plan.Target.ProposedEnabled)."
            } elseif ($plan.ActionId -like 'WinCare.Startup.*') {
                " Target: $($plan.Target.Name) in current-user Run."
            } elseif ($plan.ActionId -eq 'WinCare.Temp.Clean') {
                " Target: $($plan.Target.Path)"
            } elseif ($plan.ActionId -eq 'WinCare.App.RemoveMsi') {
                " Target: $($plan.Target.Name) $($plan.Target.Version) $($plan.Target.ProductCode)."
            } elseif ($plan.ActionId -eq 'WinCare.App.RemoveAppx') {
                " Target: $($plan.Target.FullName)."
            } elseif ($plan.ActionId -in @('WinCare.Service.Manage','WinCare.Service.Restore')) {
                " Target: $($plan.Target.Name). $($plan.Target.Operation): $($plan.Target.State)/$($plan.Target.StartupMode) to $($plan.Target.ProposedState)/$($plan.Target.ProposedMode)."
            }
            $view.ApprovalHint.Text="$effect$target Type $($plan.ApproveText)"
            $null=$view.Other.Focus()
        }
        $view.ApprovalHint.Visibility='Visible'
    }.GetNewClosure())
    $view.Cancel.Add_Click({
        if ($dispatcher.Active -and $dispatcher.Page -ne 'action-apply') {
            & $stop -Operation $dispatcher.Active
            $view.Cancel.IsEnabled=$false
            $view.Status.Text='Cancelling collection...'
        }
    }.GetNewClosure())
    $timer.Add_Tick({
        $response=& $receive -Operation $dispatcher.Active
        if ($null -eq $response) { return }
        $timer.Stop()
        $dispatcher.Active=$null
        $view.Navigation.IsEnabled=$view.Collect.IsEnabled=$view.Input.IsEnabled=$view.Other.IsEnabled=$true
        $view.Browse.IsEnabled=$view.BrowseOther.IsEnabled=$view.OptionsPanel.IsEnabled=$true
        foreach ($key in @('UseSelection','OpenRun','SaveBaseline','UseBefore','UseAfter','InspectCurrent','PreviewAction','PreviewTerminate','PreviewPurge','PrepareApproval')) { $view[$key].IsEnabled=$true }
        $view.Cancel.IsEnabled=$false
        $view.Busy.Visibility='Collapsed'
        if ($dispatcher.Exporting) {
            $dispatcher.Exporting=$false
            $dispatcher.ExportResult=$response
            $view.ReportPanel.IsEnabled=$true
            $view.Status.Text=if ($response.status -eq 'Completed') {
                'Exported: '+(@($response.result.PSObject.Properties | Where-Object Name -in @('Html','Json','Csv','Text') | ForEach-Object Value) -join ' | ')
            } else { $response.status+' | '+$response.message }
        } else {
            if ($response.status -in @('Completed','Partial')) {
                $dispatcher.Cache.Remove($response.feature)
                $dispatcher.Cache[$response.feature]=$response
                if ($dispatcher.Cache.Count -gt 5) { $dispatcher.Cache.Remove(@($dispatcher.Cache.Keys)[0]) }
            }
            & $display $response
        }
        if ($dispatcher.Closing) { $window.Close() }
    }.GetNewClosure())
    $window.Add_Closing({
        param($sender,$event)
        if ($dispatcher.Active) {
            $event.Cancel=$true
            $dispatcher.Closing=$true
            if ($dispatcher.Page -ne 'action-apply') { & $stop -Operation $dispatcher.Active }
        }
    }.GetNewClosure())
    $groups=[ordered]@{
        'Dashboard and settings'=@('readiness','package')
        'System health'=@('system','diagnostics','scenario','diagnostic-catalog')
        'Processes and resources'=@('resources','inventory','record','search','watch','script-inspection')
        'Startup and history'=@('startup-items','scheduled-tasks','history')
        'Projects and development'=@('projects','project-packages')
        'Network and data usage'=@('network','port','connections','srum')
        'Applications'=@('applications')
        'Storage and cleanup'=@('workspace','cleanup-review','temporary-files')
        'Customization and privacy'=@('windows-settings','management')
        'Maintenance and repair'=@('windows-services','maintenance','action-preview','action-apply')
        'Reports and audit'=@('runs','run','baseline','compare-runs','open-snapshot','compare','action-history')
    }
    $items=@(foreach ($group in $groups.Keys) {
        foreach ($id in $groups[$group]) {
            $item=$catalog.Items | Where-Object Id -CEQ $id | Select-Object -First 1
            if ($item) { [pscustomobject]($item.Clone()+@{Group=$group}) }
        }
    })
    $navigation=[Windows.Data.ListCollectionView]::new($items)
    $navigation.GroupDescriptions.Add([Windows.Data.PropertyGroupDescription]::new('Group'))
    $view.Navigation.ItemsSource=$navigation
    $view.Navigation.SelectedIndex=0
    return $window
}

Export-ModuleMember -Function New-WinCareWindow
