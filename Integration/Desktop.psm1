#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Requests.psm1') -DisableNameChecking

function ConvertTo-WinCareRecordRow {
    param([object]$Entry,[string]$Label='Record',[string]$Origin='LSDR')
    $values=@{}
    foreach ($key in @('Kind','Name','DisplayName','GroupLabel','Label','Terminal','Project','ProjectPath','Source','Detail','State','Status','Id','SentBytes','ReceivedBytes')) {
        $property=$Entry.PSObject.Properties[$key]
        if ($property) { $values[$key]=$property.Value }
    }
    $name=$values['Name']
    if (-not $name) {
        $name=@($values['DisplayName'],$values['GroupLabel'],$values['Label'],$values['Terminal'],$values['Project'],$values['ProjectPath'],$values['Id'] |
            Where-Object { $_ } | Select-Object -First 1) -join ''
    }
    $detail=$values['Detail']
    if ($values.ContainsKey('SentBytes')) { $detail="Sent $($values['SentBytes']) B; received $($values['ReceivedBytes']) B" }
    [pscustomobject]@{
        Kind=if ($values['Kind']) {$values['Kind']} else {$Label}
        Name=if ($name) {$name} else {$Label}
        Source=if ($values['Source']) {$values['Source']} else {$Origin}
        State=if ($values['State']) {$values['State']} else {$values['Status']}
        Detail=$detail; Raw=$Entry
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
            [pscustomobject]@{Kind='Coverage';Name=$entry.Source;Source='WinCare';State=$entry.Status;Detail=$entry.Message;Raw=$entry}
        }
        foreach ($entry in $packet.records) { ConvertTo-WinCareRecordRow -Entry $entry -Origin WinCare }
        return
    }

    $extension=$packet.extensions.inspector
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
        resources='Sample summary';applications='Application family';projects='Project attribution';projectPorts='Project port';terminals='Terminal';serviceRestarts='Service restart'}
    foreach ($key in $sections.Keys) {
        $property=$extension.data.PSObject.Properties[$key]
        if ($property -and $property.Value) {
            foreach ($entry in @($property.Value)) { ConvertTo-WinCareRecordRow -Entry $entry -Label $sections[$key] }
        }
    }
    $records=$extension.data.PSObject.Properties['records']
    if ($records) { foreach ($entry in $records.Value) { ConvertTo-WinCareRecordRow -Entry $entry } }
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
        <ListBox x:Name="Navigation" DisplayMemberPath="Name" AutomationProperties.Name="Features"/>
      </DockPanel>
    </Border>
    <Grid Grid.Column="1" Margin="24,20">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/><RowDefinition Height="Auto"/><RowDefinition Height="145"/>
      </Grid.RowDefinitions>
      <StackPanel Grid.Row="0">
        <TextBlock x:Name="Heading" FontSize="26" Foreground="#11283D" FontWeight="SemiBold"/>
        <TextBlock x:Name="Description" Margin="0,4,0,9" TextWrapping="Wrap"/>
      </StackPanel>
      <StackPanel Grid.Row="1">
        <TextBlock x:Name="InputLabel"/><TextBox x:Name="Input" AutomationProperties.Name="Request input" Margin="0,2,0,5"/>
        <TextBlock x:Name="OtherLabel"/><TextBox x:Name="Other" AutomationProperties.Name="Second request input" Margin="0,2,0,5"/>
        <DockPanel Margin="0,4,0,8">
          <Button x:Name="Collect" Content="_Collect" Width="94" Height="29" Margin="0,0,8,0"/>
          <Button x:Name="Cancel" Content="Ca_ncel" Width="82" Height="29" Margin="0,0,12,0" IsEnabled="False"/>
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
      <TextBlock Grid.Row="4" Text="Selected evidence" Margin="0,9,0,3" FontWeight="SemiBold"/>
      <TextBox Grid.Row="5" x:Name="Evidence" IsReadOnly="True" VerticalScrollBarVisibility="Auto" TextWrapping="Wrap" AutomationProperties.Name="Selected evidence"/>
    </Grid>
  </Grid>
</Window>
'@
    $reader=[Xml.XmlNodeReader]::new($layout)
    try { $window=[Windows.Markup.XamlReader]::Load($reader) } finally { $reader.Close() }
    $view=@{}
    foreach ($name in @('Version','Navigation','Heading','Description','InputLabel','Input','OtherLabel','Other','Collect','Cancel','Filter','Busy','Status','Results','Evidence')) {
        $view[$name]=$window.FindName($name)
    }
    $dispatcher=@{Active=$null; Cache=@{}; Rows=@(); Closing=$false; Last=$null; Collection=$null}
    $window.Tag=$dispatcher
    $view.Version.Text='Release candidate ' + $catalog.Version
    $timer=[Windows.Threading.DispatcherTimer]::new()
    $timer.Interval=[timespan]::FromMilliseconds(80)
    $makeRows=(Get-Command ConvertTo-WinCareRows).ScriptBlock
    $start=(Get-Command Start-WinCareRequest).ScriptBlock
    $receive=(Get-Command Receive-WinCareRequest).ScriptBlock
    $stop=(Get-Command Stop-WinCareRequest).ScriptBlock
    $filterRows={
        param($row)
        $text=$view.Filter.Text.Trim()
        if (-not $text) { return $true }
        return ((@($row.Kind,$row.Name,$row.Source,$row.State,$row.Detail) -join ' ').IndexOf($text,[StringComparison]::OrdinalIgnoreCase) -ge 0)
    }.GetNewClosure()
    $display={
        param($response)
        $dispatcher.Last=$response
        $view.Evidence.Clear()
        $wrapper=[Collections.ObjectModel.ObservableCollection[object]]::new()
        foreach ($row in (& $makeRows $response | Select-Object -First 2501)) { $wrapper.Add($row) }
        $limited=$wrapper.Count -gt 2500
        if ($limited) { $wrapper.RemoveAt(2500) }
        $dispatcher.Rows=$wrapper
        $dispatcher.Collection=[Windows.Data.CollectionViewSource]::GetDefaultView($wrapper)
        $dispatcher.Collection.Filter=[Predicate[object]]$filterRows
        $view.Results.ItemsSource=$dispatcher.Collection
        $time='';$quality=''
        if ($response.result -and $response.result.PSObject.Properties['completedAtUtc']) {
            $time=' | Observed: ' + ([datetimeoffset]$response.result.completedAtUtc).ToString('u')
            $quality=' | Quality: ' + $response.result.dataQuality
        }
        $view.Collect.Content='_Refresh'
        $view.Status.Text=('{0}{1}{2} | {3} ms {4}' -f $response.status,$quality,$time,$response.elapsedMs,$response.message).Trim()
        if ($limited) { $view.Status.Text+=' | First 2,500 rows shown. Export for the full result.' }
    }.GetNewClosure()
    $view.Filter.Add_TextChanged({ if ($dispatcher.Collection) { $dispatcher.Collection.Refresh() } }.GetNewClosure())
    $view.Results.Add_SelectionChanged({
        $row=$view.Results.SelectedItem
        if ($row) { $view.Evidence.Text=($row.Raw | ConvertTo-Json -Depth 12) }
    }.GetNewClosure())
    $view.Navigation.Add_SelectionChanged({
        $item=$view.Navigation.SelectedItem
        if (-not $item) { return }
        $view.Heading.Text=$item.Name
        $view.Description.Text=$item.Description
        $view.Input.Clear()
        $view.Other.Clear()
        $view.InputLabel.Text=switch ($item.Input) {
            'Root' {'Local folder path'} 'OptionalRoot' {'Local project root (optional)'} 'Csv' {'Local SRUM CSV file'}
            'Pair' {'Before snapshot JSON path'} 'Folder' {'Existing local export folder'} 'Port' {'Port number'}
            'Record' {'Inspector record identifier'} default {''}
        }
        $view.OtherLabel.Text=if ($item.Input -eq 'Pair') { 'After snapshot JSON path' } else { '' }
        $view.InputLabel.Visibility=$view.Input.Visibility=if ($item.Input -eq 'None') { 'Collapsed' } else { 'Visible' }
        $view.OtherLabel.Visibility=$view.Other.Visibility=if ($item.Input -eq 'Pair') { 'Visible' } else { 'Collapsed' }
        $view.Filter.Clear()
        $view.Evidence.Clear()
        if ($dispatcher.Cache.ContainsKey($item.Id)) { & $display $dispatcher.Cache[$item.Id] }
        else {
            $view.Results.ItemsSource=$null
            $dispatcher.Collection=$null
            $dispatcher.Last=$null
            $view.Collect.Content='_Collect'
            $view.Status.Text='Choose Collect to retrieve evidence.'
        }
    }.GetNewClosure())
    $view.Collect.Add_Click({
        if ($dispatcher.Active -or -not $view.Navigation.SelectedItem) { return }
        try {
            $dispatcher.Active=& $start -Feature $view.Navigation.SelectedItem.Id -EngineRoot $EngineRoot -InputValue $view.Input.Text -OtherInput $view.Other.Text
            $view.Navigation.IsEnabled=$view.Collect.IsEnabled=$view.Input.IsEnabled=$view.Other.IsEnabled=$false
            $view.Cancel.IsEnabled=$true
            $view.Busy.Visibility='Visible'
            $view.Status.Text='Collecting evidence...'
            $timer.Start()
        } catch { $view.Status.Text='The request could not start.' }
    }.GetNewClosure())
    $view.Cancel.Add_Click({
        if ($dispatcher.Active) {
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
        $view.Cancel.IsEnabled=$false
        $view.Busy.Visibility='Collapsed'
        if ($response.status -in @('Completed','Partial')) { $dispatcher.Cache[$response.feature]=$response }
        & $display $response
        if ($dispatcher.Closing) { $window.Close() }
    }.GetNewClosure())
    $window.Add_Closing({
        param($sender,$event)
        if ($dispatcher.Active) {
            $event.Cancel=$true
            $dispatcher.Closing=$true
            & $stop -Operation $dispatcher.Active
        }
    }.GetNewClosure())
    $view.Navigation.ItemsSource=@($catalog.Items | ForEach-Object { [pscustomobject]$_ })
    $view.Navigation.SelectedIndex=0
    return $window
}

Export-ModuleMember -Function New-WinCareWindow
