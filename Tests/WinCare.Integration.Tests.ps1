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

    It 'Enforces truthful 10-state KPI cards and never claims Full or None detected before collection' {
        $notScanned = Get-WinCareDashboardSummaryCards -Rows @() -Response $null -FeatureId 'diagnostics'
        $notScanned[1].Value | Should -Be 'Not scanned'
        $notScanned[2].Value | Should -Be 'Not scanned'
        $notScanned[3].Value | Should -Be 'Not scanned'

        $collecting = Get-WinCareDashboardSummaryCards -Rows @() -Response $null -FeatureId 'diagnostics' -IsCollecting
        $collecting[3].Value | Should -Be 'Collecting'

        foreach ($badStatus in @('Failed','Unavailable','Unsupported','Cancelled','TimedOut')) {
            $resp = [pscustomobject]@{ status = $badStatus; elapsedMs = 42 }
            $c = Get-WinCareDashboardSummaryCards -Rows @() -Response $resp -FeatureId 'readiness'
            $c[1].Value | Should -Be 'Unavailable'
            $c[2].Value | Should -Be 'Unavailable'
            $expectedLabel = if ($badStatus -eq 'TimedOut') { 'Timed out' } else { $badStatus }
            $c[3].Value | Should -Be $expectedLabel
        }

        $emptyOk = Get-WinCareDashboardSummaryCards -Rows @() -Response ([pscustomobject]@{ status = 'Completed'; elapsedMs = 15 }) -FeatureId 'system'
        $emptyOk[1].Value | Should -Be 'No records'
        $emptyOk[2].Value | Should -Not -Be 'Full'
    }

    It 'Extracts real-evidence visual metrics only when measurements exist and maps findings to investigation views' {
        @(Get-WinCareOverviewMetrics -FeatureId 'system' -Rows @()).Count | Should -Be 0

        $sysRows = @(
            [pscustomobject]@{ Kind = 'System'; Name = 'Windows 11'; Raw = [pscustomobject]@{ TotalMemoryKiB = 16777216; FreeMemoryKiB = 4194304 } }
            [pscustomobject]@{ Kind = 'Volume'; Name = 'C:'; Raw = [pscustomobject]@{ Bytes = 500000000000; FreeBytes = 100000000000 } }
        )
        $meters = @(Get-WinCareOverviewMetrics -FeatureId 'system' -Rows $sysRows)
        $meters.Count | Should -Be 2
        $meters[0].Percent | Should -Be 75
        $meters[1].Percent | Should -Be 80

        $findingRow = [pscustomobject]@{
            Kind = 'Finding'; Name = 'High CPU'; Source = 'LSDR'; State = 'High'; Detail = 'CPU saturated'
            Raw = [pscustomobject]@{ ruleId = 'CPU.Total.High'; category = 'CPU'; confidence = 'Suspected'; possibleCauses = @('Runaway process'); recommendation = 'Inspect top processes' }
        }
        $target = Get-WinCareFindingInvestigationTarget -Row $findingRow
        $target.FeatureId | Should -Be 'resources'

        $evText = Format-WinCareStructuredEvidence -Row $findingRow -TimeFormat UTC
        $evText | Should -Match 'Possible Causes \(Hypotheses\)'
        $evText | Should -Match 'Recommended Direction'

        $svcBanner = Get-WinCareFeatureGuidanceBanner -FeatureId 'windows-services' -IsElevated $false
        $svcBanner.Kind | Should -Be 'Warn'

        $filtered = @(Filter-WinCareRows -Rows $sysRows -Kind 'Volume' -Query 'C:' -MaxRows 50)
        $filtered.Count | Should -Be 1
        $filtered[0].Name | Should -Be 'C:'

        # StrictMode safety: missing properties & non-string fields must never throw
        $sparseRows = @(
            [pscustomobject]@{ Kind = 'Metric'; Name = 12345 }
        )
        @(Filter-WinCareRows -Rows $sparseRows -Kind 'All kinds' -Query '123' -MaxRows 50).Count | Should -Be 1

        # Failed scan must never emit a green Ok findings breakdown meter
        $failedResp = [pscustomobject]@{ status = 'Failed'; elapsedMs = 20 }
        @(Get-WinCareOverviewMetrics -FeatureId 'diagnostics' -Rows $sysRows -Response $failedResp).Count | Should -Be 0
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

Describe 'WinCare Unified Feature Catalog & Fail-Closed Validation (Features.psd1 + Requests.psm1)' {
    It 'Validates production catalog with 43 features and 7 registered presentation families' {
        $cat = Get-WinCareCatalog
        $res = Test-WinCareCatalog -Catalog $cat
        $res.IsValid | Should -BeTrue
        $res.Errors.Count | Should -Be 0
        $res.FeatureCount | Should -Be 43
        $res.FamilyCount | Should -Be 7
    }

    It 'Rejects duplicate IDs, unknown families, unregistered components/actions, unsupported routes, and read-only safety violations' {
        $base = Get-WinCareCatalog

        # 1. Duplicate ID
        $dup = $base.Clone()
        $dup.Items = @($base.Items[0], $base.Items[0])
        $rDup = Test-WinCareCatalog -Catalog $dup
        $rDup.IsValid | Should -BeFalse
        ($rDup.Errors -join '; ') | Should -Match 'Duplicate feature identifier'

        # 2. Unregistered presentation family
        $badFam = $base.Clone()
        $badItem = $base.Items[0].Clone(); $badItem.Id = 'test-bad-fam'; $badItem.Family = 'UnregisteredFamily'
        $badFam.Items = @($badItem)
        $rFam = Test-WinCareCatalog -Catalog $badFam
        $rFam.IsValid | Should -BeFalse
        ($rFam.Errors -join '; ') | Should -Match 'unregistered presentation family'

        # 3. Unregistered component & action & unsupported route
        $badRefs = $base.Clone()
        $bi2 = $base.Items[0].Clone()
        $bi2.Id = 'test-bad-refs'; $bi2.Route = 'UnknownRoute'; $bi2.Components = @('FakeWidget'); $bi2.Actions = @('FakeAction')
        $badRefs.Items = @($bi2)
        $rRefs = Test-WinCareCatalog -Catalog $badRefs
        $rRefs.IsValid | Should -BeFalse
        ($rRefs.Errors -join '; ') | Should -Match 'unsupported route'
        ($rRefs.Errors -join '; ') | Should -Match 'unregistered component'
        ($rRefs.Errors -join '; ') | Should -Match 'unregistered action'

        # 4. Read-only feature attempting to bind ActionApply/ActionPreview or mutation preview/approval actions (incl. lowercase bypass)
        $badSafety = $base.Clone()
        $bi3 = $base.Items[0].Clone()
        $bi3.Id = 'test-ro-escalation'; $bi3.SafetyClass = 'ReadOnly'; $bi3.Route = 'ActionApply'; $bi3.Actions = @('Collect','PrepareApproval','PreviewAction')
        $badSafety.Items = @($bi3)
        $rSafe = Test-WinCareCatalog -Catalog $badSafety
        $rSafe.IsValid | Should -BeFalse
        ($rSafe.Errors -join '; ') | Should -Match "cannot bind to 'ActionApply' route"
        ($rSafe.Errors -join '; ') | Should -Match "cannot register action 'PrepareApproval'"
        ($rSafe.Errors -join '; ') | Should -Match "cannot register action 'PreviewAction'"

        # 5. Uppercase ID, ReadOnly on ActionPreview, PreviewOnly on ActionApply, missing Settings
        $badCase = $base.Clone()
        $badCase.Remove('Settings')
        $bi4 = $base.Items[0].Clone(); $bi4.Id = 'Bad-Case-Id'
        $bi5 = $base.Items[0].Clone(); $bi5.Id = 'ro-preview'; $bi5.SafetyClass = 'ReadOnly'; $bi5.Route = 'ActionPreview'
        $bi6 = $base.Items[0].Clone(); $bi6.Id = 'prev-apply'; $bi6.SafetyClass = 'PreviewOnly'; $bi6.Route = 'ActionApply'
        $badCase.Items = @($bi4, $bi5, $bi6)
        $rCase = Test-WinCareCatalog -Catalog $badCase
        $rCase.IsValid | Should -BeFalse
        ($rCase.Errors -join '; ') | Should -Match 'Settings hashtable is missing'
        ($rCase.Errors -join '; ') | Should -Match "Invalid feature identifier: 'Bad-Case-Id'"
        ($rCase.Errors -join '; ') | Should -Match "cannot bind to 'ActionPreview' route"
        ($rCase.Errors -join '; ') | Should -Match 'PreviewOnly feature ''prev-apply'' cannot bind to ActionApply'
    }
}

Describe 'WinCare Isolated Feature Extension Protocol (Temporary Catalog, Never Shipped)' {
    It 'Registers, validates, composes, and executes an isolated sample extension without shipping it in production' {
        $prodCat = Get-WinCareCatalog
        @($prodCat.Items | Where-Object Id -ceq 'sample-uptime-check').Count | Should -Be 0

        $tmpDir = Join-Path ([IO.Path]::GetTempPath()) ('wc-ext-proto-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $tmpDir -Force
        try {
            $srcPsd1 = [IO.File]::ReadAllText((Join-Path $script:desktopDir 'Features.psd1'), [Text.Encoding]::UTF8)
            $sampleEntry = @"
        @{
            Id='sample-uptime-check'; Name='Sample Uptime Check'; Group='Health & Diagnostics'; Family='TelemetryMonitor'; Route='System'; Input='None'; Seconds=30
            PrimaryActionLabel='Collect'; SafetyClass='ReadOnly'; SupportsExport=`$true; SupportsHistory=`$false; ColumnTemplate='ResourceTelemetry'
            Components=@('SummaryCards','VisualMeters','ContextBanner','FilterToolbar','ResultsGrid','EvidenceInspector','ExportPanel')
            Actions=@('Collect','Export')
            Description='Isolated extension example reusing TelemetryMonitor and System route without modifying Desktop.psm1.'
        }
"@
            $marker = '    Settings = @{'
            $idx = $srcPsd1.IndexOf($marker)
            $idx | Should -BeGreaterThan 0
            $insertPos = $srcPsd1.LastIndexOf('    )', $idx)
            $insertPos | Should -BeGreaterThan 0
            $extPsd1 = $srcPsd1.Substring(0, $insertPos) + $sampleEntry + "`r`n" + $srcPsd1.Substring($insertPos)
            $tmpCatalogPath = Join-Path $tmpDir 'Features.Extension.psd1'
            [IO.File]::WriteAllText($tmpCatalogPath, $extPsd1, [Text.Encoding]::UTF8)

            # 1. Fail-closed catalog load & validation
            $extCat = Get-WinCareCatalog -CatalogPath $tmpCatalogPath
            $extCat.Items.Count | Should -Be ($prodCat.Items.Count + 1)
            $extFeat = $extCat.Items | Where-Object Id -ceq 'sample-uptime-check' | Select-Object -First 1
            $extFeat | Should -Not -BeNullOrEmpty

            # 2. Automatic navigation grouping, workspace layout composition, and column specialization
            Get-WinCareNavigationGroupName -FeatureId $extFeat.Id -Feature $extFeat | Should -Be 'Health & Diagnostics'
            $layout = Resolve-WinCareWorkspaceLayout -Feature $extFeat -Catalog $extCat -IsElevated $false
            $layout.Family | Should -Be 'TelemetryMonitor'
            $layout.IsReadOnly | Should -BeTrue
            $layout.ShowVisualMeters | Should -BeTrue
            $layout.ShowExportPanel | Should -BeTrue
            $layout.InspectorTabs | Should -Contain 'Provenance'

            $cols = Get-WinCareColumnProfile -FeatureId $extFeat.Id -ViewMode Structured -Feature $extFeat
            $cols[0].Header | Should -Be 'Telemetry Bucket'

            # 3. Actual read-only execution reusing the System provider + adaptive evidence inspection
            $sysRaw = Get-WinCareSystem
            $sysPacket = [pscustomobject]@{ provider = 'WinCare'; records = $sysRaw.records; coverage = $sysRaw.coverage }
            $sysPacket.records.Count | Should -BeGreaterThan 0
            $rows = @(ConvertTo-WinCareRows -Response ([pscustomobject]@{ feature = $extFeat.Id; status = 'Completed'; elapsedMs = 25; result = $sysPacket }))
            $rows.Count | Should -BeGreaterThan 0
            $summary = Format-WinCareStructuredEvidence -Row $rows[0] -TimeFormat UTC
            $summary | Should -Match 'Live Observation'
            $prov = Format-WinCareEvidenceProvenance -Row $rows[0] -Feature $extFeat -TimeFormat UTC
            $prov | Should -Match 'Catalog Feature: sample-uptime-check'
            $prov | Should -Match 'Safety Boundary: ReadOnly'
        }
        finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'WinCare Workspace Composer, Adaptive Evidence Inspector & Context Envelope (DesktopLogic.psm1)' {
    It 'Composes declarative workspace layouts across all 7 presentation families and formats Provenance & Coverage' {
        $cat = Get-WinCareCatalog
        $dashFeat = $cat.Items | Where-Object Id -ceq 'dashboard' | Select-Object -First 1
        $dashLayout = Resolve-WinCareWorkspaceLayout -Feature $dashFeat -Catalog $cat
        $dashLayout.ShowDashboardQuickBar | Should -BeTrue
        $dashLayout.ShowSettingsPanel | Should -BeFalse
        $dashLayout.PrimaryActionLabel | Should -Be 'Refresh overview'

        $setFeat = $cat.Items | Where-Object Id -ceq 'settings' | Select-Object -First 1
        $setLayout = Resolve-WinCareWorkspaceLayout -Feature $setFeat -Catalog $cat
        $setLayout.ShowSettingsPanel | Should -BeTrue
        $setLayout.SupportsExport | Should -BeFalse

        $histFeat = $cat.Items | Where-Object Id -ceq 'history-data' | Select-Object -First 1
        $histLayout = Resolve-WinCareWorkspaceLayout -Feature $histFeat -Catalog $cat
        $histLayout.ShowHistoryBar | Should -BeTrue

        $svcFeat = $cat.Items | Where-Object Id -ceq 'windows-services' | Select-Object -First 1
        $svcLayout = Resolve-WinCareWorkspaceLayout -Feature $svcFeat -Catalog $cat -IsElevated $false
        $svcLayout.GuidanceBanner | Should -Not -BeNullOrEmpty
        $svcLayout.GuidanceBanner.Kind | Should -Be 'Warn'

        $histRow = [pscustomobject]@{
            Kind = 'Historical finding'; Name = 'High Disk Latency'; Source = 'LSDR'; State = 'Medium'
            Detail = 'Historical observation'; Id = 'f-101'; ObservedUtc = '2026-12-01T10:00:00Z'; IsHistorical = $true
            Raw = [pscustomobject]@{ ActionId = 'WinCare.Service.Manage'; ActionTarget = 'Spooler' }
        }
        $provText = Format-WinCareEvidenceProvenance -Row $histRow -Feature $histFeat -TimeFormat UTC
        $provText | Should -Match 'Historical Snapshot \(Read-Only'
        $provText | Should -Match 'Blocked on historical row'
        $provText | Should -Match '2026-12-01 10:00:00Z'
    }

    It 'Validates Context Envelopes fail-closed, flags stale/historical context, and rejects authorization fields' {
        $cat = Get-WinCareCatalog

        # 1. Valid live finding context + return state
        $ctx = New-WinCareNavigationContext -SourceFeatureId 'diagnostics' -TargetFeatureId 'windows-services' `
            -EntityType 'Service' -EntityId 'W32Time' -FilterHint 'W32Time' -ObservationRef 'SVC.Stopped' `
            -EvidenceRefs @('ev-1') -SourceLabel 'Health diagnostics' -ReturnState @{ FeatureId='diagnostics'; FilterText='SVC'; KindFilter='Finding' }
        $vOk = Test-WinCareNavigationContext -Context $ctx -Catalog $cat
        $vOk.IsValid | Should -BeTrue
        $vOk.ResolutionStatus | Should -Be 'Resolved'
        $vOk.IsStale | Should -BeFalse
        $vOk.IsHistorical | Should -BeFalse
        $vOk.SafeFilterHint | Should -Be 'W32Time'
        $ctx.returnState.FeatureId | Should -Be 'diagnostics'
        $ctx.returnState.FilterText | Should -Be 'SVC'

        # 2. Safe read-only port input hint
        $portCtx = New-WinCareNavigationContext -SourceFeatureId 'network' -TargetFeatureId 'port' -FilterHint '443'
        $vPort = Test-WinCareNavigationContext -Context $portCtx -Catalog $cat
        $vPort.IsValid | Should -BeTrue
        $vPort.SafeInputHint | Should -Be '443'

        # 3. Historical context flagged as read-only / requires fresh collection
        $histCtx = New-WinCareNavigationContext -SourceFeatureId 'history-data' -TargetFeatureId 'resources' -IsHistorical $true
        $vHist = Test-WinCareNavigationContext -Context $histCtx -Catalog $cat
        $vHist.IsValid | Should -BeTrue
        $vHist.ResolutionStatus | Should -Be 'Historical'
        $vHist.RequiresFreshCollection | Should -BeTrue

        # 4. Stale context (>15 min old)
        $oldUtc = [datetimeoffset]::UtcNow.AddMinutes(-30).ToString('o')
        $staleCtx = New-WinCareNavigationContext -SourceFeatureId 'diagnostics' -TargetFeatureId 'resources' -ObservedAtUtc $oldUtc
        $vStale = Test-WinCareNavigationContext -Context $staleCtx -Catalog $cat
        $vStale.IsValid | Should -BeTrue
        $vStale.ResolutionStatus | Should -Be 'Stale'
        $vStale.IsStale | Should -BeTrue
        $vStale.RequiresFreshCollection | Should -BeTrue

        # 5. Unregistered / automation-only target rejected as Unresolved
        $badTarget = New-WinCareNavigationContext -SourceFeatureId 'diagnostics' -TargetFeatureId 'report'
        $vUnres = Test-WinCareNavigationContext -Context $badTarget -Catalog $cat
        $vUnres.IsValid | Should -BeFalse
        $vUnres.ResolutionStatus | Should -Be 'Unresolved'

        # 6. Direct navigation to action-apply / Action-Apply / action-preview rejected fail-closed
        foreach ($badTgt in @('action-apply','Action-Apply','action-preview')) {
            $applyCtx = New-WinCareNavigationContext -SourceFeatureId 'diagnostics' -TargetFeatureId $badTgt
            $vApply = Test-WinCareNavigationContext -Context $applyCtx -Catalog $cat
            $vApply.IsValid | Should -BeFalse
            $vApply.ResolutionStatus | Should -Be 'RejectedSecurity'
        }

        # 7. Any authorization/execution field (top-level or nested inside returnState) rejected fail-closed
        foreach ($forbid in @('PlanId','ApprovalPhrase','ConfirmPlanId','ActionId','AutoExecute')) {
            $tampered = @{ sourceFeatureId = 'diagnostics'; targetFeatureId = 'windows-services'; $forbid = 'evil' }
            $vBad = Test-WinCareNavigationContext -Context $tampered -Catalog $cat
            $vBad.IsValid | Should -BeFalse
            $vBad.ResolutionStatus | Should -Be 'RejectedSecurity'
        }
        $nestedBad = @{ sourceFeatureId = 'diagnostics'; targetFeatureId = 'resources'; returnState = @{ FeatureId = 'diagnostics'; PlanId = 'evil' } }
        (Test-WinCareNavigationContext -Context $nestedBad -Catalog $cat).ResolutionStatus | Should -Be 'RejectedSecurity'

        $badRetTarget = @{ sourceFeatureId = 'diagnostics'; targetFeatureId = 'resources'; returnState = @{ FeatureId = 'action-apply' } }
        (Test-WinCareNavigationContext -Context $badRetTarget -Catalog $cat).ResolutionStatus | Should -Be 'RejectedSecurity'

        # 8. Historical source features ('run', 'compare-runs', 'open-snapshot') ALWAYS force Historical context & rows
        $runCtx = New-WinCareNavigationContext -SourceFeatureId 'run' -TargetFeatureId 'windows-services' -IsHistorical $false
        $vRun = Test-WinCareNavigationContext -Context $runCtx -Catalog $cat
        $vRun.IsValid | Should -BeTrue
        $vRun.ResolutionStatus | Should -Be 'Historical'
        $vRun.IsHistorical | Should -BeTrue
        $vRun.RequiresFreshCollection | Should -BeTrue

        $runResp = [pscustomobject]@{
            feature = 'run'; status = 'Completed'; elapsedMs = 10
            result = [pscustomobject]@{ provider = 'LSDR'; coverage = @(); records = @([pscustomobject]@{ Kind = 'Finding'; Name = 'Saved Finding'; State = 'High'; Detail = 'Old' }) }
        }
        $runRows = @(ConvertTo-WinCareRows -Response $runResp)
        $runRows[0].IsHistorical | Should -BeTrue

        # 9. Far-future observedAtUtc treated as Stale
        $futCtx = New-WinCareNavigationContext -SourceFeatureId 'diagnostics' -TargetFeatureId 'resources' -ObservedAtUtc '2099-01-01T00:00:00Z'
        $vFut = Test-WinCareNavigationContext -Context $futCtx -Catalog $cat
        $vFut.IsValid | Should -BeTrue
        $vFut.IsStale | Should -BeTrue
        $vFut.ResolutionStatus | Should -Be 'Stale'
    }
}

Describe 'WinCare Per-Feature Verification Matrix Coverage (All 43 Features)' {
    It 'Verifies catalog, layout composer, column profile, group, and CLI discovery across all 43 features' {
        $cat = Get-WinCareCatalog
        $cat.Items.Count | Should -Be 43

        $cliJson = & (Join-Path $script:wcRoot 'WinCare.ps1') -ListFeatures
        $cliObj = $cliJson | ConvertFrom-Json
        $cliIds = @($cliObj.Items | ForEach-Object { $_.Id })
        $cliIds.Count | Should -Be 43

        foreach ($item in $cat.Items) {
            $cliIds | Should -Contain $item.Id
            $grp = Get-WinCareNavigationGroupName -FeatureId $item.Id -Feature $item
            $grp | Should -Not -BeNullOrEmpty

            $layout = Resolve-WinCareWorkspaceLayout -Feature $item -Catalog $cat -IsElevated $false
            $layout.FeatureId | Should -Be $item.Id
            $layout.Family | Should -Be $item.Family
            $layout.Components.Count | Should -BeGreaterThan 0
            $layout.Actions.Count | Should -BeGreaterThan 0
            $layout.InspectorTabs | Should -Contain 'Summary'
            $layout.InspectorTabs | Should -Contain 'Provenance'
            $layout.InspectorTabs | Should -Contain 'RawJson'

            $cols = Get-WinCareColumnProfile -FeatureId $item.Id -ViewMode Structured -Feature $item
            $cols.Count | Should -BeGreaterOrEqual 4
        }

        $baselineJsonPath = Join-Path (Join-Path $script:wcRoot 'Docs') 'Feature-Inventory-Baseline.json'
        if (Test-Path -LiteralPath $baselineJsonPath -PathType Leaf) {
            $baseline = Get-Content -LiteralPath $baselineJsonPath -Raw | ConvertFrom-Json
            $baseline.baselineFeatureCount | Should -Be 43
            $baseline.currentFeatureCount | Should -Be 43
            @($baseline.missingFeatures).Count | Should -Be 0
        }
    }
}

Describe 'WinCare Signed Dual-Manifest Session-Reuse Security Regression (Engine.psm1)' {
    It 'Stamps PACKAGE-MANIFEST.json alongside SIGNED-MANIFEST.json and rejects tamper or delete-and-drop swaps' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('wc-signed-dual-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path (Join-Path $tmp 'Tools') -Force
        $null = New-Item -ItemType Directory -Path (Join-Path $tmp 'Core') -Force
        try {
            $verifierPath = Join-Path (Join-Path $tmp 'Tools') 'Test-WindowsInspectorPackage.ps1'
            $corePath = Join-Path (Join-Path $tmp 'Core') 'Demo.psm1'
            $pkgManifest = Join-Path $tmp 'PACKAGE-MANIFEST.json'
            $signedManifest = Join-Path $tmp 'SIGNED-MANIFEST.json'

            [IO.File]::WriteAllText($verifierPath, '# verifier stub', [Text.Encoding]::UTF8)
            [IO.File]::WriteAllText($corePath, 'function Get-Demo { 1 }', [Text.Encoding]::UTF8)
            [IO.File]::WriteAllText($pkgManifest, '{"profile":"Standard","files":[]}', [Text.Encoding]::UTF8)
            [IO.File]::WriteAllText($signedManifest, '{"profile":"Signed","files":["Tools/Test-WindowsInspectorPackage.ps1","Core/Demo.psm1"]}', [Text.Encoding]::UTF8)

            InModuleScope Engine -Parameters @{
                RootPath       = $tmp
                VerifierPath   = $verifierPath
                PkgManifest    = $pkgManifest
                SignedManifest = $signedManifest
            } {
                $files = @(
                    [pscustomobject]@{ path = 'Tools/Test-WindowsInspectorPackage.ps1' }
                    [pscustomobject]@{ path = 'Core/Demo.psm1' }
                )
                $inv = Get-WinCareDirectoryInventoryStrict -Root $RootPath
                $stampInfo = Get-WinCarePackageFileStamps -Root $RootPath -Files $files -ManifestPath $SignedManifest -Inventory $inv
                $stampInfo.Stamps.ContainsKey('PACKAGE-MANIFEST.json') | Should -BeTrue
                $stampInfo.ExpectedPaths.Count | Should -Be 4

                $hasher = New-WinCareSha256
                try {
                    $pin = [pscustomobject]@{
                        ManifestHash = Get-WinCareFastSha256Hex -Path $SignedManifest -Hasher $hasher
                        VerifierHash = Get-WinCareFastSha256Hex -Path $VerifierPath -Hasher $hasher
                    }
                }
                finally { $hasher.Dispose() }

                $cached = [pscustomobject]@{ Stamps = $stampInfo.Stamps; ExpectedPaths = $stampInfo.ExpectedPaths }
                Test-WinCareSessionProofReusable -Cached $cached -Root $RootPath -Manifest $SignedManifest -Verifier $VerifierPath -Pin $pin | Should -BeTrue

                # Attack 1: Mutate PACKAGE-MANIFEST.json while SIGNED-MANIFEST.json is untouched
                $origPkg = [IO.File]::ReadAllBytes($PkgManifest)
                [IO.File]::WriteAllText($PkgManifest, '{"profile":"Tampered"}', [Text.Encoding]::UTF8)
                Test-WinCareSessionProofReusable -Cached $cached -Root $RootPath -Manifest $SignedManifest -Verifier $VerifierPath -Pin $pin | Should -BeFalse
                [IO.File]::WriteAllBytes($PkgManifest, $origPkg)
                Test-WinCareSessionProofReusable -Cached $cached -Root $RootPath -Manifest $SignedManifest -Verifier $VerifierPath -Pin $pin | Should -BeTrue

                # Attack 2: Delete PACKAGE-MANIFEST.json and drop Core\Injected.ps1 (constant file count = 4)
                Remove-Item -LiteralPath $PkgManifest -Force
                $injected = Join-Path (Join-Path $RootPath 'Core') 'Injected.ps1'
                [IO.File]::WriteAllText($injected, 'Write-Output "injected"', [Text.Encoding]::UTF8)
                Test-WinCareSessionProofReusable -Cached $cached -Root $RootPath -Manifest $SignedManifest -Verifier $VerifierPath -Pin $pin | Should -BeFalse
            }
        }
        finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
