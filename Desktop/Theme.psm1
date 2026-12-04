#requires -Version 5.1
<#
.SYNOPSIS
    WinCare WPF Design System - Light, Dark, and System themes, typography,
    density tokens, and accessible 6-category semantic button styles.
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
    $titleFont = $baseFont + 10
    $rowHeight = switch ($Density) { 'Compact' { 24 } 'Spacious' { 34 } default { 28 } }
    $padY = switch ($Density) { 'Compact' { 3 } 'Spacious' { 8 } default { 5 } }

    if ($resolved -eq 'Dark') {
        return @{
            ResolvedTheme   = 'Dark'
            BaseFontSize    = $baseFont
            TitleFontSize   = $titleFont
            RowHeight       = $rowHeight
            ControlPadY     = $padY
            WindowBg        = '#0F172A'
            SidebarBg       = '#0B1220'
            SidebarBorder   = '#1E293B'
            SurfaceBg       = '#1E293B'
            SurfaceAltBg    = '#162033'
            CardBg          = '#1E293B'
            CardBorder      = '#334155'
            TextPrimary     = '#F8FAFC'
            TextSecondary   = '#CBD5E1'
            TextMuted       = '#94A3B8'
            SidebarText     = '#E2E8F0'
            SidebarHeader   = '#93C5FD'
            InputBg         = '#0F172A'
            InputBorder     = '#475569'
            GridHeaderBg    = '#162033'
            GridAltRowBg    = '#172338'
            GridLine        = '#334155'
            SelectionBg     = '#1D4ED8'
            SelectionFg     = '#FFFFFF'
            BannerInfoBg    = '#172554'
            BannerInfoFg    = '#BFDBFE'
            BannerWarnBg    = '#451A03'
            BannerWarnFg    = '#FDE68A'
            BtnCollectBg    = '#2563EB'
            BtnCollectFg    = '#FFFFFF'
            BtnViewBg       = '#334155'
            BtnViewFg       = '#F8FAFC'
            BtnFilterBg     = '#1E293B'
            BtnFilterFg     = '#E2E8F0'
            BtnExportBg     = '#0D9488'
            BtnExportFg     = '#FFFFFF'
            BtnActionBg     = '#D97706'
            BtnActionFg     = '#FFFFFF'
            BtnDangerBg     = '#DC2626'
            BtnDangerFg     = '#FFFFFF'
        }
    }

    return @{
        ResolvedTheme   = 'Light'
        BaseFontSize    = $baseFont
        TitleFontSize   = $titleFont
        RowHeight       = $rowHeight
        ControlPadY     = $padY
        WindowBg        = '#F3F6FA'
        SidebarBg       = '#10253A'
        SidebarBorder   = '#1E3A56'
        SurfaceBg       = '#FFFFFF'
        SurfaceAltBg    = '#F8FAFC'
        CardBg          = '#FFFFFF'
        CardBorder      = '#D5E0EC'
        TextPrimary     = '#0F172A'
        TextSecondary   = '#334155'
        TextMuted       = '#64748B'
        SidebarText     = '#E2ECF7'
        SidebarHeader   = '#93C5FD'
        InputBg         = '#FFFFFF'
        InputBorder     = '#CBD5E1'
        GridHeaderBg    = '#EBF1F8'
        GridAltRowBg    = '#F8FAFC'
        GridLine        = '#E2E8F0'
        SelectionBg     = '#2563EB'
        SelectionFg     = '#FFFFFF'
        BannerInfoBg    = '#DBEAFE'
        BannerInfoFg    = '#1E3A8A'
        BannerWarnBg    = '#FEF3C7'
        BannerWarnFg    = '#92400E'
        BtnCollectBg    = '#1D4ED8'
        BtnCollectFg    = '#FFFFFF'
        BtnViewBg       = '#E2E8F0'
        BtnViewFg       = '#0F172A'
        BtnFilterBg     = '#FFFFFF'
        BtnFilterFg     = '#1E293B'
        BtnExportBg     = '#0F766E'
        BtnExportFg     = '#FFFFFF'
        BtnActionBg     = '#B45309'
        BtnActionFg     = '#FFFFFF'
        BtnDangerBg     = '#B91C1C'
        BtnDangerFg     = '#FFFFFF'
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
    $res['Grid.RowHeight'] = [double]$Tokens.RowHeight
    $Window.FontSize = [double]$Tokens.BaseFontSize
    $Window.Background = $res['Brush.WindowBg']
    $Window.Foreground = $res['Brush.TextPrimary']
}

Export-ModuleMember -Function Get-WinCareResolvedThemeName,Get-WinCareThemeTokens,Apply-WinCareThemeToWindow
