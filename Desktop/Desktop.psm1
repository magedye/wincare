#requires -Version 5.1
<#
.SYNOPSIS
    WinCare Desktop Shell - Modern WPF UI with Light/Dark/System themes,
    searchable grouped navigation, Favorites, Settings Center, History & Data Management,
    specialized columns, KPI summary cards, structured evidence, and governed actions.
#>
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Requests.psm1') -DisableNameChecking -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'Settings.psm1') -DisableNameChecking -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'Theme.psm1') -DisableNameChecking -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'DesktopLogic.psm1') -DisableNameChecking -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking -ErrorAction Stop

function Test-WinCareIsElevated {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        try { return ([Security.Principal.WindowsPrincipal]::new($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
        finally { $id.Dispose() }
    }
    catch { return $false }
}

function New-WinCareWindow {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$EngineRoot)
    $script:wcEngineRoot = $EngineRoot
    Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms
    $script:wcCatalog = Get-WinCareCatalog
    $prefs = Get-WinCarePreferences
    $script:wcIsElevated = Test-WinCareIsElevated

    [xml]$layout = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
      Title="WinCare" Width="1024" Height="640" MinWidth="640" MinHeight="440"
        WindowStartupLocation="CenterScreen" FontFamily="Segoe UI" FontSize="13">
  <Window.Resources>
    <Style TargetType="{x:Type DataGridColumnHeader}">
      <Setter Property="Background" Value="{DynamicResource Brush.GridHeaderBg}"/>
      <Setter Property="Foreground" Value="{DynamicResource Brush.TextPrimary}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Brush.CardBorder}"/>
      <Setter Property="BorderThickness" Value="0,0,1,1"/>
      <Setter Property="Padding" Value="9,6"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="HorizontalContentAlignment" Value="Left"/>
    </Style>
    <Style TargetType="{x:Type DataGridRow}">
      <Setter Property="Background" Value="{DynamicResource Brush.SurfaceBg}"/>
      <Setter Property="Foreground" Value="{DynamicResource Brush.TextPrimary}"/>
      <Style.Triggers>
        <DataTrigger Binding="{Binding SeverityLevel}" Value="Error">
          <Setter Property="Background" Value="{DynamicResource Brush.StatusErrBg}"/>
          <Setter Property="Foreground" Value="{DynamicResource Brush.StatusErrFg}"/>
        </DataTrigger>
        <DataTrigger Binding="{Binding SeverityLevel}" Value="Warning">
          <Setter Property="Background" Value="{DynamicResource Brush.StatusWarnBg}"/>
          <Setter Property="Foreground" Value="{DynamicResource Brush.StatusWarnFg}"/>
        </DataTrigger>
        <Trigger Property="IsMouseOver" Value="True">
          <Setter Property="Background" Value="{DynamicResource Brush.GridHoverBg}"/>
        </Trigger>
        <Trigger Property="IsSelected" Value="True">
          <Setter Property="Background" Value="{DynamicResource Brush.SelectionBg}"/>
          <Setter Property="Foreground" Value="{DynamicResource Brush.SelectionFg}"/>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="{x:Type DataGridCell}">
      <Setter Property="Padding" Value="7,3"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Style.Triggers>
        <Trigger Property="IsSelected" Value="True">
          <Setter Property="Background" Value="{DynamicResource Brush.SelectionBg}"/>
          <Setter Property="Foreground" Value="{DynamicResource Brush.SelectionFg}"/>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="{x:Type TextBox}">
      <Setter Property="Background" Value="{DynamicResource Brush.InputBg}"/>
      <Setter Property="Foreground" Value="{DynamicResource Brush.TextPrimary}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Brush.InputBorder}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CaretBrush" Value="{DynamicResource Brush.TextPrimary}"/>
      <Style.Triggers>
        <Trigger Property="IsKeyboardFocused" Value="True">
          <Setter Property="BorderBrush" Value="{DynamicResource Brush.FocusBorder}"/>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="{x:Type CheckBox}">
      <Setter Property="Foreground" Value="{DynamicResource Brush.TextPrimary}"/>
    </Style>
    <Style TargetType="{x:Type Expander}">
      <Setter Property="Foreground" Value="{DynamicResource Brush.TextPrimary}"/>
    </Style>
    <Style TargetType="{x:Type ComboBoxItem}">
      <Setter Property="Background" Value="{DynamicResource Brush.PopupBg}"/>
      <Setter Property="Foreground" Value="{DynamicResource Brush.TextPrimary}"/>
      <Setter Property="Padding" Value="8,5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="{x:Type ComboBoxItem}">
            <Border x:Name="ItemBd" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True">
                <Setter TargetName="ItemBd" Property="Background" Value="{DynamicResource Brush.PopupHoverBg}"/>
              </Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="ItemBd" Property="Background" Value="{DynamicResource Brush.SelectionBg}"/>
                <Setter Property="Foreground" Value="{DynamicResource Brush.SelectionFg}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="{x:Type ComboBox}">
      <Setter Property="Background" Value="{DynamicResource Brush.InputBg}"/>
      <Setter Property="Foreground" Value="{DynamicResource Brush.TextPrimary}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Brush.InputBorder}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="7,3,24,3"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="{x:Type ComboBox}">
            <Grid>
              <ToggleButton x:Name="ToggleButton" Focusable="False" ClickMode="Press"
                            IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="{x:Type ToggleButton}">
                    <Border x:Name="Bd" Background="{DynamicResource Brush.InputBg}" BorderBrush="{DynamicResource Brush.InputBorder}" BorderThickness="1" CornerRadius="4">
                      <Grid>
                        <Grid.ColumnDefinitions>
                          <ColumnDefinition Width="*"/>
                          <ColumnDefinition Width="22"/>
                        </Grid.ColumnDefinitions>
                        <TextBlock Grid.Column="1" Text="&#x25BE;" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="{DynamicResource Brush.TextSecondary}" FontSize="{DynamicResource FontSize.Caption}"/>
                      </Grid>
                    </Border>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True">
                        <Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Brush.FocusBorder}"/>
                      </Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <ContentPresenter x:Name="ContentSite" IsHitTestVisible="False"
                                Content="{TemplateBinding SelectionBoxItem}"
                                ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"
                                Margin="{TemplateBinding Padding}" VerticalAlignment="Center" HorizontalAlignment="Left"/>
              <Popup x:Name="Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                <Border Background="{DynamicResource Brush.PopupBg}" BorderBrush="{DynamicResource Brush.PopupBorder}" BorderThickness="1" CornerRadius="4"
                        MinWidth="{TemplateBinding ActualWidth}" MaxHeight="260" Margin="0,2,0,0">
                  <ScrollViewer SnapsToDevicePixels="True" VerticalScrollBarVisibility="Auto">
                    <StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Contained"/>
                  </ScrollViewer>
                </Border>
              </Popup>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.52"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="{x:Type Button}">
      <Setter Property="Background" Value="{DynamicResource Brush.BtnViewBg}"/>
      <Setter Property="Foreground" Value="{DynamicResource Brush.BtnViewFg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Brush.CardBorder}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="{x:Type Button}">
            <Border x:Name="BtnBd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" RecognizesAccessKey="True"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="BtnBd" Property="Opacity" Value="0.90"/>
                <Setter TargetName="BtnBd" Property="BorderBrush" Value="{DynamicResource Brush.FocusBorder}"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="BtnBd" Property="Opacity" Value="0.80"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="BtnBd" Property="Opacity" Value="0.46"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <Grid>
    <Grid.ColumnDefinitions>
      <ColumnDefinition x:Name="SidebarCol" Width="0.22*" MinWidth="150" MaxWidth="380"/>
      <ColumnDefinition Width="4"/>
      <ColumnDefinition Width="*"/>
    </Grid.ColumnDefinitions>

    <!-- Collapsible, Searchable Navigation Sidebar with Pinned Favorites -->
    <Border x:Name="SidebarBorder" Grid.Column="0" Background="{DynamicResource Brush.SidebarBg}" Padding="14,14,12,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Top" Margin="0,0,0,10">
          <DockPanel>
            <Button x:Name="ThemeQuickToggle" DockPanel.Dock="Right" Content="Theme" Padding="8,2" FontSize="{DynamicResource FontSize.Caption}" ToolTip="Cycle Light / Dark / System theme"/>
            <TextBlock Text="WinCare" Foreground="White" FontSize="{DynamicResource FontSize.Brand}" FontWeight="SemiBold"/>
          </DockPanel>
          <TextBlock x:Name="SubtitleText" Text="Windows diagnostics &amp; governed management" Foreground="{DynamicResource Brush.SidebarMutedText}" FontSize="{DynamicResource FontSize.Caption}" Margin="0,1,0,8"/>
          <DockPanel>
            <Button x:Name="ClearNavSearch" DockPanel.Dock="Right" Content="&#x2715;" Width="26" Height="27" Padding="0" Margin="4,0,0,0" Visibility="Collapsed" ToolTip="Clear feature filter"/>
            <TextBox x:Name="NavSearch" Height="27" Padding="6,3" VerticalContentAlignment="Center" AutomationProperties.Name="Search navigation features" ToolTip="Search features by name, category, or purpose"/>
          </DockPanel>
        </StackPanel>

        <StackPanel DockPanel.Dock="Bottom" Margin="0,10,0,0">
          <TextBlock x:Name="PrivilegeBadge" Foreground="#CBD5E1" FontSize="{DynamicResource FontSize.Caption}" Margin="0,0,0,2"/>
          <TextBlock x:Name="Version" Foreground="#93C5FD" FontSize="{DynamicResource FontSize.Caption}"/>
        </StackPanel>

        <ListBox x:Name="Navigation" DisplayMemberPath="DisplayTitle" AutomationProperties.Name="Features"
                 Background="Transparent" BorderThickness="0" Foreground="{DynamicResource Brush.SidebarText}"
                 VirtualizingPanel.IsVirtualizingWhenGrouping="True" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
          <ListBox.ItemContainerStyle>
            <Style TargetType="{x:Type ListBoxItem}">
              <Setter Property="Padding" Value="8,5"/>
              <Setter Property="Margin" Value="0,1"/>
              <Setter Property="Foreground" Value="{DynamicResource Brush.SidebarText}"/>
              <Setter Property="Template">
                <Setter.Value>
                  <ControlTemplate TargetType="{x:Type ListBoxItem}">
                    <Border x:Name="NavItemBd" Background="Transparent" CornerRadius="4" Padding="{TemplateBinding Padding}">
                      <ContentPresenter/>
                    </Border>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True">
                        <Setter TargetName="NavItemBd" Property="Background" Value="{DynamicResource Brush.SidebarHoverBg}"/>
                      </Trigger>
                      <Trigger Property="IsSelected" Value="True">
                        <Setter TargetName="NavItemBd" Property="Background" Value="{DynamicResource Brush.SidebarSelectedBg}"/>
                        <Setter Property="Foreground" Value="#FFFFFF"/>
                        <Setter Property="FontWeight" Value="SemiBold"/>
                      </Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </Setter.Value>
              </Setter>
            </Style>
          </ListBox.ItemContainerStyle>
          <ListBox.GroupStyle>
            <GroupStyle>
              <GroupStyle.ContainerStyle>
                <Style TargetType="{x:Type GroupItem}">
                  <Setter Property="Template">
                    <Setter.Value>
                      <ControlTemplate TargetType="{x:Type GroupItem}">
                        <Expander IsExpanded="True" Foreground="#93C5FD" Margin="0,4,0,2">
                          <Expander.Header>
                            <TextBlock Text="{Binding Name}" FontWeight="SemiBold" FontSize="{DynamicResource FontSize.Caption}" Foreground="#93C5FD"/>
                          </Expander.Header>
                          <ItemsPresenter Margin="4,2,0,2"/>
                        </Expander>
                      </ControlTemplate>
                    </Setter.Value>
                  </Setter>
                </Style>
              </GroupStyle.ContainerStyle>
            </GroupStyle>
          </ListBox.GroupStyle>
        </ListBox>
      </DockPanel>
    </Border>

    <GridSplitter Grid.Column="1" Width="4" HorizontalAlignment="Stretch" Background="{DynamicResource Brush.CardBorder}" ResizeBehavior="PreviousAndNext"/>

    <!-- Main Workspace -->
    <Grid Grid.Column="2" Margin="18,14">
      <Grid.RowDefinitions>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>
      <ScrollViewer Grid.Row="0" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
        <Grid>
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="2*" MinHeight="100"/>
            <RowDefinition Height="5"/>
            <RowDefinition x:Name="EvidenceRow" Height="*" MinHeight="72"/>
          </Grid.RowDefinitions>

      <!-- Header + Pin Favorite + Quick Banners -->
      <StackPanel Grid.Row="0">
        <DockPanel>
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <Button x:Name="PinFavorite" Content="&#x2606; Pin" Padding="10,4" Margin="0,0,6,0" ToolTip="Pin or unpin this feature in Favorites"/>
            <Button x:Name="OpenSettingsBtn" Content="&#x2699; Settings" Padding="10,4" ToolTip="Open Settings Center"/>
          </StackPanel>
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock x:Name="Heading" FontSize="{DynamicResource FontSize.Title}" Foreground="{DynamicResource Brush.TextPrimary}" FontWeight="SemiBold" VerticalAlignment="Center"/>
            <Border x:Name="FamilyBadge" Background="{DynamicResource Brush.CardBg}" BorderBrush="{DynamicResource Brush.CardBorder}" BorderThickness="1" CornerRadius="10" Padding="8,2" Margin="10,0,0,0" VerticalAlignment="Center">
              <TextBlock x:Name="FamilyBadgeText" FontSize="{DynamicResource FontSize.Caption}" FontWeight="SemiBold" Foreground="{DynamicResource Brush.TextSecondary}"/>
            </Border>
            <Border x:Name="SafetyBadge" Background="{DynamicResource Brush.BannerInfoBg}" BorderBrush="{DynamicResource Brush.BannerInfoBorder}" BorderThickness="1" CornerRadius="10" Padding="8,2" Margin="6,0,0,0" VerticalAlignment="Center">
              <TextBlock x:Name="SafetyBadgeText" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.BannerInfoFg}"/>
            </Border>
          </StackPanel>
        </DockPanel>
        <TextBlock x:Name="Description" Margin="0,3,0,8" Foreground="{DynamicResource Brush.TextSecondary}" TextWrapping="Wrap"/>

        <Border x:Name="PrivilegeBanner" Visibility="Collapsed" Background="{DynamicResource Brush.BannerWarnBg}" BorderBrush="{DynamicResource Brush.BannerWarnBorder}" BorderThickness="1" CornerRadius="5" Padding="10,6" Margin="0,0,0,6">
          <TextBlock x:Name="PrivilegeBannerText" Foreground="{DynamicResource Brush.BannerWarnFg}" TextWrapping="Wrap" FontSize="{DynamicResource FontSize.Base}"/>
        </Border>
        <Border x:Name="HistoricalBanner" Visibility="Collapsed" Background="{DynamicResource Brush.BannerInfoBg}" BorderBrush="{DynamicResource Brush.BannerInfoBorder}" BorderThickness="1" CornerRadius="5" Padding="10,6" Margin="0,0,0,6">
          <TextBlock x:Name="HistoricalBannerText" Foreground="{DynamicResource Brush.BannerInfoFg}" TextWrapping="Wrap" FontSize="{DynamicResource FontSize.Base}"/>
        </Border>
        <Border x:Name="ContextBanner" Visibility="Collapsed" Background="{DynamicResource Brush.BannerInfoBg}" BorderBrush="{DynamicResource Brush.FocusBorder}" BorderThickness="1" CornerRadius="5" Padding="10,6" Margin="0,0,0,6">
          <DockPanel>
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="8,0,0,0">
              <Button x:Name="ReturnContextBtn" Content="&#x2190; Return" Padding="8,2" FontSize="{DynamicResource FontSize.Caption}" Margin="0,0,5,0" ToolTip="Return to the previous view and restore its filter"/>
              <Button x:Name="ClearContextBtn" Content="&#x2715;" Padding="6,2" FontSize="{DynamicResource FontSize.Caption}" ToolTip="Dismiss navigation context"/>
            </StackPanel>
            <TextBlock x:Name="ContextBannerText" Foreground="{DynamicResource Brush.BannerInfoFg}" TextWrapping="Wrap" FontSize="{DynamicResource FontSize.Base}" VerticalAlignment="Center"/>
          </DockPanel>
        </Border>
      </StackPanel>

      <!-- 4 Truthful State-Aware KPI Summary Cards + Guided Dashboard Strip + Real-Evidence Meters -->
      <StackPanel Grid.Row="1">
        <UniformGrid x:Name="CardsPanel" Columns="4" Margin="0,0,0,8">
          <Border Background="{DynamicResource Brush.CardBg}" BorderBrush="{DynamicResource Brush.CardBorder}" BorderThickness="1" CornerRadius="6" Margin="0,0,6,0">
            <StackPanel>
              <Border x:Name="Card0Accent" Height="3" CornerRadius="5,5,0,0" Background="{DynamicResource Brush.CardBorder}"/>
              <StackPanel Margin="10,6,10,7">
                <TextBlock x:Name="Card0Label" Text="Records" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextMuted}"/>
                <TextBlock x:Name="Card0Value" Text="--" FontSize="{DynamicResource FontSize.Metric}" FontWeight="SemiBold" Foreground="{DynamicResource Brush.TextPrimary}"/>
                <TextBlock x:Name="Card0Sub" Text="Not scanned yet" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextSecondary}"/>
              </StackPanel>
            </StackPanel>
          </Border>
          <Border Background="{DynamicResource Brush.CardBg}" BorderBrush="{DynamicResource Brush.CardBorder}" BorderThickness="1" CornerRadius="6" Margin="0,0,6,0">
            <StackPanel>
              <Border x:Name="Card1Accent" Height="3" CornerRadius="5,5,0,0" Background="{DynamicResource Brush.CardBorder}"/>
              <StackPanel Margin="10,6,10,7">
                <TextBlock x:Name="Card1Label" Text="Findings / Alerts" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextMuted}"/>
                <TextBlock x:Name="Card1Value" Text="Not scanned" FontSize="{DynamicResource FontSize.Metric}" FontWeight="SemiBold" Foreground="{DynamicResource Brush.TextPrimary}"/>
                <TextBlock x:Name="Card1Sub" Text="Collect evidence first" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextSecondary}"/>
              </StackPanel>
            </StackPanel>
          </Border>
          <Border Background="{DynamicResource Brush.CardBg}" BorderBrush="{DynamicResource Brush.CardBorder}" BorderThickness="1" CornerRadius="6" Margin="0,0,6,0">
            <StackPanel>
              <Border x:Name="Card2Accent" Height="3" CornerRadius="5,5,0,0" Background="{DynamicResource Brush.CardBorder}"/>
              <StackPanel Margin="10,6,10,7">
                <TextBlock x:Name="Card2Label" Text="Coverage" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextMuted}"/>
                <TextBlock x:Name="Card2Value" Text="Not scanned" FontSize="{DynamicResource FontSize.Metric}" FontWeight="SemiBold" Foreground="{DynamicResource Brush.TextPrimary}"/>
                <TextBlock x:Name="Card2Sub" Text="No sources queried" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextSecondary}"/>
              </StackPanel>
            </StackPanel>
          </Border>
          <Border Background="{DynamicResource Brush.CardBg}" BorderBrush="{DynamicResource Brush.CardBorder}" BorderThickness="1" CornerRadius="6">
            <StackPanel>
              <Border x:Name="Card3Accent" Height="3" CornerRadius="5,5,0,0" Background="{DynamicResource Brush.CardBorder}"/>
              <StackPanel Margin="10,6,10,7">
                <TextBlock x:Name="Card3Label" Text="Observation State" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextMuted}"/>
                <TextBlock x:Name="Card3Value" Text="Not scanned" FontSize="{DynamicResource FontSize.Metric}" FontWeight="SemiBold" Foreground="{DynamicResource Brush.TextPrimary}"/>
                <TextBlock x:Name="Card3Sub" Text="Select Collect to begin" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextSecondary}"/>
              </StackPanel>
            </StackPanel>
          </Border>
        </UniformGrid>

        <!-- Guided Dashboard Workflow Bar (Visible on Dashboard; navigation-only, no auto-scans) -->
        <Border x:Name="DashboardQuickBar" Visibility="Collapsed" Background="{DynamicResource Brush.CardBg}" BorderBrush="{DynamicResource Brush.CardBorder}" BorderThickness="1" CornerRadius="6" Padding="10,7" Margin="0,0,0,8">
          <StackPanel>
            <TextBlock Text="Guided Workflow: Understand &#x2192; Diagnose &#x2192; Investigate &#x2192; Review Evidence &#x2192; Decide &#x2192; Act &#x2192; Verify &#x2192; Compare" FontSize="{DynamicResource FontSize.Caption}" FontWeight="SemiBold" Foreground="{DynamicResource Brush.TextMuted}" Margin="0,0,0,6"/>
            <WrapPanel>
              <Button x:Name="QuickReadiness" Content="1. Readiness" Padding="10,4" Margin="0,0,6,3" ToolTip="Check host permissions and evidence coverage"/>
              <Button x:Name="QuickSystem" Content="2. System health" Padding="10,4" Margin="0,0,6,3" ToolTip="Inspect Windows build, memory, and local disks"/>
              <Button x:Name="QuickDiagnostics" Content="3. Health diagnostics" Padding="10,4" Margin="0,0,6,3" ToolTip="Run Quick, Standard, Full, or Custom LSDR diagnostic scans"/>
              <Button x:Name="QuickInventory" Content="4. Processes &amp; startup" Padding="10,4" Margin="0,0,6,3" ToolTip="Investigate processes, services, startup entries, and tasks"/>
              <Button x:Name="QuickNetwork" Content="5. Network" Padding="10,4" Margin="0,0,6,3" ToolTip="Inspect interfaces, routes, DNS, and endpoints"/>
              <Button x:Name="QuickHistory" Content="6. History &amp; baselines" Padding="10,4" Margin="0,0,6,3" ToolTip="Browse and compare stored SQLite observations"/>
              <Button x:Name="QuickActionHistory" Content="7. Audit &amp; recovery" Padding="10,4" Margin="0,0,0,3" ToolTip="Review hash-chained action history and recovery custody"/>
            </WrapPanel>
          </StackPanel>
        </Border>

        <!-- Real-Evidence Visual Overview Meters (Visible only when measured observations exist) -->
        <Border x:Name="VisualOverviewPanel" Visibility="Collapsed" Background="{DynamicResource Brush.CardBg}" BorderBrush="{DynamicResource Brush.CardBorder}" BorderThickness="1" CornerRadius="6" Padding="10,7" Margin="0,0,0,8">
          <UniformGrid x:Name="VisualMetersHost" Rows="1"/>
        </Border>
      </StackPanel>

      <!-- Request Inputs, Options, Specialized Action Bars & Results Toolbar -->
      <StackPanel Grid.Row="2">
        <Grid Margin="0,0,0,2">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="10"/>
            <ColumnDefinition x:Name="OtherInputCol" Width="Auto"/>
          </Grid.ColumnDefinitions>
          <StackPanel Grid.Column="0">
            <TextBlock x:Name="InputLabel" Foreground="{DynamicResource Brush.TextPrimary}" FontSize="{DynamicResource FontSize.Caption}"/>
            <DockPanel Margin="0,2,0,3">
              <Button x:Name="Browse" DockPanel.Dock="Right" Content="Browse..." Margin="6,0,0,0" Padding="9,2"/>
              <TextBox x:Name="Input" AutomationProperties.Name="Request input" Padding="5,2"/>
            </DockPanel>
          </StackPanel>
          <StackPanel x:Name="OtherInputPanel" Grid.Column="2" MinWidth="180">
            <TextBlock x:Name="OtherLabel" Foreground="{DynamicResource Brush.TextPrimary}" FontSize="{DynamicResource FontSize.Caption}"/>
            <DockPanel Margin="0,2,0,3">
              <Button x:Name="BrowseOther" DockPanel.Dock="Right" Content="Browse..." AutomationProperties.Name="Browse for after snapshot" Margin="6,0,0,0" Padding="9,2"/>
              <TextBox x:Name="Other" AutomationProperties.Name="Second request input" Padding="5,2"/>
            </DockPanel>
          </StackPanel>
        </Grid>
        <WrapPanel x:Name="OptionsPanel" Margin="0,0,0,3"/>
        <TextBlock x:Name="ApprovalHint" TextWrapping="Wrap" Visibility="Collapsed" Foreground="{DynamicResource Brush.BannerWarnFg}" Margin="0,2,0,5"/>

        <!-- Dedicated Interactive Settings Center Panel (Visible on Settings route) -->
        <Border x:Name="SettingsPanel" Visibility="Collapsed" Background="{DynamicResource Brush.CardBg}" BorderBrush="{DynamicResource Brush.CardBorder}" BorderThickness="1" CornerRadius="6" Padding="10,7" Margin="0,0,0,6">
          <ScrollViewer x:Name="SettingsScroll" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
          <StackPanel>
            <TextBlock Text="WinCare Preferences (Applied immediately; separated from trusted policies and approvals)" FontWeight="SemiBold" Foreground="{DynamicResource Brush.TextPrimary}" Margin="0,0,0,6"/>
            <WrapPanel>
              <StackPanel Margin="0,0,12,4">
                <TextBlock Text="Theme" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextSecondary}"/>
                <ComboBox x:Name="SetTheme" Width="110"/>
              </StackPanel>
              <StackPanel Margin="0,0,14,6">
                <TextBlock Text="Font size" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextSecondary}"/>
                <ComboBox x:Name="SetFontSize" Width="105"/>
              </StackPanel>
              <StackPanel Margin="0,0,14,6">
                <TextBlock Text="Density" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextSecondary}"/>
                <ComboBox x:Name="SetDensity" Width="115"/>
              </StackPanel>
              <StackPanel Margin="0,0,14,6">
                <TextBlock Text="Startup page" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextSecondary}"/>
                <ComboBox x:Name="SetStartupPage" Width="130"/>
              </StackPanel>
              <StackPanel Margin="0,0,14,6">
                <TextBlock Text="Time format" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextSecondary}"/>
                <ComboBox x:Name="SetTimeFormat" Width="95"/>
              </StackPanel>
              <StackPanel Margin="0,0,14,6">
                <TextBlock Text="Default health profile" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextSecondary}"/>
                <ComboBox x:Name="SetHealthProfile" Width="105"/>
              </StackPanel>
              <StackPanel Margin="0,0,14,6">
                <TextBlock Text="Export format" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextSecondary}"/>
                <ComboBox x:Name="SetExportFormat" Width="95"/>
              </StackPanel>
              <StackPanel Margin="0,0,14,6">
                <TextBlock Text="Retention (days)" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextSecondary}"/>
                <TextBox x:Name="SetRetentionDays" Width="80" Padding="4,2"/>
              </StackPanel>
              <StackPanel Margin="0,0,14,6">
                <TextBlock Text="Default view mode" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextSecondary}"/>
                <ComboBox x:Name="SetViewMode" Width="105" AutomationProperties.Name="Default view mode"/>
              </StackPanel>
              <StackPanel Margin="0,0,14,6">
                <TextBlock Text="Max display rows" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextSecondary}"/>
                <TextBox x:Name="SetMaxRows" Width="80" Padding="4,2" AutomationProperties.Name="Maximum display rows"/>
              </StackPanel>
            </WrapPanel>
            <WrapPanel Margin="0,4,0,6">
              <CheckBox x:Name="SetAutoSaveHistory" Content="Auto-save observations to shared SQLite history" Margin="0,0,16,4" Foreground="{DynamicResource Brush.TextPrimary}"/>
              <CheckBox x:Name="SetReuseProof" Content="Reuse verified session engine proof for read-only views" Margin="0,0,16,4" Foreground="{DynamicResource Brush.TextPrimary}"/>
              <CheckBox x:Name="SetOpenFavorites" Content="Start on Favorites view" Margin="0,0,16,4" Foreground="{DynamicResource Brush.TextPrimary}"/>
              <CheckBox x:Name="SetShareSafe" Content="ShareSafe report masking" Margin="0,0,16,4" Foreground="{DynamicResource Brush.TextPrimary}"/>
            </WrapPanel>
            <WrapPanel>
              <Button x:Name="SaveSettingsBtn" Content="&#x2714; Save settings" Padding="12,4" Margin="0,0,8,0"/>
              <Button x:Name="ResetAppearanceBtn" Content="Reset appearance" Padding="10,4" Margin="0,0,8,0"/>
              <Button x:Name="RestoreDefaultsBtn" Content="Restore defaults" Padding="10,4" Margin="0,0,8,0"/>
              <Button x:Name="ExportSettingsBtn" Content="&#x2B07; Export settings" Padding="10,4" Margin="0,0,8,0"/>
              <Button x:Name="ImportSettingsBtn" Content="&#x2B06; Import settings" Padding="10,4"/>
            </WrapPanel>
          </StackPanel>
          </ScrollViewer>
        </Border>

        <!-- Dedicated History & Data Management Action Bar -->
        <WrapPanel x:Name="HistoryBar" Visibility="Collapsed" Margin="0,0,0,6">
          <Button x:Name="HistOpenBtn" Content="&#x2197; Open saved" Padding="8,3" Margin="0,0,5,4"/>
          <Button x:Name="HistPinBtn" Content="&#x2605; Pin" Padding="8,3" Margin="0,0,5,4"/>
          <Button x:Name="HistUnpinBtn" Content="Unpin" Padding="8,3" Margin="0,0,5,4"/>
          <Button x:Name="HistArchiveBtn" Content="Archive" Padding="8,3" Margin="0,0,5,4"/>
          <Button x:Name="HistUnarchiveBtn" Content="Unarchive" Padding="8,3" Margin="0,0,5,4"/>
          <Button x:Name="HistAnnotateBtn" Content="Annotate" Padding="8,3" Margin="0,0,5,4"/>
          <Button x:Name="HistBaselineBtn" Content="Save baseline" Padding="8,3" Margin="0,0,5,4"/>
          <Button x:Name="HistCompareBtn" Content="Compare selected" Padding="8,3" Margin="0,0,5,4"/>
          <Button x:Name="HistDeleteBtn" Content="&#x26A0; Delete record" Padding="8,3" Margin="0,0,5,4"/>
          <Button x:Name="HistIntegrityBtn" Content="Check integrity" Padding="8,3" Margin="0,0,5,4"/>
          <Button x:Name="HistBackupBtn" Content="&#x2B07; Backup DB" Padding="8,3" Margin="0,0,5,4"/>
          <Button x:Name="HistRestoreBtn" Content="&#x2B06; Restore DB" Padding="8,3" Margin="0,0,5,4"/>
          <Button x:Name="HistImportBtn" Content="Import legacy" Padding="8,3" Margin="0,0,5,4"/>
          <Button x:Name="HistRetentionBtn" Content="Run retention" Padding="8,3" Margin="0,0,5,4"/>
        </WrapPanel>

        <!-- Dedicated Favorites Action Bar -->
        <WrapPanel x:Name="FavoritesBar" Visibility="Collapsed" Margin="0,0,0,6">
          <Button x:Name="FavOpenBtn" Content="&#x2197; Open feature (no collect)" Padding="10,3" Margin="0,0,6,4"/>
          <Button x:Name="FavUpBtn" Content="&#x25B2; Move up" Padding="9,3" Margin="0,0,6,4"/>
          <Button x:Name="FavDownBtn" Content="&#x25BC; Move down" Padding="9,3" Margin="0,0,6,4"/>
          <Button x:Name="FavRemoveBtn" Content="Unpin" Padding="9,3" Margin="0,0,6,4"/>
        </WrapPanel>

        <!-- Unified Results Toolbar -->
        <WrapPanel Margin="0,2,0,6">
          <Button x:Name="Collect" Content="&#x25B6; _Collect" MinWidth="104" Height="30" Margin="0,0,6,0" Padding="10,2" FontWeight="SemiBold"/>
          <Button x:Name="Cancel" Content="&#x23F9; Ca_ncel" MinWidth="84" Height="30" Margin="0,0,8,0" Padding="8,2" IsEnabled="False"/>
          <ComboBox x:Name="Kinds" AutomationProperties.Name="Result kind" Width="128" Height="28" Margin="0,0,6,0"/>
          <ComboBox x:Name="ViewMode" AutomationProperties.Name="View mode" Width="100" Height="28" Margin="0,0,6,0"/>
          <CheckBox x:Name="GroupRows" Content="Group" VerticalAlignment="Center" Margin="2,0,8,0" Foreground="{DynamicResource Brush.TextSecondary}" ToolTip="Group rows by Kind / Category"/>
          <Button x:Name="ResetViewBtn" Content="Reset view" Height="28" Padding="8,2" Margin="6,0,0,0"/>
          <Button x:Name="SavePresetBtn" Content="&#x2605; Save preset" Height="28" Padding="8,2" Margin="6,0,0,0"/>
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock Text="Filter" VerticalAlignment="Center" Margin="0,0,6,0" Foreground="{DynamicResource Brush.TextSecondary}"/>
            <TextBox x:Name="Filter" AutomationProperties.Name="Filter results" Width="160" MinWidth="120" Height="28" VerticalContentAlignment="Center" Padding="5,2"/>
          </StackPanel>
        </WrapPanel>
        <ProgressBar x:Name="Busy" Height="4" Margin="0,0,0,4" Visibility="Collapsed" IsIndeterminate="True"/>
      </StackPanel>

      <TextBlock x:Name="Status" Grid.Row="3" TextWrapping="Wrap" Foreground="{DynamicResource Brush.TextSecondary}" Margin="0,0,0,6"/>

      <!-- Virtualized Specialized DataGrid -->
      <DataGrid Grid.Row="4" x:Name="Results" IsReadOnly="True" AutoGenerateColumns="False" CanUserAddRows="False"
                CanUserSortColumns="True" SelectionMode="Extended"
                EnableRowVirtualization="True" EnableColumnVirtualization="True" GridLinesVisibility="Horizontal"
                HorizontalGridLinesBrush="{DynamicResource Brush.GridLine}"
                RowHeight="{DynamicResource Grid.RowHeight}" Background="{DynamicResource Brush.SurfaceBg}"
                AlternatingRowBackground="{DynamicResource Brush.GridAltRowBg}"
                Foreground="{DynamicResource Brush.TextPrimary}" BorderBrush="{DynamicResource Brush.CardBorder}"
                HeadersVisibility="Column" AutomationProperties.Name="Diagnostic results">
        <DataGrid.GroupStyle>
          <GroupStyle>
            <GroupStyle.HeaderTemplate>
              <DataTemplate>
                <Border Background="{DynamicResource Brush.GridHeaderBg}" BorderBrush="{DynamicResource Brush.CardBorder}" BorderThickness="0,1,0,1" Padding="8,4">
                  <TextBlock Foreground="{DynamicResource Brush.TextPrimary}" FontWeight="SemiBold">
                    <Run Text="{Binding Name, Mode=OneWay}"/>
                    <Run Text=" ("/>
                    <Run Text="{Binding ItemCount, Mode=OneWay}"/>
                    <Run Text=")"/>
                  </TextBlock>
                </Border>
              </DataTemplate>
            </GroupStyle.HeaderTemplate>
          </GroupStyle>
        </DataGrid.GroupStyle>
        <DataGrid.Columns>
          <DataGridTextColumn Header="Kind" Binding="{Binding Kind}" Width="115"/>
          <DataGridTextColumn Header="Name" Binding="{Binding Name}" Width="2*"/>
          <DataGridTextColumn Header="Source" Binding="{Binding Source}" Width="120"/>
          <DataGridTextColumn Header="Status" Binding="{Binding State}" Width="110"/>
          <DataGridTextColumn Header="Detail" Binding="{Binding Detail}" Width="3*"/>
        </DataGrid.Columns>
      </DataGrid>

      <GridSplitter Grid.Row="5" Height="5" HorizontalAlignment="Stretch" Background="{DynamicResource Brush.CardBorder}" ResizeBehavior="PreviousAndNext"/>

      <!-- Structured Evidence + Contextual Action Buttons -->
      <DockPanel Grid.Row="6" Margin="0,4,0,0">
        <WrapPanel DockPanel.Dock="Top" Margin="0,0,0,5">
          <TextBlock Text="Selected evidence" VerticalAlignment="Center" Margin="0,0,8,0" FontWeight="SemiBold" Foreground="{DynamicResource Brush.TextPrimary}"/>
          <Button x:Name="TabSummaryBtn" Content="Summary" Padding="7,2" Margin="0,0,4,2" FontSize="{DynamicResource FontSize.Caption}" ToolTip="Structured summary separating observations, hypotheses, and limitations"/>
          <Button x:Name="TabProvenanceBtn" Content="Provenance &amp; Coverage" Padding="7,2" Margin="0,0,4,2" FontSize="{DynamicResource FontSize.Caption}" ToolTip="Observation freshness, Live vs Historical mode, provider provenance, and safety boundaries"/>
          <Button x:Name="TabRawJsonBtn" Content="Raw JSON" Padding="7,2" Margin="0,0,6,2" FontSize="{DynamicResource FontSize.Caption}" ToolTip="Exact raw JSON payload for selected evidence"/>
          <Button x:Name="EvidenceModeBtn" Content="Raw JSON" Padding="7,2" Margin="0,0,6,2" FontSize="{DynamicResource FontSize.Caption}" Visibility="Collapsed"/>
          <Button x:Name="CopyEvidenceBtn" Content="Copy" Padding="7,2" Margin="0,0,10,2" FontSize="{DynamicResource FontSize.Caption}"/>
          <Button x:Name="UseSelection" Content="Use selection" Margin="0,0,6,2" Padding="7,2" Visibility="Collapsed"/>
          <Button x:Name="OpenRun" Content="Open run" Margin="0,0,6,2" Padding="7,2" Visibility="Collapsed"/>
          <Button x:Name="SaveBaseline" Content="Save as baseline" Margin="0,0,6,2" Padding="7,2" Visibility="Collapsed"/>
          <Button x:Name="UseBefore" Content="Set as before" Margin="0,0,6,2" Padding="7,2" Visibility="Collapsed"/>
          <Button x:Name="UseAfter" Content="Set as after" Margin="0,0,6,2" Padding="7,2" Visibility="Collapsed"/>
          <Button x:Name="InspectCurrent" Content="Inspect current" Margin="0,0,6,2" Padding="7,2" Visibility="Collapsed"/>
          <Button x:Name="InvestigateFinding" Content="&#x2192; Investigate finding" Margin="0,0,6,2" Padding="8,2" Visibility="Collapsed"/>
          <ComboBox x:Name="ServiceOperation" Width="148" Margin="0,0,6,2" Visibility="Collapsed" AutomationProperties.Name="Service operation"/>
          <Button x:Name="PreviewAction" Content="&#x26A1; Preview action" Margin="0,0,6,2" Padding="8,2" Visibility="Collapsed"/>
          <Button x:Name="PreviewTerminate" Content="&#x26A0; Preview termination" Margin="0,0,6,2" Padding="8,2" Visibility="Collapsed"/>
          <Button x:Name="PreviewPurge" Content="&#x26A0; Review permanent removal" Margin="0,0,6,2" Padding="8,2" Visibility="Collapsed"/>
          <Button x:Name="PrepareApproval" Content="&#x26A1; Review approval" Margin="0,0,6,2" Padding="8,2" Visibility="Collapsed"/>
        </WrapPanel>
        <TextBox x:Name="Evidence" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"
                 FontFamily="Consolas" FontSize="{DynamicResource FontSize.Base}" Padding="8,6"
                 Background="{DynamicResource Brush.SurfaceBg}" Foreground="{DynamicResource Brush.TextPrimary}"
                 BorderBrush="{DynamicResource Brush.CardBorder}" AutomationProperties.Name="Selected evidence"/>
      </DockPanel>

          </Grid>
        </ScrollViewer>
        <!-- Footer & Export -->
        <StackPanel Grid.Row="1" Margin="0,4,0,0">
          <Expander x:Name="ReportPanel" Header="Export displayed evidence" IsEnabled="False" IsExpanded="False" Foreground="{DynamicResource Brush.TextPrimary}" Margin="0,0,0,2">
            <DockPanel Margin="0,4,0,2">
              <Button x:Name="Export" DockPanel.Dock="Right" Content="&#x2B07; Export displayed..." Padding="12,3" Margin="6,0,0,0" IsEnabled="False"/>
              <Button x:Name="BrowseExportFolder" DockPanel.Dock="Right" Content="Browse..." Padding="9,3" Margin="6,0,0,0"/>
              <TextBox x:Name="ExportFolder" Height="26" VerticalContentAlignment="Center" Padding="5,2" ToolTip="Target folder for exported reports"/>
            </DockPanel>
          </Expander>
          <TextBlock x:Name="FooterNotice" FontSize="{DynamicResource FontSize.Caption}" Foreground="{DynamicResource Brush.TextMuted}"
                     Text="Local-first Windows PowerShell 5.1 | Read-only default | No automatic system changes"/>
        </StackPanel>
      </Grid>
    </Grid>
</Window>
'@

    $reader = [Xml.XmlNodeReader]::new($layout)
    $script:wcWindow = [Windows.Markup.XamlReader]::Load($reader)
    $window = $script:wcWindow
    $window.Add_SourceInitialized({
      $handle = [Windows.Interop.WindowInteropHelper]::new($window).Handle
      $screen = [Windows.Forms.Screen]::FromHandle($handle)
      $dpi = [Windows.Media.VisualTreeHelper]::GetDpi($window)
      $workWidth = $screen.WorkingArea.Width / $dpi.DpiScaleX
      $workHeight = $screen.WorkingArea.Height / $dpi.DpiScaleY
      $window.MinWidth = [Math]::Min(680.0, $workWidth * 0.82)
      $window.MinHeight = [Math]::Min(480.0, $workHeight * 0.82)
      $window.Width = [Math]::Min(1240.0, $workWidth * 0.92)
      $window.Height = [Math]::Min(800.0, $workHeight * 0.88)
    }.GetNewClosure())
    $script:wcControls = @{}
    foreach ($name in @(
        'SidebarCol','SidebarBorder','ThemeQuickToggle','NavSearch','ClearNavSearch','PrivilegeBadge','Version','Navigation',
        'PinFavorite','OpenSettingsBtn','Heading','FamilyBadge','FamilyBadgeText','SafetyBadge','SafetyBadgeText','Description','PrivilegeBanner','PrivilegeBannerText',
        'HistoricalBanner','HistoricalBannerText','ContextBanner','ContextBannerText','ReturnContextBtn','ClearContextBtn','CardsPanel',
        'Card0Accent','Card0Label','Card0Value','Card0Sub','Card1Accent','Card1Label','Card1Value','Card1Sub',
        'Card2Accent','Card2Label','Card2Value','Card2Sub','Card3Accent','Card3Label','Card3Value','Card3Sub',
        'DashboardQuickBar','QuickReadiness','QuickSystem','QuickDiagnostics','QuickInventory','QuickNetwork','QuickHistory','QuickActionHistory',
        'VisualOverviewPanel','VisualMetersHost',
        'InputLabel','Input','Browse','OtherInputPanel','OtherLabel','Other','BrowseOther','OptionsPanel','ApprovalHint',
        'SettingsPanel','SettingsScroll','SetTheme','SetFontSize','SetDensity','SetStartupPage','SetTimeFormat','SetHealthProfile',
        'SetExportFormat','SetRetentionDays','SetViewMode','SetMaxRows','SetAutoSaveHistory','SetReuseProof','SetOpenFavorites','SetShareSafe',
        'SaveSettingsBtn','ResetAppearanceBtn','RestoreDefaultsBtn','ExportSettingsBtn','ImportSettingsBtn',
        'HistoryBar','HistOpenBtn','HistPinBtn','HistUnpinBtn','HistArchiveBtn','HistUnarchiveBtn','HistAnnotateBtn','HistBaselineBtn','HistCompareBtn',
        'HistDeleteBtn','HistIntegrityBtn','HistBackupBtn','HistRestoreBtn','HistImportBtn','HistRetentionBtn',
        'FavoritesBar','FavOpenBtn','FavUpBtn','FavDownBtn','FavRemoveBtn',
        'Collect','Cancel','Kinds','ViewMode','GroupRows','ResetViewBtn','SavePresetBtn','Filter','Busy','Status','Results',
        'EvidenceRow','TabSummaryBtn','TabProvenanceBtn','TabRawJsonBtn','EvidenceModeBtn','CopyEvidenceBtn','UseSelection','OpenRun','SaveBaseline','UseBefore','UseAfter',
        'InspectCurrent','InvestigateFinding','ServiceOperation','PreviewAction','PreviewTerminate','PreviewPurge','PrepareApproval','Evidence','ReportPanel','ExportFolder','BrowseExportFolder','Export'
    )) {
        $script:wcControls[$name] = $script:wcWindow.FindName($name)
    }

    # Populate static dropdowns
    foreach ($sOp in @('Start','Stop','Restart','Set Automatic','Set Manual','Set Disabled')) { $null = $script:wcControls.ServiceOperation.Items.Add($sOp) }
    $script:wcControls.ServiceOperation.SelectedIndex = 0
    foreach ($vm in @('Structured','Compact','Detailed')) { $null = $script:wcControls.ViewMode.Items.Add($vm) }
    $script:wcControls.ViewMode.SelectedItem = [string]$prefs.output.defaultViewMode
    if ($script:wcControls.ViewMode.SelectedIndex -lt 0) { $script:wcControls.ViewMode.SelectedIndex = 0 }

    foreach ($t in @('Light','Dark','System')) { $null = $script:wcControls.SetTheme.Items.Add($t) }
    foreach ($fs in @('Small','Standard','Large')) { $null = $script:wcControls.SetFontSize.Items.Add($fs) }
    foreach ($dn in @('Compact','Comfortable','Spacious')) { $null = $script:wcControls.SetDensity.Items.Add($dn) }
    foreach ($sp in @('dashboard','favorites','history-data','system','diagnostics','inventory','network')) { $null = $script:wcControls.SetStartupPage.Items.Add($sp) }
    foreach ($tf in @('Local','UTC')) { $null = $script:wcControls.SetTimeFormat.Items.Add($tf) }
    foreach ($hp in @('Quick','Standard','Full')) { $null = $script:wcControls.SetHealthProfile.Items.Add($hp) }
    foreach ($ef in @('Html','Json','Csv','Text')) { $null = $script:wcControls.SetExportFormat.Items.Add($ef) }
    foreach ($svm in @('Structured','Compact','Detailed')) { $null = $script:wcControls.SetViewMode.Items.Add($svm) }

    $execContext = Get-WinCareExecutionContext
    $modeLabel = if ($execContext.ExecutionMode -eq 'SourceDevelopment') { ' (Dev)' } else { '' }
    $script:wcControls.Version.Text = "WinCare $($script:wcCatalog.Version)$modeLabel | LSDR $($execContext.EngineRelease)"
    $script:wcControls.PrivilegeBadge.Text = if ($script:wcIsElevated) { 'Privilege: Administrator' } else { 'Privilege: Standard user' }

    $script:wcState = [pscustomobject]@{
        Operation    = $null
        Action       = 'Collect'
        Rows         = @()
        Export       = $null
        Cache        = @{}
        Order        = [Collections.Generic.List[string]]::new()
        Options      = @{}
        Before       = $null
        After        = $null
        RawEvidence  = $false
        EvidenceTab  = 'Summary'
        ActiveContext = $null
        ActiveLayout = $null
        Prefs        = $prefs
        NavItems     = @()
        ComparePick1 = $null
        Last         = $null
        ExportResult = $null
        ConfirmPlanId = ''
        ConfirmDeleteId = ''
        ConfirmRestorePath = ''
    }
      $controls = $script:wcControls
      $state = $script:wcState
      $window.Add_SizeChanged({
        $height = $window.ActualHeight
        $controls.SettingsScroll.MaxHeight = [Math]::Max(120.0, [Math]::Min(300.0, $height * 0.30))
        if ($state.ActiveLayout) {
          if ($state.ActiveLayout.ShowDashboardQuickBar) {
            $controls.DashboardQuickBar.Visibility = if ($height -ge 600) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
          }
          $evidenceHeight = [double]$state.ActiveLayout.EvidencePanelHeight
          if ($height -lt 600) { $evidenceHeight = [Math]::Min(100.0, $evidenceHeight) }
          $controls.EvidenceRow.Height = [Windows.GridLength]::new($evidenceHeight)
        }
      }.GetNewClosure())
    $script:wcWindow.Tag = [pscustomobject]@{ Active=$null; Last=$null; ExportResult=$null; Options=@{}; ActiveContext=$null; ActiveLayout=$null }

    $script:wcGlyphStarFilled = [string][char]0x2605
    $script:wcGlyphStarOpen   = [string][char]0x2606
    $script:wcGlyphPlay       = [string][char]0x25B6
    $script:wcGlyphBolt       = [string][char]0x26A1
    $script:wcGlyphEmDash     = [string][char]0x2014

    $script:wcApplySemanticButtonColors = {
        $r = $script:wcWindow.Resources
        $script:wcControls.Collect.Background = $r['Brush.BtnCollectBg']; $script:wcControls.Collect.Foreground = $r['Brush.BtnCollectFg']
        $script:wcControls.Export.Background = $r['Brush.BtnExportBg']; $script:wcControls.Export.Foreground = $r['Brush.BtnExportFg']
        $script:wcControls.PreviewAction.Background = $r['Brush.BtnActionBg']; $script:wcControls.PreviewAction.Foreground = $r['Brush.BtnActionFg']
        $script:wcControls.PrepareApproval.Background = $r['Brush.BtnActionBg']; $script:wcControls.PrepareApproval.Foreground = $r['Brush.BtnActionFg']
        $script:wcControls.PreviewTerminate.Background = $r['Brush.BtnDangerBg']; $script:wcControls.PreviewTerminate.Foreground = $r['Brush.BtnDangerFg']
        $script:wcControls.PreviewPurge.Background = $r['Brush.BtnDangerBg']; $script:wcControls.PreviewPurge.Foreground = $r['Brush.BtnDangerFg']
        $script:wcControls.HistDeleteBtn.Background = $r['Brush.BtnDangerBg']; $script:wcControls.HistDeleteBtn.Foreground = $r['Brush.BtnDangerFg']
        $script:wcControls.SaveSettingsBtn.Background = $r['Brush.BtnCollectBg']; $script:wcControls.SaveSettingsBtn.Foreground = $r['Brush.BtnCollectFg']
        $script:wcControls.HistBackupBtn.Background = $r['Brush.BtnExportBg']; $script:wcControls.HistBackupBtn.Foreground = $r['Brush.BtnExportFg']
    }

    $script:wcApplyPreferencesLive = {
        $p = $script:wcState.Prefs
        $tokens = Get-WinCareThemeTokens -ThemePreference $p.appearance.theme -FontSize $p.appearance.fontSize -Density $p.appearance.density
        Apply-WinCareThemeToWindow -Window $script:wcWindow -Tokens $tokens
        & $script:wcApplySemanticButtonColors
        $script:wcControls.SetTheme.SelectedItem = [string]$p.appearance.theme
        $script:wcControls.SetFontSize.SelectedItem = [string]$p.appearance.fontSize
        $script:wcControls.SetDensity.SelectedItem = [string]$p.appearance.density
        $script:wcControls.SetStartupPage.SelectedItem = [string]$p.general.startupPage
        $script:wcControls.SetTimeFormat.SelectedItem = [string]$p.general.timeFormat
        $script:wcControls.SetHealthProfile.SelectedItem = [string]$p.diagnostics.defaultHealthProfile
        $script:wcControls.SetExportFormat.SelectedItem = [string]$p.reports.defaultExportFormat
        $script:wcControls.SetRetentionDays.Text = [string]$p.dataStorage.retentionDays
        $script:wcControls.SetViewMode.SelectedItem = [string]$p.output.defaultViewMode
        $script:wcControls.SetMaxRows.Text = [string]$p.output.maxDisplayRows
        $script:wcControls.SetAutoSaveHistory.IsChecked = [bool]$p.dataStorage.autoSaveHistory
        $script:wcControls.SetReuseProof.IsChecked = [bool]$p.performance.reuseSessionEngineProof
        $script:wcControls.SetOpenFavorites.IsChecked = [bool]$p.favorites.openFavoritesOnStart
        $script:wcControls.SetShareSafe.IsChecked = [bool]$p.reports.shareSafeMasking
        $script:wcControls.ThemeQuickToggle.Content = "Theme: $($tokens.ResolvedTheme)"
        $script:wcControls.ViewMode.SelectedItem = [string]$p.output.defaultViewMode
        if (-not $script:wcControls.ExportFolder.Text) { $script:wcControls.ExportFolder.Text = [string]$p.reports.defaultOutputDirectory }
        & $script:wcRenderEvidence
    }

    $script:wcRebuildNavigation = {
        param([string]$SelectFeatureId = '')
        $query = if ($script:wcControls.NavSearch.Text) { $script:wcControls.NavSearch.Text.Trim() } else { '' }
        $script:wcControls.ClearNavSearch.Visibility = if ($query) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
        $favIds = @($script:wcState.Prefs.favorites.pinnedFeatures)
        $visible = @($script:wcCatalog.Items | Where-Object { -not ($_.ContainsKey('AutomationOnly') -and $_['AutomationOnly']) })
        $entries = [Collections.Generic.List[object]]::new()

        if ($script:wcState.Prefs.navigation.showFavoritesAtTop -and -not $query) {
            foreach ($fid in $favIds) {
                $match = $visible | Where-Object { $_.Id -ceq $fid } | Select-Object -First 1
                if ($match) {
                    $entries.Add([pscustomobject]@{ Id=$match.Id; Name=$match.Name; DisplayTitle="$($script:wcGlyphStarFilled) $($match.Name)"; Group="$($script:wcGlyphStarFilled) Favorites"; Feature=$match })
                }
            }
        }
        $groupOrder = @('Home','Health & Diagnostics','Investigations','Network & Usage','Management & Cleanup','History & Data','Audit & Recovery','Settings & Engine')
        $grouped = @{}
        foreach ($g in $groupOrder) { $grouped[$g] = [Collections.Generic.List[object]]::new() }
        foreach ($item in $visible) {
            $grp = Get-WinCareNavigationGroupName -FeatureId $item.Id -Feature $item
            if ($query -and ($item.Name -notlike "*$query*" -and $item.Description -notlike "*$query*" -and $grp -notlike "*$query*")) { continue }
            $star = if ($item.Id -in $favIds) { "$($script:wcGlyphStarFilled) " } else { '' }
            if (-not $grouped.ContainsKey($grp)) { $grouped[$grp] = [Collections.Generic.List[object]]::new() }
            $grouped[$grp].Add([pscustomobject]@{ Id=$item.Id; Name=$item.Name; DisplayTitle="$star$($item.Name)"; Group=$grp; Feature=$item })
        }
        foreach ($g in $groupOrder) {
            foreach ($entry in $grouped[$g]) { $entries.Add($entry) }
        }
        foreach ($extraKey in ($grouped.Keys | Where-Object { $_ -notin $groupOrder })) {
            foreach ($entry in $grouped[$extraKey]) { $entries.Add($entry) }
        }

        $script:wcState.NavItems = $entries.ToArray()
        $navView = [Windows.Data.ListCollectionView]::new($script:wcState.NavItems)
        $navView.GroupDescriptions.Add([Windows.Data.PropertyGroupDescription]::new('Group'))
        $script:wcControls.Navigation.ItemsSource = $navView

        if ($SelectFeatureId) {
            $pick = $script:wcState.NavItems | Where-Object { $_.Id -ceq $SelectFeatureId } | Select-Object -First 1
            if ($pick) { $script:wcControls.Navigation.SelectedItem = $pick }
        }
        elseif ($script:wcState.NavItems.Count -gt 0 -and $null -eq $script:wcControls.Navigation.SelectedItem) {
            $script:wcControls.Navigation.SelectedIndex = 0
        }
    }

    $script:wcResolveToneBrushKey = {
        param([string]$Tone)
        switch ($Tone) {
            'Ok'      { return 'Brush.MeterOkFill' }
            'Warning' { return 'Brush.MeterWarnFill' }
            'Error'   { return 'Brush.MeterErrFill' }
            'Info'    { return 'Brush.MeterInfoFill' }
            default   { return 'Brush.CardBorder' }
        }
    }

    $script:wcUpdateCards = {
        param([object[]]$Rows, [object]$Response, [string]$FeatureId, [switch]$IsCollecting)
        $fam = if ($null -ne $script:wcState.ActiveLayout) { [string]$script:wcState.ActiveLayout.Family } else { '' }
        $cards = Get-WinCareDashboardSummaryCards -Rows $Rows -Response $Response -FeatureId $FeatureId -Family $fam -IsCollecting:$IsCollecting
        for ($i = 0; $i -lt 4; $i++) {
            $script:wcControls["Card${i}Label"].Text = $cards[$i].Label
            $script:wcControls["Card${i}Value"].Text = $cards[$i].Value
            $script:wcControls["Card${i}Sub"].Text = $cards[$i].Subtext
            $bKey = & $script:wcResolveToneBrushKey ([string]$cards[$i].Tone)
            $script:wcControls["Card${i}Accent"].SetResourceReference([Windows.Controls.Border]::BackgroundProperty, $bKey)
        }
    }

    $script:wcUpdateVisualOverview = {
        param([string]$FeatureId, [object[]]$Rows, [object]$Response)
        $hostGrid = $script:wcControls.VisualMetersHost
        $hostGrid.Children.Clear()
        if ($null -ne $script:wcState.ActiveLayout -and -not $script:wcState.ActiveLayout.ShowVisualMeters) {
            $script:wcControls.VisualOverviewPanel.Visibility = [Windows.Visibility]::Collapsed
            return
        }
        $meters = @(Get-WinCareOverviewMetrics -FeatureId $FeatureId -Rows $Rows -Response $Response | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties['Label'] })
        if ($meters.Count -eq 0) {
            $script:wcControls.VisualOverviewPanel.Visibility = [Windows.Visibility]::Collapsed
            return
        }
        $shownMeters = @($meters | Select-Object -First 4)
        $hostGrid.Rows = 1
        $hostGrid.Columns = $shownMeters.Count
        foreach ($m in $shownMeters) {
            $box = [Windows.Controls.StackPanel]::new()
            $box.Margin = [Windows.Thickness]::new(0, 0, 12, 0)

            $hdr = [Windows.Controls.TextBlock]::new()
            $hdr.Text = [string]$m.Label
            $hdr.FontSize = 11
            $hdr.FontWeight = [Windows.FontWeights]::SemiBold
            $hdr.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, 'Brush.TextPrimary')
            $null = $box.Children.Add($hdr)

            $bar = [Windows.Controls.ProgressBar]::new()
            $bar.Minimum = 0; $bar.Maximum = 100
            $bar.Value = [Math]::Min(100.0, [Math]::Max(0.0, [double]$m.Percent))
            $bar.Height = 7
            $bar.Margin = [Windows.Thickness]::new(0, 4, 0, 3)
            $bar.BorderThickness = [Windows.Thickness]::new(0)
            $bar.SetResourceReference([Windows.Controls.ProgressBar]::BackgroundProperty, 'Brush.MeterTrackBg')
            $fillKey = & $script:wcResolveToneBrushKey ([string]$m.Tone)
            $bar.SetResourceReference([Windows.Controls.ProgressBar]::ForegroundProperty, $fillKey)
            $null = $box.Children.Add($bar)

            $cap = [Windows.Controls.TextBlock]::new()
            $cap.Text = [string]$m.Caption
            $cap.FontSize = 11
            $cap.TextTrimming = [Windows.TextTrimming]::CharacterEllipsis
            $cap.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, 'Brush.TextSecondary')
            $null = $box.Children.Add($cap)

            $null = $hostGrid.Children.Add($box)
        }
        $script:wcControls.VisualOverviewPanel.Visibility = [Windows.Visibility]::Visible
    }

    $script:wcApplyColumnsForFeature = {
        param([string]$FeatureId, [hashtable]$Feature = $null)
        $vm = if ($script:wcControls.ViewMode.SelectedItem) { [string]$script:wcControls.ViewMode.SelectedItem } else { 'Structured' }
        $cols = Get-WinCareColumnProfile -FeatureId $FeatureId -ViewMode $vm -Feature $Feature
        $script:wcControls.Results.Columns.Clear()
        $wConv = [Windows.Controls.DataGridLengthConverter]::new()
        foreach ($c in $cols) {
            $col = [Windows.Controls.DataGridTextColumn]::new()
            $col.Header = $c.Header
            $col.Binding = [Windows.Data.Binding]::new($c.Binding)
            $col.Width = $wConv.ConvertFromString($c.Width)
            $col.MinWidth = 100
            $script:wcControls.Results.Columns.Add($col)
        }
    }

    $script:wcStyleInspectorTabs = {
        $allowedTabs = if ($null -ne $script:wcState.ActiveLayout -and $script:wcState.ActiveLayout.InspectorTabs) { @($script:wcState.ActiveLayout.InspectorTabs) } else { @('Summary','Provenance','RawJson') }
        if ($script:wcState.EvidenceTab -notin $allowedTabs -and $allowedTabs.Count -gt 0) {
            $script:wcState.EvidenceTab = [string]$allowedTabs[0]
        }
        $tabMap = @{
            'Summary'    = $script:wcControls.TabSummaryBtn
            'Provenance' = $script:wcControls.TabProvenanceBtn
            'RawJson'    = $script:wcControls.TabRawJsonBtn
        }
        foreach ($tk in $tabMap.Keys) {
            $btn = $tabMap[$tk]
            $btn.Visibility = if ($tk -in $allowedTabs) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
            if ($tk -eq $script:wcState.EvidenceTab) {
                $btn.FontWeight = [Windows.FontWeights]::SemiBold
                $btn.SetResourceReference([Windows.Controls.Button]::BackgroundProperty, 'Brush.SelectionBg')
                $btn.SetResourceReference([Windows.Controls.Button]::ForegroundProperty, 'Brush.SelectionFg')
            }
            else {
                $btn.FontWeight = [Windows.FontWeights]::Normal
                $btn.SetResourceReference([Windows.Controls.Button]::BackgroundProperty, 'Brush.BtnViewBg')
                $btn.SetResourceReference([Windows.Controls.Button]::ForegroundProperty, 'Brush.BtnViewFg')
            }
        }
        $script:wcState.RawEvidence = ($script:wcState.EvidenceTab -eq 'RawJson')
        $script:wcControls.EvidenceModeBtn.Content = if ($script:wcState.RawEvidence) { 'Structured' } else { 'Raw JSON' }
    }

    $script:wcRenderEvidence = {
        & $script:wcStyleInspectorTabs
        $sel = $script:wcControls.Results.SelectedItem
        if ($null -eq $sel) {
            $script:wcControls.Evidence.Text = 'Select a row above to inspect structured evidence, provenance, and coverage.'
            return
        }
        $nav = $script:wcControls.Navigation.SelectedItem
        $feat = if ($nav) { $nav.Feature } else { $null }
        $resp = if ($feat -and $script:wcState.Cache.ContainsKey($feat.Id)) { $script:wcState.Cache[$feat.Id] }
            elseif ($feat -and $null -ne $script:wcState.Last -and $script:wcState.Last.feature -ceq $feat.Id) { $script:wcState.Last }
            else { $null }
        switch ($script:wcState.EvidenceTab) {
            'RawJson' {
                $script:wcControls.Evidence.Text = ($sel.Raw | ConvertTo-Json -Depth 12)
            }
            'Provenance' {
                $script:wcControls.Evidence.Text = Format-WinCareEvidenceProvenance -Row $sel -Response $resp -Feature $feat -TimeFormat $script:wcState.Prefs.general.timeFormat
            }
            default {
                $script:wcControls.Evidence.Text = Format-WinCareStructuredEvidence -Row $sel -TimeFormat $script:wcState.Prefs.general.timeFormat
            }
        }
    }

    $script:wcReadCtxField = {
        param([object]$Obj, [string]$Key)
        if ($null -eq $Obj) { return $null }
        if ($Obj -is [System.Collections.IDictionary]) {
            if ($Obj.Contains($Key)) { return $Obj[$Key] }
            return $null
        }
        $p = $Obj.PSObject.Properties[$Key]
        if ($null -ne $p) { return $p.Value }
        return $null
    }

    $script:wcUpdateContextBanner = {
        $ctx = $script:wcState.ActiveContext
        $nav = $script:wcControls.Navigation.SelectedItem
        $allowBanner = ($null -eq $script:wcState.ActiveLayout -or $script:wcState.ActiveLayout.ShowContextBanner)
        $ctxTarget = [string](& $script:wcReadCtxField $ctx 'targetFeatureId')
        if ($null -eq $ctx -or $null -eq $nav -or -not $allowBanner -or $ctxTarget -cne $nav.Id) {
            $script:wcControls.ContextBanner.Visibility = [Windows.Visibility]::Collapsed
            return
        }
        $check = Test-WinCareNavigationContext -Context $ctx -Catalog $script:wcCatalog
        if (-not $check.IsValid) {
            $script:wcState.ActiveContext = $null
            $script:wcWindow.Tag.ActiveContext = $null
            $script:wcControls.ContextBanner.Visibility = [Windows.Visibility]::Collapsed
            return
        }
        $srcLabel = [string](& $script:wcReadCtxField $ctx 'sourceLabel')
        if (-not $srcLabel) { $srcLabel = $check.SourceFeatureId }
        $entType = [string](& $script:wcReadCtxField $ctx 'entityType')
        $entId = [string](& $script:wcReadCtxField $ctx 'entityId')
        $obsRef = [string](& $script:wcReadCtxField $ctx 'observationRef')
        $parts = [Collections.Generic.List[string]]::new()
        $parts.Add("Context from $srcLabel")
        if ($entType -or $entId) { $parts.Add("Target: $entType $entId".Trim()) }
        if ($obsRef) { $parts.Add("Ref: $obsRef") }
        if ($check.IsHistorical) { $parts.Add('Historical (read-only)') }
        elseif ($check.IsStale) { $parts.Add('Stale -- re-collect live evidence') }
        else { $parts.Add('Read-only context (no auto-actions)') }
        $script:wcControls.ContextBannerText.Text = ($parts -join '  |  ')
        $script:wcControls.ReturnContextBtn.Content = [string][char]0x2190 + " Back to $srcLabel"
        $bgKey = if ($check.IsStale -or $check.IsHistorical) { 'Brush.BannerWarnBg' } else { 'Brush.BannerInfoBg' }
        $fgKey = if ($check.IsStale -or $check.IsHistorical) { 'Brush.BannerWarnFg' } else { 'Brush.BannerInfoFg' }
        $bdKey = if ($check.IsStale -or $check.IsHistorical) { 'Brush.BannerWarnBorder' } else { 'Brush.FocusBorder' }
        $script:wcControls.ContextBanner.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, $bgKey)
        $script:wcControls.ContextBanner.SetResourceReference([Windows.Controls.Border]::BorderBrushProperty, $bdKey)
        $script:wcControls.ContextBannerText.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, $fgKey)
        $script:wcControls.ContextBanner.Visibility = [Windows.Visibility]::Visible
    }

    $script:wcNavigateWithContext = {
        param([object]$Context)
        if ($null -ne $script:wcState.Operation) { return }
        $check = Test-WinCareNavigationContext -Context $Context -Catalog $script:wcCatalog
        if (-not $check.IsValid) {
            $script:wcControls.Status.Text = "Context navigation blocked ($($check.ResolutionStatus)): $($check.Reason)"
            return
        }
        $srcLabel = [string](& $script:wcReadCtxField $Context 'sourceLabel')
        if (-not $srcLabel) { $srcLabel = $check.SourceFeatureId }
        $script:wcState.ActiveContext = $Context
        $script:wcWindow.Tag.ActiveContext = $Context
        if ($check.SafeInputHint) {
            & $script:wcSelectFeature -Id $check.TargetFeatureId -InputValue $check.SafeInputHint
        }
        else {
            & $script:wcSelectFeature -Id $check.TargetFeatureId
        }
        if ($check.SafeFilterHint -and $script:wcState.Rows.Count -gt 0) {
            $script:wcControls.Filter.Text = $check.SafeFilterHint
        }
        & $script:wcUpdateContextBanner
        $script:wcControls.Status.Text = "Navigated with read-only context from $srcLabel. $($check.FreshnessNote)"
    }

    $script:wcSelectFeature = {
        param([string]$Id,[string]$InputValue,[string]$OtherValue,[hashtable]$OptionValues=@{})
        if ($null -ne $script:wcState.Operation) { return }
        $target = $script:wcState.NavItems | Where-Object { $_.Id -ceq $Id } | Select-Object -First 1
        if (-not $target) {
            $script:wcControls.NavSearch.Text = ''
            & $script:wcRebuildNavigation $Id
            $target = $script:wcState.NavItems | Where-Object { $_.Id -ceq $Id } | Select-Object -First 1
        }
        if ($target) {
            $script:wcControls.Navigation.SelectedItem = $target
            $script:wcControls.Navigation.ScrollIntoView($target)
        }
        if ($PSBoundParameters.ContainsKey('InputValue')) { $script:wcControls.Input.Text = $InputValue }
        if ($PSBoundParameters.ContainsKey('OtherValue')) { $script:wcControls.Other.Text = $OtherValue }
        foreach ($key in $OptionValues.Keys) {
            if ($script:wcState.Options.ContainsKey($key)) {
                $control = $script:wcState.Options[$key].Control
                if ($control -is [Windows.Controls.ComboBox]) { $control.SelectedItem = $OptionValues[$key] } else { $control.Text = $OptionValues[$key] }
            }
        }
    }

    $script:wcUpdatePinLabel = {
        $nav = $script:wcControls.Navigation.SelectedItem
        if ($nav -and ($nav.Id -in @($script:wcState.Prefs.favorites.pinnedFeatures))) {
            $script:wcControls.PinFavorite.Content = "$($script:wcGlyphStarFilled) Pinned"
        }
        else {
            $script:wcControls.PinFavorite.Content = "$($script:wcGlyphStarOpen) Pin"
        }
    }

    $script:wcUpdateRowActions = {
        $nav = $script:wcControls.Navigation.SelectedItem
        $feature = if ($nav) { $nav.Feature } else { $null }
        $selected = $script:wcControls.Results.SelectedItem
        $busy = $null -ne $script:wcState.Operation
        foreach ($btn in @('UseSelection','OpenRun','SaveBaseline','UseBefore','UseAfter','InspectCurrent','InvestigateFinding','ServiceOperation','PreviewAction','PreviewTerminate','PreviewPurge','PrepareApproval')) {
            $script:wcControls[$btn].Visibility = [Windows.Visibility]::Collapsed
        }
        if ($null -eq $feature -or $null -eq $selected -or $busy) { return }
        $invTarget = Get-WinCareFindingInvestigationTarget -Row $selected
        if ($null -ne $invTarget -and $invTarget.FeatureId -cne $feature.Id) {
            $script:wcControls.InvestigateFinding.Content = [string][char]0x2192 + ' ' + $invTarget.Label
            $script:wcControls.InvestigateFinding.Tag = $invTarget
            $script:wcControls.InvestigateFinding.Visibility = [Windows.Visibility]::Visible
        }
        if ($feature.Id -eq 'diagnostic-catalog' -and $selected.Kind -in @('Diagnostic','Scenario')) { $script:wcControls.UseSelection.Visibility = [Windows.Visibility]::Visible }
        if ($feature.Id -eq 'runs' -and $selected.Kind -eq 'Saved run') {
            $script:wcControls.OpenRun.Visibility = [Windows.Visibility]::Visible
            $script:wcControls.SaveBaseline.Visibility = [Windows.Visibility]::Visible
        }
        if ($feature.Id -eq 'runs' -and $selected.Kind -in @('Saved run','Baseline')) {
            $script:wcControls.UseBefore.Visibility = [Windows.Visibility]::Visible
            $script:wcControls.UseAfter.Visibility = [Windows.Visibility]::Visible
        }
        if ($feature.Id -in @('inventory','search','port','projects') -and $selected.Id -and $selected.Kind -notin @('Scope','Coverage','Error','Finding','Metric','Evidence')) {
            $script:wcControls.InspectCurrent.Visibility = [Windows.Visibility]::Visible
        }
        $raw = $selected.Raw
        $layout = $script:wcState.ActiveLayout
        $isHistoricalRow = ($selected.PSObject.Properties['IsHistorical'] -and $selected.IsHistorical) -or
            ($null -ne $layout -and $layout.IsReadOnly)
        $allowedActions = if ($null -ne $layout -and $layout.Actions) { @($layout.Actions) } else { @() }
        # Historical and ReadOnly views NEVER expose live state-changing action buttons!
        if (-not $isHistoricalRow -and ('PreviewAction' -in $allowedActions) -and $raw -and $raw.PSObject.Properties['ActionId'] -and $raw.ActionId) {
            if ($raw.ActionId -eq 'WinCare.Service.Manage') {
                $script:wcControls.ServiceOperation.Visibility = [Windows.Visibility]::Visible
                $script:wcControls.ServiceOperation.IsEnabled = $script:wcIsElevated
            }
            $script:wcControls.PreviewAction.Visibility = [Windows.Visibility]::Visible
            $script:wcControls.PreviewAction.IsEnabled = ($raw.ActionId -ne 'WinCare.Service.Manage' -or $script:wcIsElevated)
        }
        if (-not $isHistoricalRow -and ('PreviewTerminate' -in $allowedActions) -and $raw -and $raw.PSObject.Properties['TerminateId'] -and $raw.TerminateId) {
            $script:wcControls.PreviewTerminate.Visibility = [Windows.Visibility]::Visible
        }
        if (-not $isHistoricalRow -and ('PreviewPurge' -in $allowedActions) -and $raw -and $raw.PSObject.Properties['PurgeTarget'] -and $raw.PurgeTarget) {
            $script:wcControls.PreviewPurge.Visibility = [Windows.Visibility]::Visible
        }
        if ($feature.Id -eq 'action-preview' -and ('PrepareApproval' -in $allowedActions) -and $raw -and $raw.PSObject.Properties['PlanId'] -and $raw.PlanId) {
            $script:wcControls.PrepareApproval.Visibility = [Windows.Visibility]::Visible
        }
    }

    $script:wcApplyFilter = {
        $kind = [string]$script:wcControls.Kinds.SelectedItem
        $query = $script:wcControls.Filter.Text.Trim()
        $maxRows = [Math]::Max(50, [int]$script:wcState.Prefs.output.maxDisplayRows)
        $shown = @(Filter-WinCareRows -Rows $script:wcState.Rows -Kind $kind -Query $query -MaxRows $maxRows)
        if ($script:wcControls.GroupRows.IsChecked) {
            $lcv = [Windows.Data.ListCollectionView]::new($shown)
            $lcv.GroupDescriptions.Add([Windows.Data.PropertyGroupDescription]::new('Kind'))
            $script:wcControls.Results.ItemsSource = $lcv
        }
        else {
            $script:wcControls.Results.ItemsSource = $shown
        }
        $script:wcControls.Evidence.Text = if (@($shown).Count -gt 0) { 'Select a row above to inspect structured evidence, provenance, and coverage.' } else { '' }
        & $script:wcUpdateRowActions
    }

    $script:wcShowRows = {
        param([object]$Response,[string]$Message)
        $script:wcState.Rows = @(if ($null -ne $Response) { ConvertTo-WinCareRows -Response $Response | Where-Object { $null -ne $_ } })
        $nav = $script:wcControls.Navigation.SelectedItem
        $fid = if ($nav) { $nav.Id } else { '' }
        $layoutSupportsExport = ($null -eq $script:wcState.ActiveLayout -or $script:wcState.ActiveLayout.SupportsExport)
        $canExport = $layoutSupportsExport -and $null -ne $Response -and $Response.status -in @('Completed','Partial') -and $null -ne $Response.result -and
            $Response.feature -notin @('action-preview','action-apply','cleanup-review','temporary-files','settings','favorites') -and
            (-not $Response.result.PSObject.Properties['privateEvidence'] -or -not $Response.result.privateEvidence)
        $script:wcState.Export = if ($canExport) { $Response } else { $null }
        $exportEnabled = $canExport -and $null -eq $script:wcState.Operation
        $script:wcControls.Export.IsEnabled = $exportEnabled
        $script:wcControls.ReportPanel.IsEnabled = $exportEnabled
        $script:wcControls.Kinds.Items.Clear()
        $null = $script:wcControls.Kinds.Items.Add('All kinds')
        if (@($script:wcState.Rows).Count -gt 0) {
            foreach ($kind in @($script:wcState.Rows | ForEach-Object { $_.Kind } | Where-Object { $_ } | Sort-Object -Unique)) { $null = $script:wcControls.Kinds.Items.Add($kind) }
        }
        $script:wcControls.Kinds.SelectedIndex = 0
        & $script:wcApplyFilter
        # Preview and apply pages return a single governed plan/outcome row; keep it selected
        # so its evidence and the approval control stay reachable without an extra click.
        if ($fid -in @('action-preview','action-apply') -and $null -eq $script:wcControls.Results.SelectedItem -and
            $script:wcControls.Results.Items.Count -gt 0) {
            $script:wcControls.Results.SelectedIndex = 0
        }
        & $script:wcUpdateCards $script:wcState.Rows $Response $fid
        & $script:wcUpdateVisualOverview $fid $script:wcState.Rows $Response
        $hasHistorical = ($fid -in @('history-data','runs','run','compare-runs','open-snapshot','compare')) -or (@($script:wcState.Rows).Count -gt 0 -and @($script:wcState.Rows | Where-Object { $null -ne $_ -and $_.PSObject.Properties['IsHistorical'] -and $_.IsHistorical }).Count -gt 0)
        if ($hasHistorical) {
            $script:wcControls.HistoricalBanner.Visibility = [Windows.Visibility]::Visible
            $script:wcControls.HistoricalBannerText.Text = "Historical snapshot view $($script:wcGlyphEmDash) displaying saved read-only evidence from the shared SQLite database. Live mutations require fresh target collection."
        }
        else {
            $script:wcControls.HistoricalBanner.Visibility = [Windows.Visibility]::Collapsed
        }
        $script:wcControls.Status.Text = $Message
    }

    $script:wcSetBusy = {
        param([bool]$Running)
        $nav = $script:wcControls.Navigation.SelectedItem
        $isApply = $Running -and $nav -and $nav.Id -eq 'action-apply'
        $script:wcControls.Busy.Visibility = if ($Running) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
        $script:wcControls.Collect.IsEnabled = -not $Running
        $script:wcControls.Cancel.IsEnabled = $Running -and -not $isApply
        $script:wcControls.Navigation.IsEnabled = -not $Running
        $script:wcControls.DashboardQuickBar.IsEnabled = -not $Running
        $script:wcControls.ReturnContextBtn.IsEnabled = -not $Running
        $script:wcControls.ClearContextBtn.IsEnabled = -not $Running
        $script:wcControls.OpenSettingsBtn.IsEnabled = -not $Running
        $script:wcControls.NavSearch.IsEnabled = -not $Running
        $script:wcControls.ClearNavSearch.IsEnabled = -not $Running
        $script:wcControls.Input.IsEnabled = -not $Running
        $script:wcControls.Other.IsEnabled = -not $Running
        $script:wcControls.Browse.IsEnabled = -not $Running
        $script:wcControls.BrowseOther.IsEnabled = -not $Running
        $script:wcControls.Export.IsEnabled = (-not $Running) -and ($null -ne $script:wcState.Export)
        $script:wcControls.ReportPanel.IsEnabled = $script:wcControls.Export.IsEnabled
        foreach ($entry in $script:wcState.Options.Values) { $entry.Control.IsEnabled = -not $Running }
        if ($Running) {
            $fid = if ($nav) { $nav.Id } else { '' }
            & $script:wcUpdateCards @() $null $fid -IsCollecting
        }
        & $script:wcUpdateRowActions
    }

    $script:wcShowFeature = {
        $nav = $script:wcControls.Navigation.SelectedItem
        if (-not $nav) { return }
        $feature = $nav.Feature
        $layout = Resolve-WinCareWorkspaceLayout -Feature $feature -Catalog $script:wcCatalog -IsElevated $script:wcIsElevated
        $script:wcState.ActiveLayout = $layout
        $script:wcWindow.Tag.ActiveLayout = $layout

        $script:wcControls.Heading.Text = $feature.Name
        $script:wcControls.FamilyBadgeText.Text = $layout.FamilyDisplayName
        $script:wcControls.SafetyBadgeText.Text = $layout.SafetyBadgeText
        $sbBg = if ($layout.IsReadOnly) { 'Brush.BannerInfoBg' } else { 'Brush.BannerWarnBg' }
        $sbFg = if ($layout.IsReadOnly) { 'Brush.BannerInfoFg' } else { 'Brush.BannerWarnFg' }
        $sbBd = if ($layout.IsReadOnly) { 'Brush.BannerInfoBorder' } else { 'Brush.BannerWarnBorder' }
        $script:wcControls.SafetyBadge.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, $sbBg)
        $script:wcControls.SafetyBadge.SetResourceReference([Windows.Controls.Border]::BorderBrushProperty, $sbBd)
        $script:wcControls.SafetyBadgeText.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, $sbFg)
        $evidenceHeight = [double]$layout.EvidencePanelHeight
        if ($script:wcWindow.ActualHeight -lt 600) { $evidenceHeight = [Math]::Min(100.0, $evidenceHeight) }
        $script:wcControls.EvidenceRow.Height = [Windows.GridLength]::new($evidenceHeight)
        $script:wcControls.Description.Text = $feature.Description
        & $script:wcApplyColumnsForFeature $feature.Id $feature
        & $script:wcUpdatePinLabel

        $script:wcControls.SettingsPanel.Visibility = if ($layout.ShowSettingsPanel) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
        $script:wcControls.HistoryBar.Visibility = if ($layout.ShowHistoryBar) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
        $script:wcControls.FavoritesBar.Visibility = if ($layout.ShowFavoritesBar) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
        $showQuickBar = $layout.ShowDashboardQuickBar -and $script:wcWindow.ActualHeight -ge 600
        $script:wcControls.DashboardQuickBar.Visibility = if ($showQuickBar) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }

        # Clear navigation context if user navigated away from the context target
        $activeCtxTarget = [string](& $script:wcReadCtxField $script:wcState.ActiveContext 'targetFeatureId')
        if ($null -ne $script:wcState.ActiveContext -and $activeCtxTarget -cne $feature.Id) {
            $script:wcState.ActiveContext = $null
            $script:wcWindow.Tag.ActiveContext = $null
        }
        & $script:wcUpdateContextBanner

        # Proactive privilege, scope, and safety guidance banner from Workspace Composer
        $bannerInfo = if ($script:wcState.Prefs.securityReadiness.showPrivilegeBanners) {
            $layout.GuidanceBanner
        } else { $null }
        if ($null -ne $bannerInfo) {
            $script:wcControls.PrivilegeBanner.Visibility = [Windows.Visibility]::Visible
            $script:wcControls.PrivilegeBannerText.Text = $bannerInfo.Text
            $bgKey = if ($bannerInfo.Kind -eq 'Info') { 'Brush.BannerInfoBg' } else { 'Brush.BannerWarnBg' }
            $fgKey = if ($bannerInfo.Kind -eq 'Info') { 'Brush.BannerInfoFg' } else { 'Brush.BannerWarnFg' }
            $bdKey = if ($bannerInfo.Kind -eq 'Info') { 'Brush.BannerInfoBorder' } else { 'Brush.BannerWarnBorder' }
            $script:wcControls.PrivilegeBanner.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, $bgKey)
            $script:wcControls.PrivilegeBanner.SetResourceReference([Windows.Controls.Border]::BorderBrushProperty, $bdKey)
            $script:wcControls.PrivilegeBannerText.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, $fgKey)
        }
        else {
            $script:wcControls.PrivilegeBanner.Visibility = [Windows.Visibility]::Collapsed
        }

        $primaryGlyph = if ($feature.Id -eq 'action-apply') { $script:wcGlyphBolt } else { $script:wcGlyphPlay }
        $primaryText = if ($layout.PrimaryActionLabel -eq 'Collect') { '_Collect' } else { $layout.PrimaryActionLabel }
        $script:wcControls.Collect.Content = "$primaryGlyph $primaryText"
        $script:wcControls.ApprovalHint.Visibility = [Windows.Visibility]::Collapsed
        $script:wcControls.ApprovalHint.Text = ''

        $hasInput = $feature.Input -notin @('None','SettingsAction')
        $hasOther = $feature.Input -in @('Pair','Baseline','RunPair','ActionPair','HistoryQuery')
        $canBrowse = $feature.Input -in @('Root','OptionalRoot','Csv','Json','Script','Pair','HistoryQuery')
        $script:wcControls.InputLabel.Visibility = if ($hasInput) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
        $script:wcControls.Input.Visibility = $script:wcControls.InputLabel.Visibility
        $script:wcControls.Browse.Visibility = if ($canBrowse) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
        $script:wcControls.OtherInputPanel.Visibility = if ($hasOther) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
        $script:wcControls.OtherLabel.Visibility = $script:wcControls.OtherInputPanel.Visibility
        $script:wcControls.Other.Visibility = $script:wcControls.OtherInputPanel.Visibility
        $script:wcControls.BrowseOther.Visibility = if ($feature.Input -eq 'Pair') { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
        $script:wcControls.InputLabel.Text = switch ($feature.Input) {
            'Root' {'Workspace folder'} 'OptionalRoot' {'Project root (optional)'} 'Csv' {'SRUM CSV file'}
            'Json' {'Inspector JSON report'} 'Script' {'Local script file'} 'Pair' {'Before JSON snapshot'}
            'Port' {'Local port (1-65535)'} 'Record' {'Current record ID'} 'Query' {'Search text'}
            'OptionalModules' {'Custom diagnostic module IDs (comma-separated)'} 'Scenario' {'Symptom scenario ID'}
            'Run' {'Saved run ID'} 'Baseline' {'Saved run ID'} 'RunPair' {'Before run ID or baseline name'}
            'ActionPair' {if ($feature.Id -eq 'action-apply') {'Review plan ID'} else {'Action identifier'}}
            'HistoryQuery' {'Run ID / Backup file / Legacy folder (for Open, Pin, Backup, Restore, Import)'}
            default {''}
        }
        $script:wcControls.OtherLabel.Text = switch ($feature.Input) {
            'Pair' {'After JSON snapshot'} 'Baseline' {'Baseline name (letters, numbers, _, -)'}
            'RunPair' {'After run ID'}
            'ActionPair' {if ($feature.Id -eq 'action-apply') {'Approval phrase'} else {'Exact target'}}
            'HistoryQuery' {'Second Run ID (for Compare) or Baseline Name'}
            default {''}
        }
        $script:wcControls.Input.Text = ''; $script:wcControls.Other.Text = ''; $script:wcControls.Filter.Text = ''; $script:wcState.ConfirmPlanId = ''; $script:wcState.ConfirmDeleteId = ''; $script:wcState.ConfirmRestorePath = ''
        $script:wcControls.OptionsPanel.Children.Clear(); $script:wcState.Options = @{}; $script:wcWindow.Tag.Options = @{}
        if ($script:wcCatalog.Settings.ContainsKey($feature.Route)) {
            foreach ($setting in $script:wcCatalog.Settings[$feature.Route]) {
                $panel = [Windows.Controls.StackPanel]::new(); $panel.Margin = [Windows.Thickness]::new(0,0,10,3)
                $label = [Windows.Controls.TextBlock]::new(); $label.Text = $setting.Label; $label.FontSize = 11
                $label.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, 'Brush.TextSecondary')
                $null = $panel.Children.Add($label)
                if ($setting.ContainsKey('Choices')) {
                    $control = [Windows.Controls.ComboBox]::new(); $control.Width = 122
                    foreach ($choice in $setting.Choices) { $null = $control.Items.Add($choice) }
                    $defaultVal = $setting.Default
                    if ($feature.Route -eq 'Diagnostics' -and $setting.Key -eq 'Profile') { $defaultVal = [string]$script:wcState.Prefs.diagnostics.defaultHealthProfile }
                    $control.SelectedItem = $defaultVal
                }
                else {
                    $control = [Windows.Controls.TextBox]::new(); $control.Width = if ($setting.ContainsKey('Utc')) {142} else {102}; $control.Text = $setting.Default
                }
                $null = $panel.Children.Add($control)
                $null = $script:wcControls.OptionsPanel.Children.Add($panel)
                $script:wcState.Options[$setting.Key] = [pscustomobject]@{Control=$control;Definition=$setting}
                $script:wcWindow.Tag.Options[$setting.Key] = $control
            }
        }
        if ($script:wcState.Cache.ContainsKey($feature.Id)) {
            $cached = $script:wcState.Cache[$feature.Id]
            & $script:wcShowRows $cached "Cached view: $($cached.status) in $($cached.elapsedMs) ms. Click Collect to refresh."
        }
        else {
            $hint = if ($feature.Id -eq 'favorites') { 'Pinned features open without automatically collecting data. Click Refresh or select a favorite.' }
                elseif ($feature.Id -eq 'settings') { 'Adjust preferences above and click Save settings to apply live.' }
                else { 'Ready. Choose Collect to run this view.' }
            & $script:wcShowRows $null $hint
        }
    }

    $script:wcBegin = {
        param([string]$Action='Collect',[string]$ExportFolder,[hashtable]$OverrideOptions=$null)
        if ($null -ne $script:wcState.Operation) { return }
        $nav = $script:wcControls.Navigation.SelectedItem
        if (-not $nav) { return }
        $feature = $nav.Feature
        $options = @{}
        if ($null -ne $OverrideOptions) {
            $options = $OverrideOptions
        }
        else {
            foreach ($key in $script:wcState.Options.Keys) {
                $control = $script:wcState.Options[$key].Control
                $val = if ($control -is [Windows.Controls.ComboBox]) { [string]$control.SelectedItem } else { $control.Text.Trim() }
                if ($val -ne '') { $options[$key] = $val }
            }
        }
        try {
            $script:wcState.Action = $Action
            if ($Action -eq 'Export') {
                $targetFolder = if (-not [string]::IsNullOrWhiteSpace($ExportFolder)) { $ExportFolder } else { $script:wcControls.ExportFolder.Text.Trim() }
                $script:wcState.Operation = Start-WinCareRequest -Feature $feature.Id -EngineRoot $script:wcEngineRoot -InputValue $targetFolder -ExportResponse $script:wcState.Export
            }
            else {
                $inVal = $script:wcControls.Input.Text.Trim()
                $othVal = $script:wcControls.Other.Text.Trim()
                if ($feature.Id -eq 'action-apply' -and -not $othVal -and $script:wcState.ConfirmPlanId -ceq $inVal -and $inVal) {
                    $othVal = "CONFIRM $inVal"
                }
                $script:wcState.Operation = Start-WinCareRequest -Feature $feature.Id -EngineRoot $script:wcEngineRoot -InputValue $inVal -OtherInput $othVal -Options $options
            }
            $script:wcWindow.Tag.Active = $script:wcState.Operation
            & $script:wcSetBusy $true
            $script:wcControls.Status.Text = if ($Action -eq 'Export') { "Exporting $($feature.Name)..." } else { "Running $($feature.Name)..." }
        }
        catch {
            $script:wcControls.Status.Text = "Could not start request: $($_.Exception.Message)"
        }
    }

    $script:wcTimer = [Windows.Threading.DispatcherTimer]::new()
    $script:wcTimer.Interval = [TimeSpan]::FromMilliseconds(80)
    $script:wcTimer.Add_Tick({
        if ($null -eq $script:wcState.Operation) { return }
        $response = Receive-WinCareRequest -Operation $script:wcState.Operation
        if ($null -eq $response) { return }
        $action = $script:wcState.Action
        $script:wcState.Operation = $null
        $script:wcWindow.Tag.Active = $null
        & $script:wcSetBusy $false
        if ($action -eq 'Export') {
            $script:wcState.ExportResult = $response
            $script:wcWindow.Tag.ExportResult = $response
            $script:wcControls.Status.Text = if ($response.status -eq 'Completed') { "Exported displayed evidence in $($response.elapsedMs) ms." } else { "Export $($response.status): $($response.message)" }
            return
        }
        $script:wcState.Last = $response
        $script:wcWindow.Tag.Last = $response
        $cacheLimit = [Math]::Max(3, [int]$script:wcState.Prefs.performance.cachedResponseLimit)
        if ($response.status -in @('Completed','Partial') -and $response.feature -notin @('action-apply','action-history','history-data','settings')) {
            $script:wcState.Cache[$response.feature] = $response
            $null = $script:wcState.Order.Remove($response.feature)
            $script:wcState.Order.Add($response.feature)
            while ($script:wcState.Order.Count -gt $cacheLimit) {
                $evict = $script:wcState.Order[0]; $script:wcState.Order.RemoveAt(0); $script:wcState.Cache.Remove($evict)
            }
        }
        $msg = if ($response.message) { "$($response.status): $($response.message)" } else { "$($response.status) in $($response.elapsedMs) ms." }
        & $script:wcShowRows $response $msg
    })
    $script:wcTimer.Start()

    # Wire Events (avoiding $sender/$event automatic variable shadowing!)
    $script:wcControls.Navigation.Add_SelectionChanged({ & $script:wcShowFeature })
    $script:wcControls.NavSearch.Add_TextChanged({ & $script:wcRebuildNavigation })
    $script:wcControls.ClearNavSearch.Add_Click({ $script:wcControls.NavSearch.Text = ''; $script:wcControls.NavSearch.Focus() | Out-Null })
    $script:wcControls.QuickReadiness.Add_Click({ & $script:wcSelectFeature -Id 'readiness' })
    $script:wcControls.QuickSystem.Add_Click({ & $script:wcSelectFeature -Id 'system' })
    $script:wcControls.QuickDiagnostics.Add_Click({ & $script:wcSelectFeature -Id 'diagnostics' })
    $script:wcControls.QuickInventory.Add_Click({ & $script:wcSelectFeature -Id 'inventory' })
    $script:wcControls.QuickNetwork.Add_Click({ & $script:wcSelectFeature -Id 'network' })
    $script:wcControls.QuickHistory.Add_Click({ & $script:wcSelectFeature -Id 'history-data' })
    $script:wcControls.QuickActionHistory.Add_Click({ & $script:wcSelectFeature -Id 'action-history' })
    $script:wcControls.InvestigateFinding.Add_Click({
        $inv = $script:wcControls.InvestigateFinding.Tag
        $nav = $script:wcControls.Navigation.SelectedItem
        if ($null -eq $inv -or $null -eq $nav) { return }
        $targetId = if ($inv -is [string]) { $inv } else { [string]$inv.FeatureId }
        if (-not $targetId) { return }
        $retState = @{
            FeatureId  = $nav.Id
            FilterText = $script:wcControls.Filter.Text
            KindFilter = [string]$script:wcControls.Kinds.SelectedItem
        }
        $ctx = New-WinCareNavigationContext `
            -SourceFeatureId $nav.Id `
            -TargetFeatureId $targetId `
            -EntityType $(if ($inv -isnot [string] -and $inv.EntityType) { [string]$inv.EntityType } else { 'Finding' }) `
            -EntityId $(if ($inv -isnot [string] -and $inv.EntityId) { [string]$inv.EntityId } else { '' }) `
            -FilterHint $(if ($inv -isnot [string] -and $inv.FilterHint) { [string]$inv.FilterHint } else { '' }) `
            -ObservationRef $(if ($inv -isnot [string] -and $inv.ObservationRef) { [string]$inv.ObservationRef } else { '' }) `
            -EvidenceRefs $(if ($inv -isnot [string] -and $inv.EvidenceRefs) { @($inv.EvidenceRefs) } else { @() }) `
            -ObservedAtUtc $(if ($inv -isnot [string] -and $inv.ObservedAtUtc) { [string]$inv.ObservedAtUtc } else { '' }) `
            -ScopeSummary $(if ($inv -isnot [string] -and $inv.ScopeSummary) { [string]$inv.ScopeSummary } else { '' }) `
            -IsHistorical (([bool]($inv -isnot [string] -and $inv.IsHistorical)) -or ($nav.Feature.SafetyClass -ceq 'HistoricalReadOnly')) `
            -SourceLabel $nav.Name `
            -ReturnState $retState
        & $script:wcNavigateWithContext $ctx
    })
    $script:wcControls.ReturnContextBtn.Add_Click({
        if ($null -ne $script:wcState.Operation) { return }
        $ctx = $script:wcState.ActiveContext
        $ret = & $script:wcReadCtxField $ctx 'returnState'
        $retFid = [string](& $script:wcReadCtxField $ret 'FeatureId')
        if ([string]::IsNullOrWhiteSpace($retFid) -or $retFid -ieq 'action-apply' -or $retFid -ieq 'action-preview') { return }
        $srcLabel = [string](& $script:wcReadCtxField $ctx 'sourceLabel')
        if (-not $srcLabel) { $srcLabel = $retFid }
        $retKind = [string](& $script:wcReadCtxField $ret 'KindFilter')
        $retFilter = & $script:wcReadCtxField $ret 'FilterText'
        $script:wcState.ActiveContext = $null
        $script:wcWindow.Tag.ActiveContext = $null
        & $script:wcSelectFeature -Id $retFid
        if ($retKind -and $script:wcControls.Kinds.Items.Contains($retKind)) {
            $script:wcControls.Kinds.SelectedItem = $retKind
        }
        if ($null -ne $retFilter) {
            $script:wcControls.Filter.Text = [string]$retFilter
        }
        $script:wcControls.Status.Text = "Returned to $srcLabel with prior view filter restored."
    })
    $script:wcControls.ClearContextBtn.Add_Click({
        if ($null -ne $script:wcState.Operation) { return }
        $script:wcState.ActiveContext = $null
        $script:wcWindow.Tag.ActiveContext = $null
        $script:wcControls.ContextBanner.Visibility = [Windows.Visibility]::Collapsed
        $script:wcControls.Status.Text = 'Navigation context dismissed.'
    })
    $script:wcControls.Kinds.Add_SelectionChanged({ & $script:wcApplyFilter })
    $script:wcControls.Filter.Add_TextChanged({ & $script:wcApplyFilter })
    $script:wcControls.Results.Add_SelectionChanged({ $script:wcState.ConfirmDeleteId = ''; & $script:wcRenderEvidence; & $script:wcUpdateRowActions })
    $script:wcControls.Collect.Add_Click({ & $script:wcBegin 'Collect' })
    $script:wcControls.Cancel.Add_Click({
        if ($null -ne $script:wcState.Operation) {
            Stop-WinCareRequest -Operation $script:wcState.Operation
            $script:wcControls.Cancel.IsEnabled = $false
            $script:wcControls.Status.Text = 'Cancelling request...'
        }
    })
    $script:wcControls.TabSummaryBtn.Add_Click({
        $script:wcState.EvidenceTab = 'Summary'
        & $script:wcRenderEvidence
    })
    $script:wcControls.TabProvenanceBtn.Add_Click({
        $script:wcState.EvidenceTab = 'Provenance'
        & $script:wcRenderEvidence
    })
    $script:wcControls.TabRawJsonBtn.Add_Click({
        $script:wcState.EvidenceTab = 'RawJson'
        & $script:wcRenderEvidence
    })
    $script:wcControls.EvidenceModeBtn.Add_Click({
        $script:wcState.EvidenceTab = if ($script:wcState.EvidenceTab -eq 'RawJson') { 'Summary' } else { 'RawJson' }
        & $script:wcRenderEvidence
    })
    $script:wcControls.CopyEvidenceBtn.Add_Click({
        if ($script:wcControls.Evidence.Text) {
            try { [Windows.Clipboard]::SetText($script:wcControls.Evidence.Text); $script:wcControls.Status.Text = 'Selected evidence copied to clipboard.' }
            catch { $script:wcControls.Status.Text = 'Could not access clipboard.' }
        }
    })
    $script:wcControls.ViewMode.Add_SelectionChanged({
        $nav = $script:wcControls.Navigation.SelectedItem
        if ($nav) { & $script:wcApplyColumnsForFeature $nav.Feature.Id $nav.Feature }
    })
    $script:wcControls.GroupRows.Add_Checked({ & $script:wcApplyFilter })
    $script:wcControls.GroupRows.Add_Unchecked({ & $script:wcApplyFilter })
    $script:wcControls.ResetViewBtn.Add_Click({
        $script:wcControls.Filter.Text = ''
        $script:wcControls.Kinds.SelectedIndex = 0
        $script:wcControls.GroupRows.IsChecked = $false
        $script:wcControls.ViewMode.SelectedItem = 'Structured'
        & $script:wcApplyFilter
        $script:wcControls.Status.Text = 'View filters reset.'
    })
    $script:wcControls.SavePresetBtn.Add_Click({
        $nav = $script:wcControls.Navigation.SelectedItem
        if (-not $nav) { return }
        $presetName = "$($nav.Id)-" + [DateTime]::Now.ToString('HHmmss')
        try {
            $script:wcState.Prefs = Save-WinCareViewPreset -Name $presetName -FeatureId $nav.Id -FilterText $script:wcControls.Filter.Text.Trim() -KindFilter ([string]$script:wcControls.Kinds.SelectedItem)
            $script:wcControls.Status.Text = "Saved view preset '$presetName' under Favorites."
        }
        catch { $script:wcControls.Status.Text = "Could not save preset: $($_.Exception.Message)" }
    })
    $script:wcControls.PinFavorite.Add_Click({
        $nav = $script:wcControls.Navigation.SelectedItem
        if (-not $nav) { return }
        $curId = $nav.Id
        $script:wcState.Prefs = Set-WinCareFavoriteToggle -FeatureId $curId -Operation 'Toggle'
        & $script:wcRebuildNavigation $curId
        & $script:wcUpdatePinLabel
        $script:wcControls.Status.Text = "Updated Favorites for '$($nav.Name)'."
    })
    $script:wcControls.OpenSettingsBtn.Add_Click({ & $script:wcSelectFeature -Id 'settings' })
    $script:wcControls.ThemeQuickToggle.Add_Click({
        $next = switch ($script:wcState.Prefs.appearance.theme) { 'Light' {'Dark'} 'Dark' {'System'} default {'Light'} }
        $script:wcState.Prefs.appearance.theme = $next
        $script:wcState.Prefs = Save-WinCarePreferences -Preferences $script:wcState.Prefs
        & $script:wcApplyPreferencesLive
        $script:wcControls.Status.Text = "Theme switched to $next."
    })

    # Settings Center handlers
    $script:wcControls.SaveSettingsBtn.Add_Click({
        try {
            $script:wcState.Prefs.appearance.theme = [string]$script:wcControls.SetTheme.SelectedItem
            $script:wcState.Prefs.appearance.fontSize = [string]$script:wcControls.SetFontSize.SelectedItem
            $script:wcState.Prefs.appearance.density = [string]$script:wcControls.SetDensity.SelectedItem
            $script:wcState.Prefs.general.startupPage = [string]$script:wcControls.SetStartupPage.SelectedItem
            $script:wcState.Prefs.general.timeFormat = [string]$script:wcControls.SetTimeFormat.SelectedItem
            $script:wcState.Prefs.diagnostics.defaultHealthProfile = [string]$script:wcControls.SetHealthProfile.SelectedItem
            $script:wcState.Prefs.reports.defaultExportFormat = [string]$script:wcControls.SetExportFormat.SelectedItem
            $retVal = 90
            if ([int]::TryParse($script:wcControls.SetRetentionDays.Text.Trim(), [ref]$retVal)) { $script:wcState.Prefs.dataStorage.retentionDays = $retVal }
            $mode = [string]$script:wcControls.SetViewMode.SelectedItem
            if ($mode -in @('Structured','Compact','Detailed')) { $script:wcState.Prefs.output.defaultViewMode = $mode }
            $rowVal = 500
            if ([int]::TryParse($script:wcControls.SetMaxRows.Text.Trim(), [ref]$rowVal)) { $script:wcState.Prefs.output.maxDisplayRows = [Math]::Min(5000, [Math]::Max(50, $rowVal)) }
            $script:wcState.Prefs.dataStorage.autoSaveHistory = [bool]$script:wcControls.SetAutoSaveHistory.IsChecked
            $script:wcState.Prefs.performance.reuseSessionEngineProof = [bool]$script:wcControls.SetReuseProof.IsChecked
            $script:wcState.Prefs.favorites.openFavoritesOnStart = [bool]$script:wcControls.SetOpenFavorites.IsChecked
            $script:wcState.Prefs.reports.shareSafeMasking = [bool]$script:wcControls.SetShareSafe.IsChecked
            $script:wcState.Prefs = Save-WinCarePreferences -Preferences $script:wcState.Prefs
            & $script:wcApplyPreferencesLive
            & $script:wcRebuildNavigation 'settings'
            $script:wcControls.Status.Text = 'Settings saved and applied live.'
        }
        catch { $script:wcControls.Status.Text = "Settings error: $($_.Exception.Message)" }
    })
    $script:wcControls.ResetAppearanceBtn.Add_Click({
        $script:wcState.Prefs = Reset-WinCarePreferencesSection -Section 'appearance'
        & $script:wcApplyPreferencesLive
        $script:wcControls.Status.Text = 'Appearance settings reset to defaults.'
    })
    $script:wcControls.RestoreDefaultsBtn.Add_Click({
        $script:wcState.Prefs = Reset-WinCarePreferencesSection -Section 'All'
        & $script:wcApplyPreferencesLive
        & $script:wcRebuildNavigation 'settings'
        $script:wcControls.Status.Text = 'All preferences restored to defaults.'
    })
    $script:wcControls.ExportSettingsBtn.Add_Click({
        $dlg = [Microsoft.Win32.SaveFileDialog]::new(); $dlg.Filter = 'JSON files|*.json'; $dlg.FileName = 'wincare-preferences.json'
        if ($dlg.ShowDialog() -eq $true) {
            try { $p = Export-WinCarePreferences -DestinationPath $dlg.FileName; $script:wcControls.Status.Text = "Preferences exported to $p" }
            catch { $script:wcControls.Status.Text = "Export failed: $($_.Exception.Message)" }
        }
    })
    $script:wcControls.ImportSettingsBtn.Add_Click({
        $dlg = [Microsoft.Win32.OpenFileDialog]::new(); $dlg.Filter = 'JSON files|*.json'
        if ($dlg.ShowDialog() -eq $true) {
            try { $script:wcState.Prefs = Import-WinCarePreferences -SourcePath $dlg.FileName; & $script:wcApplyPreferencesLive; & $script:wcRebuildNavigation 'settings'; $script:wcControls.Status.Text = 'Preferences imported and applied.' }
            catch { $script:wcControls.Status.Text = "Import failed: $($_.Exception.Message)" }
        }
    })

    # History & Data Management button handlers
    $script:wcRunHistOp = {
        param([string]$Op, [string]$In1 = '', [string]$In2 = '')
        $options = @{}
        foreach ($key in $script:wcState.Options.Keys) {
            $control = $script:wcState.Options[$key].Control
            $val = if ($control -is [Windows.Controls.ComboBox]) { [string]$control.SelectedItem } else { $control.Text.Trim() }
            if ($val -ne '') { $options[$key] = $val }
        }
        $options['Operation'] = $Op
        $script:wcControls.Input.Text = $In1
        $script:wcControls.Other.Text = $In2
        & $script:wcBegin 'Collect' '' $options
    }
    $script:wcControls.HistOpenBtn.Add_Click({ $s = $script:wcControls.Results.SelectedItem; if ($s -and $s.Id -and $s.Id -ne 'db-summary') { & $script:wcRunHistOp 'Open' $s.Id } })
    $script:wcControls.HistPinBtn.Add_Click({ $s = $script:wcControls.Results.SelectedItem; if ($s -and $s.Id -and $s.Id -ne 'db-summary') { & $script:wcRunHistOp 'Pin' $s.Id } })
    $script:wcControls.HistUnpinBtn.Add_Click({ $s = $script:wcControls.Results.SelectedItem; if ($s -and $s.Id -and $s.Id -ne 'db-summary') { & $script:wcRunHistOp 'Unpin' $s.Id } })
    $script:wcControls.HistArchiveBtn.Add_Click({ $s = $script:wcControls.Results.SelectedItem; $id = if ($s -and $s.Id -and $s.Id -ne 'db-summary') { $s.Id } else { $script:wcControls.Input.Text.Trim() }; if ($id) { & $script:wcRunHistOp 'Archive' $id } })
    $script:wcControls.HistUnarchiveBtn.Add_Click({ $s = $script:wcControls.Results.SelectedItem; $id = if ($s -and $s.Id -and $s.Id -ne 'db-summary') { $s.Id } else { $script:wcControls.Input.Text.Trim() }; if ($id) { & $script:wcRunHistOp 'Unarchive' $id } })
    $script:wcControls.HistAnnotateBtn.Add_Click({
        $s = $script:wcControls.Results.SelectedItem
        $id = if ($s -and $s.Id -and $s.Id -ne 'db-summary') { $s.Id } else { $script:wcControls.Input.Text.Trim() }
        if (-not $id) { $script:wcControls.Status.Text = 'Select or enter a historical run ID to annotate.'; return }
        $script:wcControls.Input.Text = $id
        if ($script:wcState.Options.ContainsKey('Operation')) { $script:wcState.Options['Operation'].Control.SelectedItem = 'Annotate' }
        $script:wcControls.Status.Text = "Enter a display name, notes, or tags in the options, then click Load / Run to annotate $id."
    })
    $script:wcControls.HistBaselineBtn.Add_Click({
        $s = $script:wcControls.Results.SelectedItem
        $id = if ($s -and $s.Id -and $s.Id -ne 'db-summary') { $s.Id } else { $script:wcControls.Input.Text.Trim() }
        if ($id) {
            $bName = if ($script:wcControls.Other.Text.Trim()) { $script:wcControls.Other.Text.Trim() } else { 'Baseline-' + [DateTime]::Now.ToString('yyyyMMdd-HHmmss') }
            & $script:wcRunHistOp 'Baseline' $id $bName
        }
    })
    $script:wcControls.HistCompareBtn.Add_Click({
        $sels = @($script:wcControls.Results.SelectedItems | Where-Object { $_.Id -and $_.Id -ne 'db-summary' })
        if ($sels.Count -ge 2) { & $script:wcRunHistOp 'Compare' $sels[0].Id $sels[1].Id }
        elseif ($script:wcControls.Input.Text.Trim() -and $script:wcControls.Other.Text.Trim()) { & $script:wcRunHistOp 'Compare' $script:wcControls.Input.Text.Trim() $script:wcControls.Other.Text.Trim() }
        else { $script:wcControls.Status.Text = 'Select two historical runs (Ctrl+Click) or fill both Run ID boxes to compare.' }
    })
    $script:wcControls.HistDeleteBtn.Add_Click({
        $s = $script:wcControls.Results.SelectedItem
        $id = if ($s -and $s.Id -and $s.Id -ne 'db-summary') { $s.Id } else { $script:wcControls.Input.Text.Trim() }
        if (-not $id) { $script:wcControls.Status.Text = 'Select or enter a historical run ID to delete.'; return }
        if ($script:wcState.ConfirmDeleteId -cne $id) {
            $script:wcState.ConfirmDeleteId = $id
            $script:wcControls.Status.Text = "Permanent deletion selected for $id. Click Delete record again to confirm. Pinned and baseline records remain protected."
            return
        }
        $script:wcState.ConfirmDeleteId = ''
        & $script:wcRunHistOp 'Delete' $id
    })
    $script:wcControls.HistIntegrityBtn.Add_Click({ & $script:wcRunHistOp 'Integrity' })
    $script:wcControls.HistBackupBtn.Add_Click({ & $script:wcRunHistOp 'Backup' $script:wcControls.Input.Text.Trim() })
    $script:wcControls.HistRestoreBtn.Add_Click({
        $typed = $script:wcControls.Input.Text.Trim()
        if (-not $typed) {
            $dlg = [Microsoft.Win32.OpenFileDialog]::new(); $dlg.Filter = 'SQLite DB files|*.db|All files|*.*'
            if ($dlg.ShowDialog() -eq $true) { $typed = $dlg.FileName }
        }
        if (-not $typed) { return }
        if ($script:wcState.ConfirmRestorePath -cne $typed) {
            $script:wcState.ConfirmRestorePath = $typed
            $script:wcControls.Input.Text = $typed
            $script:wcControls.Status.Text = "Restore selected from $typed. Click Restore DB again to confirm; a verified pre-restore backup is created first."
            return
        }
        $script:wcState.ConfirmRestorePath = ''
        & $script:wcRunHistOp 'Restore' $typed
    })
    $script:wcControls.HistImportBtn.Add_Click({ & $script:wcRunHistOp 'ImportLegacy' $script:wcControls.Input.Text.Trim() })
    $script:wcControls.HistRetentionBtn.Add_Click({ & $script:wcRunHistOp 'Retention' })

    # Favorites bar handlers (strictly navigation-only; never auto-collect!)
    $script:wcControls.FavOpenBtn.Add_Click({
        $s = $script:wcControls.Results.SelectedItem
        if (-not $s -or -not $s.Id) { return }
        & $script:wcSelectFeature -Id $s.Id
        if ($s.Kind -eq 'Saved preset' -and $s.Raw) {
            if ($s.Raw.PSObject.Properties['kindFilter'] -and $s.Raw.kindFilter) {
                $kf = [string]$s.Raw.kindFilter
                if (-not $script:wcControls.Kinds.Items.Contains($kf)) { $null = $script:wcControls.Kinds.Items.Add($kf) }
                $script:wcControls.Kinds.SelectedItem = $kf
            }
            if ($s.Raw.PSObject.Properties['filterText']) { $script:wcControls.Filter.Text = [string]$s.Raw.filterText }
        }
    })
    $script:wcControls.FavUpBtn.Add_Click({ $s = $script:wcControls.Results.SelectedItem; if ($s -and $s.Id) { $script:wcState.Prefs = Set-WinCareFavoriteToggle -FeatureId $s.Id -Operation 'MoveUp'; & $script:wcRebuildNavigation 'favorites'; & $script:wcBegin 'Collect' } })
    $script:wcControls.FavDownBtn.Add_Click({ $s = $script:wcControls.Results.SelectedItem; if ($s -and $s.Id) { $script:wcState.Prefs = Set-WinCareFavoriteToggle -FeatureId $s.Id -Operation 'MoveDown'; & $script:wcRebuildNavigation 'favorites'; & $script:wcBegin 'Collect' } })
    $script:wcControls.FavRemoveBtn.Add_Click({ $s = $script:wcControls.Results.SelectedItem; if ($s -and $s.Id) { $script:wcState.Prefs = Set-WinCareFavoriteToggle -FeatureId $s.Id -Operation 'Remove'; & $script:wcRebuildNavigation 'favorites'; & $script:wcBegin 'Collect' } })

    # Existing contextual & action handlers (100% preserved!)
    $script:wcControls.UseSelection.Add_Click({
        $sel = @($script:wcControls.Results.SelectedItems)
        $diag = @($sel | Where-Object Kind -eq 'Diagnostic' | ForEach-Object Id | Sort-Object -Unique)
        $scen = @($sel | Where-Object Kind -eq 'Scenario' | Select-Object -First 1)
        if ($diag.Count) { & $script:wcSelectFeature -Id 'diagnostics' -InputValue ($diag -join ',') -OptionValues @{Profile='Custom'} }
        elseif ($scen.Count) { & $script:wcSelectFeature -Id 'scenario' -InputValue $scen[0].Id }
    })
    $script:wcControls.OpenRun.Add_Click({ $s = $script:wcControls.Results.SelectedItem; if ($s -and $s.Kind -eq 'Saved run') { & $script:wcSelectFeature -Id 'run' -InputValue $s.Id; & $script:wcBegin 'Collect' } })
    $script:wcControls.SaveBaseline.Add_Click({ $s = $script:wcControls.Results.SelectedItem; if ($s -and $s.Kind -eq 'Saved run') { & $script:wcSelectFeature -Id 'baseline' -InputValue $s.Id -OtherValue 'baseline' } })
    $script:wcControls.UseBefore.Add_Click({ $s = $script:wcControls.Results.SelectedItem; if ($s -and $s.Kind -in @('Saved run','Baseline')) { $script:wcState.Before = $s.Id; if ($script:wcState.Before -and $script:wcState.After) { & $script:wcSelectFeature -Id 'compare-runs' -InputValue $script:wcState.Before -OtherValue $script:wcState.After } else { $script:wcControls.Status.Text = "Selected $($s.Id) as before." } } })
    $script:wcControls.UseAfter.Add_Click({ $s = $script:wcControls.Results.SelectedItem; if ($s -and $s.Kind -in @('Saved run','Baseline')) { $script:wcState.After = $s.Id; if ($script:wcState.Before -and $script:wcState.After) { & $script:wcSelectFeature -Id 'compare-runs' -InputValue $script:wcState.Before -OtherValue $script:wcState.After } else { $script:wcControls.Status.Text = "Selected $($s.Id) as after." } } })
    $script:wcControls.InspectCurrent.Add_Click({ $s = $script:wcControls.Results.SelectedItem; if ($s -and $s.Id) { & $script:wcSelectFeature -Id 'record' -InputValue $s.Id; & $script:wcBegin 'Collect' } })
    $script:wcControls.PreviewAction.Add_Click({
        $s = $script:wcControls.Results.SelectedItem
        if (-not $s -or -not $s.Raw -or -not $s.Raw.PSObject.Properties['ActionId'] -or -not $s.Raw.ActionId) { return }
        $t = [string]$s.Raw.ActionTarget
        if ($s.Raw.ActionId -eq 'WinCare.Service.Manage') {
            $op = switch ([string]$script:wcControls.ServiceOperation.SelectedItem) {
                'Start' {'Start'} 'Stop' {'Stop'} 'Restart' {'Restart'}
                'Set Automatic' {'Automatic'} 'Set Manual' {'Manual'} 'Set Disabled' {'Disabled'} default {'Start'}
            }
            $t = "$t|$op"
        }
        & $script:wcSelectFeature -Id 'action-preview' -InputValue ([string]$s.Raw.ActionId) -OtherValue $t
        & $script:wcBegin 'Collect'
    })
    $script:wcControls.PreviewTerminate.Add_Click({
        $s = $script:wcControls.Results.SelectedItem
        if ($s -and $s.Raw -and $s.Raw.PSObject.Properties['TerminateId'] -and $s.Raw.TerminateId) {
            & $script:wcSelectFeature -Id 'action-preview' -InputValue ([string]$s.Raw.TerminateId) -OtherValue ([string]$s.Raw.ActionTarget)
            & $script:wcBegin 'Collect'
        }
    })
    $script:wcControls.PreviewPurge.Add_Click({
        $s = $script:wcControls.Results.SelectedItem
        if ($s -and $s.Raw -and $s.Raw.PSObject.Properties['PurgeTarget'] -and $s.Raw.PurgeTarget) {
            & $script:wcSelectFeature -Id 'action-preview' -InputValue 'WinCare.Cache.Purge' -OtherValue ([string]$s.Raw.PurgeTarget)
            & $script:wcBegin 'Collect'
        }
    })
    $script:wcControls.PrepareApproval.Add_Click({
        $s = $script:wcControls.Results.SelectedItem
        if (-not $s -or -not $s.Raw -or -not $s.Raw.PSObject.Properties['PlanId'] -or -not $s.Raw.PlanId) { return }
        $planId = [string]$s.Raw.PlanId
        $isButton = [bool]$s.Raw.ConfirmWithButton
        & $script:wcSelectFeature -Id 'action-apply' -InputValue $planId -OtherValue ''
        $script:wcState.ConfirmPlanId = if ($isButton) { $planId } else { '' }
        if ($isButton) {
            $script:wcControls.OtherInputPanel.Visibility = [Windows.Visibility]::Collapsed
            $script:wcControls.OtherLabel.Visibility = [Windows.Visibility]::Collapsed
            $script:wcControls.Other.Visibility = [Windows.Visibility]::Collapsed
        }
        $script:wcControls.ApprovalHint.Visibility = [Windows.Visibility]::Visible
        $script:wcControls.ApprovalHint.Text = if ($isButton) { "Low-risk review ready. Click Confirm & apply before $($s.Raw.ExpiresUtc)." } else { "Type exact approval phrase '$($s.Raw.ApproveText)' before $($s.Raw.ExpiresUtc)." }
    })

    $script:wcBrowsePath = {
        param([Windows.Controls.TextBox]$Target)
        $nav = $script:wcControls.Navigation.SelectedItem
        if (-not $nav) { return }
        $feature = $nav.Feature
        if ($feature.Input -in @('Root','OptionalRoot')) {
            $dlg = [Windows.Forms.FolderBrowserDialog]::new()
            if ($dlg.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) { $Target.Text = $dlg.SelectedPath }
            $dlg.Dispose()
        }
        else {
            $dlg = [Microsoft.Win32.OpenFileDialog]::new()
            $dlg.Filter = switch ($feature.Input) { 'Csv' {'CSV files|*.csv'} 'Script' {'Scripts|*.ps1;*.psm1;*.psd1;*.cmd;*.bat;*.vbs;*.js'} 'HistoryQuery' {'SQLite DB|*.db|All files|*.*'} default {'JSON files|*.json'} }
            if ($dlg.ShowDialog() -eq $true) { $Target.Text = $dlg.FileName }
        }
    }
    $script:wcControls.Browse.Add_Click({ & $script:wcBrowsePath $script:wcControls.Input })
    $script:wcControls.BrowseOther.Add_Click({ & $script:wcBrowsePath $script:wcControls.Other })
    $script:wcControls.BrowseExportFolder.Add_Click({
        $dlg = [Windows.Forms.FolderBrowserDialog]::new()
        if ($dlg.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) { $script:wcControls.ExportFolder.Text = $dlg.SelectedPath }
        $dlg.Dispose()
    })
    $script:wcControls.Export.Add_Click({
        $folder = $script:wcControls.ExportFolder.Text.Trim()
        if ($folder -and (Test-Path -LiteralPath $folder -PathType Container)) {
            & $script:wcBegin 'Export' $folder
            return
        }
        $dlg = [Windows.Forms.FolderBrowserDialog]::new()
        if ($dlg.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) {
            $script:wcControls.ExportFolder.Text = $dlg.SelectedPath
            & $script:wcBegin 'Export' $dlg.SelectedPath
        }
        $dlg.Dispose()
    })

    $script:wcWindow.Add_Closing({
        param($winSender, $cancelArgs)
        $null = $winSender
        if ($null -ne $script:wcState.Operation) {
            Stop-WinCareRequest -Operation $script:wcState.Operation
            $cancelArgs.Cancel = $true
            $script:wcControls.Status.Text = 'Cancelling active request before closing...'
            return
        }
        $script:wcTimer.Stop()
        try {
            $nav = $script:wcControls.Navigation.SelectedItem
            if ($nav -and $script:wcState.Prefs.general.rememberLastPage) {
                $script:wcState.Prefs.general.lastOpenedPage = $nav.Id
                $null = Save-WinCarePreferences -Preferences $script:wcState.Prefs
            }
        }
        catch { $null = $_ }
    })

    # Initialize theme, navigation, and landing page
    & $script:wcApplyPreferencesLive
    $startId = if ($prefs.favorites.openFavoritesOnStart) { 'favorites' }
        elseif ($prefs.general.rememberLastPage -and $prefs.general.lastOpenedPage) { [string]$prefs.general.lastOpenedPage }
        else { [string]$prefs.general.startupPage }
    & $script:wcRebuildNavigation $startId
    return $script:wcWindow
}

Export-ModuleMember -Function New-WinCareWindow
