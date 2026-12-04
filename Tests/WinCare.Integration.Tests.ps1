#requires -Version 5.1
<#
.SYNOPSIS
    WinCare Integration Pester Unit & Regression Suite (Gates A, B, C, D, E).
    Tests WinCare's actual Integration/ modules without mutating owner system state.
#>
BeforeAll {
    $wcRoot = Split-Path $PSScriptRoot -Parent
    $intDir = Join-Path $wcRoot 'Integration'
    foreach ($m in @('Engine', 'Requests', 'Settings', 'Theme', 'DesktopLogic', 'History', 'CustodyFile')) {
        Import-Module (Join-Path $intDir "$m.psm1") -Force -DisableNameChecking
    }
}

Describe 'WinCare Versioning & Feature Catalog (Requests.psm1)' {
    It 'Accepts valid RC and stable GA version identifiers' {
        $cat = Get-WinCareCatalog
        $cat.Version | Should -Match '^\d+\.\d+\.\d+(?:-rc\.\d+)?$'
        $cat.Items.Count | Should -BeGreaterOrEqual 40
        @($cat.Items | Where-Object Id -eq 'dashboard').Count | Should -Be 1
        @($cat.Items | Where-Object Id -eq 'history').Count | Should -Be 1
        @($cat.Items | Where-Object Id -eq 'history-data').Count | Should -Be 1
        @($cat.Items | Where-Object Id -eq 'settings').Count | Should -Be 1
        @($cat.Items | Where-Object Id -eq 'favorites').Count | Should -Be 1
    }

    It 'Rejects unknown features cleanly' {
        { Start-WinCareRequest -Feature 'nonexistent-xyz' -EngineRoot 'C:\Windows' } | Should -Throw '*Unknown WinCare feature*'
    }
}

Describe 'WinCare Engine Pinning & Safe Local Path Validation (Engine.psm1)' {
    It 'Exposes pinned Standard and Signed hashes for LSDR 0.3.0-rc.1' {
        $std = Get-WinCareEnginePin -DistributionProfile Standard
        $sgn = Get-WinCareEnginePin -DistributionProfile Signed
        $std.Manifest | Should -Be 'PACKAGE-MANIFEST.json'
        $sgn.Manifest | Should -Be 'SIGNED-MANIFEST.json'
        $std.ZipSha256 | Should -Match '^[A-F0-9]{64}$'
        $sgn.ZipSha256 | Should -Match '^[A-F0-9]{64}$'
        $std.ZipSha256 | Should -Not -Be $sgn.ZipSha256
    }

    It 'Rejects UNC and relative paths in Resolve-WinCareLocalPath' {
        { Resolve-WinCareLocalPath -Path '\\server\share\file.txt' } | Should -Throw '*absolute local path*'
        { Resolve-WinCareLocalPath -Path 'relative\path.txt' } | Should -Throw '*absolute local path*'
    }

    It 'Rejects runtime .json and .psm1 tampering under AllowSessionReuse with unchanged PACKAGE-MANIFEST' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('wc-eng-tamper-' + [guid]::NewGuid().ToString('N'))
        try {
            $packagedEngine = Join-Path (Split-Path $PSScriptRoot -Parent) 'Engine\LSDR'
            if (Test-Path -LiteralPath (Join-Path $packagedEngine 'PACKAGE-MANIFEST.json')) {
                Copy-Item -LiteralPath "$packagedEngine\*" -Destination $tmp -Recurse -Force
            } else {
                Add-Type -AssemblyName System.IO.Compression.FileSystem
                [IO.Compression.ZipFile]::ExtractToDirectory('D:\APP\LSDR\release-0.3.0-rc.1-final\packages\LSDR-0.3.0-rc.1-Standard.zip', $tmp)
            }
            $null = Confirm-WinCareEngine -EngineRoot $tmp -DistributionProfile Standard -AllowSessionReuse
            $cfgFile = Join-Path $tmp 'Modules\Remediations\ClearWindowsUpdateDownloadCache\module.json'
            [IO.File]::WriteAllText($cfgFile, ([IO.File]::ReadAllText($cfgFile) + "`r`n"))
            { Confirm-WinCareEngine -EngineRoot $tmp -DistributionProfile Standard -AllowSessionReuse } | Should -Throw '*integrity or profile verification failed*'
        }
        finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'WinCare Settings, Preferences, Favorites & Saved View Presets (Settings.psm1)' {
    It 'Persists, migrates, resets, exports, and imports preferences atomically' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('wc-prefs-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $tmp -Force
        try {
            $pFile = Join-Path $tmp 'preferences.json'
            $prefs = Get-WinCarePreferences -OverridePath $pFile
            $prefs.appearance.theme = 'Dark'
            $prefs.appearance.density = 'Compact'
            $prefs.dataStorage.retentionDays = 45
            $saved = Save-WinCarePreferences -Preferences $prefs -OverridePath $pFile
            $saved.appearance.theme | Should -Be 'Dark'

            $reloaded = Get-WinCarePreferences -OverridePath $pFile
            $reloaded.appearance.theme | Should -Be 'Dark'
            $reloaded.appearance.density | Should -Be 'Compact'
            $reloaded.dataStorage.retentionDays | Should -Be 45

            # Export and import
            $expPath = Join-Path $tmp 'exported.json'
            Export-WinCarePreferences -DestinationPath $expPath -OverridePath $pFile | Should -Be $expPath
            $reset = Reset-WinCarePreferencesSection -Section 'appearance' -OverridePath $pFile
            $reset.appearance.theme | Should -Be 'System'

            $imp = Import-WinCarePreferences -SourcePath $expPath -OverridePath $pFile
            $imp.appearance.theme | Should -Be 'Dark'
        }
        finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Rejects forbidden policy/credential/command fields and cannot disable mandatory secret redaction' {
        $bad = Get-WinCareDefaultPreferences
        $bad | Add-Member -NotePropertyName 'approvalPhrase' -NotePropertyValue 'APPROVE 123'
        (Test-WinCarePreferencesValid -Preferences $bad).IsValid | Should -BeFalse

        $bad2 = Get-WinCareDefaultPreferences
        $bad2.securityReadiness.mandatorySecretRedaction = $false
        (Test-WinCarePreferencesValid -Preferences $bad2).IsValid | Should -BeFalse
    }

    It 'Supports Favorites pinning, unpinning, reordering, and saved view presets' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('wc-fav-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $tmp -Force
        try {
            $pFile = Join-Path $tmp 'preferences.json'
            $p1 = Set-WinCareFavoriteToggle -FeatureId 'srum' -Operation Add -OverridePath $pFile
            $p1.favorites.pinnedFeatures | Should -Contain 'srum'

            $idxBefore = [array]::IndexOf($p1.favorites.pinnedFeatures, 'srum')
            $p2 = Set-WinCareFavoriteToggle -FeatureId 'srum' -Operation MoveUp -OverridePath $pFile
            [array]::IndexOf($p2.favorites.pinnedFeatures, 'srum') | Should -Be ($idxBefore - 1)

            $p3 = Save-WinCareViewPreset -Name 'High CPU Triage' -FeatureId 'resources' -FilterText 'chrome' -KindFilter 'Process' -OverridePath $pFile
            @($p3.favorites.presets | Where-Object Name -eq 'High CPU Triage').Count | Should -Be 1

            $p4 = Set-WinCareFavoriteToggle -FeatureId 'srum' -Operation Remove -OverridePath $pFile
            $p4.favorites.pinnedFeatures | Should -Not -Contain 'srum'
        }
        finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'WinCare WPF Design System & Presentation Logic (Theme.psm1 & DesktopLogic.psm1)' {
    It 'Generates complete Light and Dark theme palettes with accessible tokens' {
        $light = Get-WinCareThemeTokens -ThemePreference Light -FontSize Standard -Density Comfortable
        $dark = Get-WinCareThemeTokens -ThemePreference Dark -FontSize Large -Density Compact
        $light.ResolvedTheme | Should -Be 'Light'
        $dark.ResolvedTheme | Should -Be 'Dark'
        $dark.BaseFontSize | Should -Be 15
        $dark.RowHeight | Should -Be 24
        $light.WindowBg | Should -Not -Be $dark.WindowBg
    }

    It 'Provides specialized columns for every catalog feature, KPI cards, and human-readable structured evidence' {
        $cat = Get-WinCareCatalog
        foreach ($item in $cat.Items) {
            $cols = Get-WinCareColumnProfile -FeatureId $item.Id -ViewMode Structured
            $cols.Count | Should -BeGreaterOrEqual 4
            $headers = ($cols | ForEach-Object Header) -join '|'
            $headers | Should -Not -Be 'Kind|Name|Source|Status|Detail' -Because "Feature '$($item.Id)' must use a purpose-specific template"
        }
        $fallback = Get-WinCareColumnProfile -FeatureId 'diagnostics' -ViewMode Detailed
        (($fallback | ForEach-Object Header) -join '|') | Should -Be 'Kind|Name|Source|Status|Detail'

        $svcCols = Get-WinCareColumnProfile -FeatureId 'windows-services'
        $svcCols[1].Header | Should -Be 'Service Name'

        $histCols = Get-WinCareColumnProfile -FeatureId 'history-data'
        $histCols[1].Header | Should -Be 'Saved Run / Baseline'

        $sampleRow = [pscustomobject]@{
            Kind = 'Historical finding'; Name = 'High CPU'; Source = 'LSDR'; State = 'High'
            Detail = 'Sustained CPU usage'; IsHistorical = $true
            Raw = [pscustomobject]@{ ruleId = 'CPU.High'; observedAtUtc = '2026-12-01T10:00:00Z' }
        }
        $text = Format-WinCareStructuredEvidence -Row $sampleRow -TimeFormat UTC
        $text | Should -Match 'Historical Snapshot \(Read-Only\)'
        $text | Should -Match 'ruleId: CPU\.High'

        $cards = Get-WinCareDashboardSummaryCards -Rows @($sampleRow) -FeatureId 'history-data'
        $cards.Count | Should -Be 4
        $cards[3].Value | Should -Be 'Historical'
    }
}

Describe 'WinCare Handle-Bound Custody File Check (CustodyFile.psm1)' {
    It 'Opens a regular local NTFS file via handle-bound FileBasicInfo validation' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('wc-custody-' + [guid]::NewGuid().ToString('N') + '.tmp')
        [IO.File]::WriteAllText($tmp, 'disposable-test-content')
        try {
            $handle = Open-WinCareCustodyFile -Path $tmp
            try {
                $handle.IsInvalid | Should -BeFalse
                $id = [WinCare.CustodyFile]::GetIdentity($handle)
                $id | Should -Match '^[0-9a-f]{48}$'
            }
            finally { $handle.Dispose() }
        }
        finally {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'WinCare Service Target Validation & Action Lifecycle Safeguards' {
    It 'Rejects Mode:-prefixed service operations and enforces Desktop.psm1 without Mode: prefix' {
        Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'Integration\ManagementTargets.psm1') -Force -DisableNameChecking
        { Get-WinCareWindowsActionReview -Id 'WinCare.Service.Manage' -Target 'W32Time|Mode:Automatic' } | Should -Throw '*supported service operation*'
        $desktopSrc = [IO.File]::ReadAllText((Join-Path (Split-Path $PSScriptRoot -Parent) 'Integration\Desktop.psm1'))
        $desktopSrc | Should -Not -Match 'Mode:(?:Automatic|Manual|Disabled)'
    }
}
