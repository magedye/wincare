#requires -Version 5.1
<#
.SYNOPSIS
    WinCare Integration Pester Unit, Contract, Security & Regression Suite.
    Tests WinCare's active Desktop/ modules without mutating owner system state.
    Runs cleanly from both a prepared source checkout (.wincare-dev) and an
    extracted packaged distribution (Engine/LSDR).
#>
BeforeAll {
    $script:wcRoot = Split-Path $PSScriptRoot -Parent
    $script:desktopDir = Join-Path $script:wcRoot 'Desktop'
    foreach ($m in @('Engine', 'Requests', 'Settings', 'Theme', 'DesktopLogic', 'History', 'CustodyFile', 'Providers')) {
        Import-Module (Join-Path $script:desktopDir "$m.psm1") -Force -DisableNameChecking
    }
    $script:expectedVersion = ([IO.File]::ReadAllText((Join-Path $script:wcRoot 'VERSION'), [Text.Encoding]::UTF8)).Trim()
}

Describe 'WinCare Versioning & Feature Catalog (VERSION + Requests.psm1)' {
    It 'Derives authoritative product version from VERSION and exposes the full feature catalog' {
        Get-WinCareProductVersion | Should -Be $script:expectedVersion
        $cat = Get-WinCareCatalog
        $cat.Version | Should -Be $script:expectedVersion
        $cat.Version | Should -Match '^\d+\.\d+\.\d+(?:-rc\.\d+)?$'
        $cat.Items.Count | Should -BeGreaterOrEqual 40
        @($cat.Items | Where-Object Id -eq 'dashboard').Count | Should -Be 1
        @($cat.Items | Where-Object Id -eq 'history').Count | Should -Be 1
        @($cat.Items | Where-Object Id -eq 'history-data').Count | Should -Be 1
        @($cat.Items | Where-Object Id -eq 'settings').Count | Should -Be 1
        @($cat.Items | Where-Object Id -eq 'favorites').Count | Should -Be 1
    }

    It 'Loads management catalog cleanly from Configuration/Features.json and Configuration/Apps.json' {
        $mgmt = Get-WinCareManagementCatalog
        $mgmt.records.Count | Should -BeGreaterThan 10
        $mgmt.coverage[0].Status | Should -Be 'Complete'
    }

    It 'Rejects unknown features cleanly' {
        { Start-WinCareRequest -Feature 'nonexistent-xyz' -EngineRoot 'C:\Windows' } | Should -Throw '*Unknown WinCare feature*'
    }
}

Describe 'WinCare Engine Integrity, Mode Binding & Safe Local Path Validation (Engine.psm1)' {
    It 'Exposes an explicit execution context and valid engine pin metadata' {
        $ctx = Get-WinCareExecutionContext
        $ctx.ExecutionMode | Should -BeIn @('SourceDevelopment', 'Packaged')
        $ctx.ProductVersion | Should -Be $script:expectedVersion

        $pin = Get-WinCareEnginePin
        $pin.ExecutionMode | Should -Be $ctx.ExecutionMode
        $pin.Manifest | Should -BeIn @('PACKAGE-MANIFEST.json', 'SIGNED-MANIFEST.json')
        $pin.ManifestHash | Should -Match '^[A-F0-9]{64}$'
        $pin.VerifierHash | Should -Match '^[A-F0-9]{64}$'
        $pin.ZipSha256 | Should -Match '^[A-F0-9]{64}$'
        $pin.SourceCommit | Should -Match '^[a-f0-9]{40}$'
    }

    It 'Rejects profile mismatch or unbuilt Signed requests fail-closed' {
        $ctx = Get-WinCareExecutionContext
        if ($ctx.ExecutionMode -eq 'SourceDevelopment') {
            { Get-WinCareEnginePin -DistributionProfile Signed } | Should -Throw '*Signed*'
        }
        else {
            $other = if ($ctx.DistributionProfile -eq 'Standard') { 'Signed' } else { 'Standard' }
            { Get-WinCareEnginePin -DistributionProfile $other } | Should -Throw '*profile mismatch*'
        }
    }

    It 'Rejects UNC and relative paths in Resolve-WinCareLocalPath' {
        { Resolve-WinCareLocalPath -Path '\\server\share\file.txt' } | Should -Throw '*absolute local path*'
        { Resolve-WinCareLocalPath -Path 'relative\path.txt' } | Should -Throw '*absolute local path*'
    }

    It 'Rejects runtime .json, .psm1, and extra-file tampering under AllowSessionReuse with unchanged manifest' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('wc-eng-tamper-' + [guid]::NewGuid().ToString('N'))
        try {
            $activeEngine = Get-WinCareDefaultEngineRoot
            $pin = Get-WinCareEnginePin
            if (-not (Test-Path -LiteralPath (Join-Path $activeEngine $pin.Manifest) -PathType Leaf)) {
                throw "Verified LSDR engine not found at '$activeEngine'. Run .\Tools\Build-WinCare.ps1 -PrepareDev first."
            }
            $null = New-Item -ItemType Directory -Path $tmp -Force
            Get-ChildItem -LiteralPath $activeEngine | Copy-Item -Destination $tmp -Recurse -Force

            $proof = Confirm-WinCareEngine -EngineRoot $tmp -DistributionProfile $pin.Profile -AllowSessionReuse
            $proof.HashStatus | Should -Be 'Passed'

            # 1. Tamper with a runtime JSON manifest
            $cfgFile = Join-Path $tmp 'Modules\Remediations\ClearWindowsUpdateDownloadCache\module.json'
            $origCfg = [IO.File]::ReadAllBytes($cfgFile)
            [IO.File]::WriteAllText($cfgFile, ([IO.File]::ReadAllText($cfgFile) + "`r`n"))
            { Confirm-WinCareEngine -EngineRoot $tmp -DistributionProfile $pin.Profile -AllowSessionReuse } | Should -Throw '*integrity or profile verification failed*'
            [IO.File]::WriteAllBytes($cfgFile, $origCfg)

            # Re-verify clean state before next tamper vector
            $null = Confirm-WinCareEngine -EngineRoot $tmp -DistributionProfile $pin.Profile -AllowSessionReuse

            # 2. Tamper with a runtime .psm1 module
            $psmFile = Join-Path $tmp 'Core\Contracts.psm1'
            $origPsm = [IO.File]::ReadAllBytes($psmFile)
            [IO.File]::WriteAllText($psmFile, ([IO.File]::ReadAllText($psmFile) + "`r`n# tampered"))
            { Confirm-WinCareEngine -EngineRoot $tmp -DistributionProfile $pin.Profile -AllowSessionReuse } | Should -Throw '*integrity or profile verification failed*'
            [IO.File]::WriteAllBytes($psmFile, $origPsm)

            # Re-verify clean state before next tamper vector
            $null = Confirm-WinCareEngine -EngineRoot $tmp -DistributionProfile $pin.Profile -AllowSessionReuse

            # 3. Drop an unexpected extra script file inside the engine directory
            $extraFile = Join-Path $tmp 'Core\Injected.ps1'
            [IO.File]::WriteAllText($extraFile, 'Write-Output "injected"')
            { Confirm-WinCareEngine -EngineRoot $tmp -DistributionProfile $pin.Profile -AllowSessionReuse } | Should -Throw '*integrity or profile verification failed*'
            Remove-Item -LiteralPath $extraFile -Force

            # Re-verify clean state before delete-and-drop swap vector
            $null = Confirm-WinCareEngine -EngineRoot $tmp -DistributionProfile $pin.Profile -AllowSessionReuse

            # 4. Delete a non-executable packaged file (LICENSE) and drop an injected script (constant total file count)
            $licFile = Join-Path $tmp 'LICENSE'
            $origLic = [IO.File]::ReadAllBytes($licFile)
            Remove-Item -LiteralPath $licFile -Force
            [IO.File]::WriteAllText($extraFile, 'Write-Output "swap-injected"')
            { Confirm-WinCareEngine -EngineRoot $tmp -DistributionProfile $pin.Profile -AllowSessionReuse } | Should -Throw '*integrity or profile verification failed*'
            Remove-Item -LiteralPath $extraFile -Force
            [IO.File]::WriteAllBytes($licFile, $origLic)

            # 5. Tamper with the engine manifest itself (must fail pin check)
            $manifestFile = Join-Path $tmp $pin.Manifest
            [IO.File]::WriteAllText($manifestFile, ([IO.File]::ReadAllText($manifestFile) + ' '))
            { Confirm-WinCareEngine -EngineRoot $tmp -DistributionProfile $pin.Profile } | Should -Throw '*Pinned LSDR package metadata does not match*'
        }
        finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Rejects an empty or arbitrary unpinned engine directory fail-closed' {
        $emptyDir = Join-Path ([IO.Path]::GetTempPath()) ('wc-eng-empty-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $emptyDir -Force
        try {
            { Confirm-WinCareEngine -EngineRoot $emptyDir } | Should -Throw '*LSDR package manifest or verifier is missing*'
        }
        finally {
            Remove-Item -LiteralPath $emptyDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Executes a real Inspector Readiness query and preserves array-typed contract fields' {
        $activeEngine = Get-WinCareDefaultEngineRoot
        $packet = Invoke-WinCareInspector -EngineRoot $activeEngine -Arguments @{ Mode = 'Readiness' } -AllowSessionReuse
        $packet.contractVersion | Should -Be '1.0'
        $packet.extensions.inspector.view | Should -Be 'Readiness'
        $packet.findings -is [array] | Should -BeTrue
        $packet.errors -is [array] | Should -BeTrue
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
        Import-Module (Join-Path $script:desktopDir 'ManagementTargets.psm1') -Force -DisableNameChecking
        { Get-WinCareWindowsActionReview -Id 'WinCare.Service.Manage' -Target 'W32Time|Mode:Automatic' } | Should -Throw '*supported service operation*'
        $desktopSrc = [IO.File]::ReadAllText((Join-Path $script:desktopDir 'Desktop.psm1'))
        $desktopSrc | Should -Not -Match 'Mode:(?:Automatic|Manual|Disabled)'
    }
}
