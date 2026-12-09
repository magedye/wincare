#requires -Version 5.1
<#
.SYNOPSIS
    WinCare WPF Design System - Light, Dark, and System themes, typography,
    density tokens, semantic status indicators, and accessible button styles.
#>
Set-StrictMode -Version Latest

function Get-WinCareResolvedThemeName {
    [CmdletBinding()]
    [OutputType([string])]
    param([ValidateSet('Light','Dark','System')][string]$ThemePreference = 'System')

    if ($ThemePreference -in @('Light','Dark')) { return $ThemePreference }
    try {
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Themes\Personalize', $false)
        if ($null -ne $key) {
            try {
                $val = $key.GetValue('AppsUseLightTheme', 1)
                if ([int]$val -eq 0) { return 'Dark' }
            }
            finally { $key.Dispose() }
        }
    }
    catch { $null = $_ }
    return 'Light'
}

function Get-WinCareThemeTokens {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [ValidateSet('Light','Dark','System')][string]$ThemePreference = 'System',
        [ValidateSet('Small','Standard','Large')][string]$FontSize = 'Standard',
        [ValidateSet('Compact','Comfortable','Spacious')][string]$Density = 'Comfortable'
    )

    $resolved = Get-WinCareResolvedThemeName -ThemePreference $ThemePreference
    $baseFont = switch ($FontSize) { 'Small' { 12 } 'Large' { 15 } default { 13 } }
    $titleFont = $baseFont + 9
    $captionFont = [Math]::Max(10, $baseFont - 2)
    $metricFont = $baseFont + 5
    $brandFont = $baseFont + 6
    $rowHeight = switch ($Density) { 'Compact' { 24 } 'Spacious' { 34 } default { 28 } }
    $padY = switch ($Density) { 'Compact' { 3 } 'Spacious' { 8 } default { 5 } }

    if ($resolved -eq 'Dark') {
        return @{
            ResolvedTheme     = 'Dark'
            BaseFontSize      = $baseFont
            TitleFontSize     = $titleFont
            CaptionFontSize   = $captionFont
            MetricFontSize    = $metricFont
            BrandFontSize     = $brandFont
            RowHeight         = $rowHeight
            ControlPadY       = $padY
            WindowBg          = '#0F172A'
            SidebarBg         = '#0B1220'
            SidebarBorder     = '#1E293B'
            SidebarHoverBg    = '#162236'
            SidebarSelectedBg = '#1D4ED8'
            SidebarText       = '#E2E8F0'
            SidebarHeader     = '#93C5FD'
            SidebarMutedText  = '#94A3B8'
            SurfaceBg         = '#1E293B'
            SurfaceAltBg      = '#162033'
            CardBg            = '#1E293B'
            CardBorder        = '#334155'
            AccentPrimary     = '#3B82F6'
            AccentSoftBg      = '#172554'
            AccentBorder      = '#1E40AF'
            TextPrimary       = '#F8FAFC'
            TextSecondary     = '#CBD5E1'
            TextMuted         = '#94A3B8'
            InputBg           = '#0F172A'
            InputBorder       = '#475569'
            FocusBorder       = '#60A5FA'
            HoverBg           = '#283548'
            PressedBg         = '#334155'
            PopupBg           = '#1E293B'
            PopupBorder       = '#475569'
            PopupHoverBg      = '#2D3F59'
            GridHeaderBg      = '#162033'
            GridAltRowBg      = '#172338'
            GridHoverBg       = '#24344D'
            GridLine          = '#293548'
            SelectionBg       = '#1D4ED8'
            SelectionFg       = '#FFFFFF'
            BannerInfoBg      = '#172554'
            BannerInfoFg      = '#BFDBFE'
            BannerInfoBorder  = '#1E40AF'
            BannerWarnBg      = '#451A03'
            BannerWarnFg      = '#FDE68A'
            BannerWarnBorder  = '#92400E'
            StatusOkBg        = '#064E3B'
            StatusOkFg        = '#6EE7B7'
            StatusWarnBg      = '#451A03'
            StatusWarnFg      = '#FCD34D'
            StatusErrBg       = '#450A0A'
            StatusErrFg       = '#FCA5A5'
            StatusInfoBg      = '#172554'
            StatusInfoFg      = '#93C5FD'
            StatusNeutralBg   = '#334155'
            StatusNeutralFg   = '#CBD5E1'
            MeterTrackBg      = '#0F172A'
            MeterOkFill       = '#10B981'
            MeterWarnFill     = '#F59E0B'
            MeterErrFill      = '#EF4444'
            MeterInfoFill     = '#3B82F6'
            BtnCollectBg      = '#2563EB'
            BtnCollectFg      = '#FFFFFF'
            BtnViewBg         = '#334155'
            BtnViewFg         = '#F8FAFC'
            BtnFilterBg       = '#1E293B'
            BtnFilterFg       = '#E2E8F0'
            BtnExportBg       = '#0D9488'
            BtnExportFg       = '#FFFFFF'
            BtnActionBg       = '#D97706'
            BtnActionFg       = '#FFFFFF'
            BtnDangerBg       = '#DC2626'
            BtnDangerFg       = '#FFFFFF'
        }
    }

    return @{
        ResolvedTheme     = 'Light'
        BaseFontSize      = $baseFont
        TitleFontSize     = $titleFont
        CaptionFontSize   = $captionFont
        MetricFontSize    = $metricFont
        BrandFontSize     = $brandFont
        RowHeight         = $rowHeight
        ControlPadY       = $padY
        WindowBg          = '#F3F6FA'
        SidebarBg         = '#10253A'
        SidebarBorder     = '#1E3A56'
        SidebarHoverBg    = '#1A3652'
        SidebarSelectedBg = '#2563EB'
        SidebarText       = '#E2ECF7'
        SidebarHeader     = '#93C5FD'
        SidebarMutedText  = '#9BB3CA'
        SurfaceBg         = '#FFFFFF'
        SurfaceAltBg      = '#F8FAFC'
        CardBg            = '#FFFFFF'
        CardBorder        = '#D5E0EC'
        AccentPrimary     = '#1D4ED8'
        AccentSoftBg      = '#EFF6FF'
        AccentBorder      = '#BFDBFE'
        TextPrimary       = '#0F172A'
        TextSecondary     = '#334155'
        TextMuted         = '#64748B'
        InputBg           = '#FFFFFF'
        InputBorder       = '#CBD5E1'
        FocusBorder       = '#2563EB'
        HoverBg           = '#E2E8F0'
        PressedBg         = '#CBD5E1'
        PopupBg           = '#FFFFFF'
        PopupBorder       = '#CBD5E1'
        PopupHoverBg      = '#EFF6FF'
        GridHeaderBg      = '#EBF1F8'
        GridAltRowBg      = '#F8FAFC'
        GridHoverBg       = '#EFF6FF'
        GridLine          = '#E2E8F0'
        SelectionBg       = '#2563EB'
        SelectionFg       = '#FFFFFF'
        BannerInfoBg      = '#DBEAFE'
        BannerInfoFg      = '#1E3A8A'
        BannerInfoBorder  = '#93C5FD'
        BannerWarnBg      = '#FEF3C7'
        BannerWarnFg      = '#92400E'
        BannerWarnBorder  = '#FCD34D'
        StatusOkBg        = '#DCFCE7'
        StatusOkFg        = '#166534'
        StatusWarnBg      = '#FEF3C7'
        StatusWarnFg      = '#92400E'
        StatusErrBg       = '#FEE2E2'
        StatusErrFg       = '#991B1B'
        StatusInfoBg      = '#DBEAFE'
        StatusInfoFg      = '#1E40AF'
        StatusNeutralBg   = '#E2E8F0'
        StatusNeutralFg   = '#334155'
        MeterTrackBg      = '#E2E8F0'
        MeterOkFill       = '#16A34A'
        MeterWarnFill     = '#D97706'
        MeterErrFill      = '#DC2626'
        MeterInfoFill     = '#2563EB'
        BtnCollectBg      = '#1D4ED8'
        BtnCollectFg      = '#FFFFFF'
        BtnViewBg         = '#E2E8F0'
        BtnViewFg         = '#0F172A'
        BtnFilterBg       = '#FFFFFF'
        BtnFilterFg       = '#1E293B'
        BtnExportBg       = '#0F766E'
        BtnExportFg       = '#FFFFFF'
        BtnActionBg       = '#B45309'
        BtnActionFg       = '#FFFFFF'
        BtnDangerBg       = '#B91C1C'
        BtnDangerFg       = '#FFFFFF'
    }
}

function Apply-WinCareThemeToWindow {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.Windows.Window]$Window,
        [Parameter(Mandatory)][hashtable]$Tokens
    )

    $converter = [System.Windows.Media.BrushConverter]::new()
    $res = $Window.Resources
    foreach ($key in $Tokens.Keys) {
        $val = $Tokens[$key]
        if ($val -is [string] -and $val -match '^#[0-9A-Fa-f]{6}$') {
            $res["Brush.$key"] = $converter.ConvertFromString($val)
        }
    }
    $res['FontSize.Base'] = [double]$Tokens.BaseFontSize
    $res['FontSize.Title'] = [double]$Tokens.TitleFontSize
    $res['FontSize.Caption'] = [double]$Tokens.CaptionFontSize
    $res['FontSize.Metric'] = [double]$Tokens.MetricFontSize
    $res['FontSize.Brand'] = [double]$Tokens.BrandFontSize
    $res['Grid.RowHeight'] = [double]$Tokens.RowHeight
    $padY = [double]$Tokens.ControlPadY
    $res['Control.PaddingButton'] = [System.Windows.Thickness]::new(8, $padY, 8, $padY)
    $res['Control.PaddingText'] = [System.Windows.Thickness]::new(5, $padY, 5, $padY)
    $res['Control.PaddingCombo'] = [System.Windows.Thickness]::new(7, $padY, 24, $padY)
    $res['Control.PaddingNavigation'] = [System.Windows.Thickness]::new(8, $padY, 8, $padY)
    $res['Grid.PaddingHeader'] = [System.Windows.Thickness]::new(9, $padY, 9, $padY)
    $res['Grid.PaddingCell'] = [System.Windows.Thickness]::new(7, $padY, 0, $padY)
    $Window.FontSize = [double]$Tokens.BaseFontSize
    $Window.Background = $res['Brush.WindowBg']
    $Window.Foreground = $res['Brush.TextPrimary']
}

Export-ModuleMember -Function Get-WinCareResolvedThemeName,Get-WinCareThemeTokens,Apply-WinCareThemeToWindow
