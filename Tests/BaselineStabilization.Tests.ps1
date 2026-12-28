#requires -Version 5.1
<#
.SYNOPSIS
    Regression guards for WINCARE-V2-BASELINE-STABILIZATION-001.
.DESCRIPTION
    Verifies APNI decommissioning, repository/test hygiene, explicit package
    allowlisting, active-test manifest reconciliation, and document claims.
#>
BeforeAll {
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
    $script:activeManifestPath = Join-Path $PSScriptRoot 'ActiveTestManifest.json'
    $script:packageManifestPath = Join-Path $script:repoRoot 'Packaging\PackageManifest.json'
    $script:ciPath = Join-Path $script:repoRoot '.github\workflows\ci.yml'
    $script:activeApniScanRoots = @(
        (Join-Path $script:repoRoot 'Desktop'),
        (Join-Path $script:repoRoot 'Engine\LSDR\Core'),
        (Join-Path $script:repoRoot 'Engine\LSDR\Modules'),
        (Join-Path $script:repoRoot 'Engine\LSDR\Tools'),
        (Join-Path $script:repoRoot 'Engine\LSDR\Tests'),
        (Join-Path $script:repoRoot 'Engine\LSDR\Profiles'),
        (Join-Path $script:repoRoot 'Engine\LSDR\Rules'),
        (Join-Path $script:repoRoot 'Engine\LSDR\Schemas'),
        (Join-Path $script:repoRoot 'Tools'),
        (Join-Path $script:repoRoot 'Tests'),
        (Join-Path $script:repoRoot 'Configuration'),
        (Join-Path $script:repoRoot 'WinCare.ps1'),
        (Join-Path $script:repoRoot 'Engine\LSDR\Inspect-Windows.ps1'),
        (Join-Path $script:repoRoot 'Engine\LSDR\lsdr.ps1')
    )
}

Describe 'APNI decommissioning' {
    It 'removes retired APNI runtime modules from active engine core' {
        @(Get-ChildItem -LiteralPath (Join-Path $script:repoRoot 'Engine\LSDR\Core') -Filter 'Apni*.psm1' -File -ErrorAction SilentlyContinue).Count | Should -Be 0
    }

    It 'preserves historical APNI evidence only in the excluded Legacy archive' {
        Test-Path -LiteralPath (Join-Path $script:repoRoot 'Legacy\APNI\Docs\APNI-Foundation-Spec.md') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:repoRoot 'Legacy\APNI\Docs\Qualification\APNI-Foundation-Partial.md') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:repoRoot 'Legacy\APNI\Tests\Inspector\Test-ApniAccounting.ps1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:repoRoot 'Legacy\APNI\Tools\Test-ApniEtwMeasurement.ps1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:repoRoot 'Legacy\APNI\Tasks\apni-plan.md') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:repoRoot 'tasks\apni-plan.md') | Should -BeFalse
    }

    It 'contains no APNI references in active runtime, tooling, or active tests' {
        $ignoredNames = @('BaselineStabilization.Tests.ps1', 'ActiveTestManifest.json')
        $extensions = @('.ps1', '.psm1', '.psd1', '.json', '.xaml', '.yml', '.yaml')
        $violations = [System.Collections.Generic.List[string]]::new()
        foreach ($root in $script:activeApniScanRoots) {
            if (-not (Test-Path -LiteralPath $root)) { continue }
            $items = if ((Get-Item -LiteralPath $root).PSIsContainer) {
                @(Get-ChildItem -LiteralPath $root -Recurse -File | Where-Object { $_.Extension -in $extensions -and $_.Name -notin $ignoredNames })
            }
            else {
                @(Get-Item -LiteralPath $root)
            }
            foreach ($item in $items) {
                if ($item.FullName -match '\\Legacy\\') { continue }
                $lineNumber = 0
                foreach ($line in (Get-Content -LiteralPath $item.FullName)) {
                    $lineNumber++
                    if ($line -match '(?i)\bAPNI\b|Apni[A-Za-z]*') {
                        $violations.Add(($item.FullName.Substring($script:repoRoot.Length + 1) + ':' + $lineNumber))
                    }
                }
            }
        }
        $violations.ToArray() | Should -BeNullOrEmpty
    }

    It 'does not advertise the retired Apni inspector view or catalog route' {
        $inspectPath = Join-Path $script:repoRoot 'Engine\LSDR\Inspect-Windows.ps1'
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($inspectPath, [ref]$tokens, [ref]$parseErrors)
        $modeParam = $ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'Mode' } | Select-Object -First 1
        $modeParam | Should -Not -BeNullOrEmpty
        $validateSet = $modeParam.Attributes | Where-Object { $_.TypeName.Name -eq 'ValidateSet' } | Select-Object -First 1
        @($validateSet.Extent.Text) | Should -Not -Match "'Apni'"

        $catalog = Import-PowerShellDataFile -LiteralPath (Join-Path $script:repoRoot 'Desktop\Features.psd1')
        $catalog.SupportedRoutes | Should -Not -Contain 'Apni'
    }
}

Describe 'Repository and test hygiene' {
    It 'archives confirmed inactive Win11Debloat assets under Legacy' {
        foreach ($path in @('Scripts', 'Regfiles', 'Schemas', 'Tests\TestData')) {
            Test-Path -LiteralPath (Join-Path $script:repoRoot $path) | Should -BeFalse
        }
        Test-Path -LiteralPath (Join-Path $script:repoRoot 'Configuration\Languages') | Should -BeFalse
        foreach ($path in @('Scripts', 'Regfiles', 'Schemas', 'Configuration\Languages', 'Tests\TestData')) {
            Test-Path -LiteralPath (Join-Path $script:repoRoot ('Legacy\Retired-WinCare-Carried-Assets\' + $path)) | Should -BeTrue
        }
    }

    It 'keeps only active Pester tests at the root of Tests and lists them in the active manifest' {
        Test-Path -LiteralPath $script:activeManifestPath | Should -BeTrue
        $manifest = Get-Content -LiteralPath $script:activeManifestPath -Raw | ConvertFrom-Json
        $listed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($entry in @($manifest.pester)) {
            if ($entry.PSObject.Properties['path']) { $null = $listed.Add([string]$entry.path) }
            if ($entry.PSObject.Properties['paths']) { foreach ($p in @($entry.paths)) { $null = $listed.Add([string]$p) } }
        }
        foreach ($file in @(Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter '*.Tests.ps1')) {
            $rel = 'Tests/' + $file.Name
            $listed.Contains($rel) | Should -BeTrue -Because "$rel must be registered in ActiveTestManifest.json"
        }
        Test-Path -LiteralPath (Join-Path $script:repoRoot 'Legacy\Retired-WinCare-Carried-Assets\Tests\LanguageCatalogs.Tests.ps1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:repoRoot 'Legacy\Retired-WinCare-Carried-Assets\Tests\MainWindow-Localization.Tests.ps1') | Should -BeTrue
    }

    It 'lists every active test path and classifies fixture-gated or elevated harnesses' {
        $manifest = Get-Content -LiteralPath $script:activeManifestPath -Raw | ConvertFrom-Json
        foreach ($entry in @($manifest.pester)) {
            if ($entry.PSObject.Properties['path']) {
                Test-Path -LiteralPath (Join-Path $script:repoRoot $entry.path) | Should -BeTrue
            }
            if ($entry.PSObject.Properties['paths']) {
                foreach ($p in @($entry.paths)) { Test-Path -LiteralPath (Join-Path $script:repoRoot $p) | Should -BeTrue }
            }
        }
        foreach ($entry in @($manifest.inspectorSelfTests)) {
            Test-Path -LiteralPath (Join-Path $script:repoRoot $entry.path) | Should -BeTrue
        }
        $harnessIds = @($manifest.harnesses | ForEach-Object id)
        foreach ($required in @('desktop', 'preferences', 'history', 'history-interop', 'candidate', 'unified-desktop', 'management', 'remaining')) {
            $harnessIds | Should -Contain $required
        }
        foreach ($entry in @($manifest.harnesses)) {
            Test-Path -LiteralPath (Join-Path $script:repoRoot $entry.path) | Should -BeTrue
            if ($entry.id -in @('remaining', 'service-qualification')) {
                $entry.applicableToBaseline | Should -BeFalse
                [string]::IsNullOrWhiteSpace([string]$entry.reason) | Should -BeFalse
            }
        }
        foreach ($helper in @($manifest.helpers)) {
            Test-Path -LiteralPath (Join-Path $script:repoRoot $helper) | Should -BeTrue
        }
    }

    It 'inventories every active LSDR Pester test directory' {
        $manifest = Get-Content -LiteralPath $script:activeManifestPath -Raw | ConvertFrom-Json
        $listed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($entry in @($manifest.pester)) {
            if ($entry.PSObject.Properties['path']) { $null = $listed.Add(([string]$entry.path).Replace('\', '/')) }
            if ($entry.PSObject.Properties['paths']) { foreach ($p in @($entry.paths)) { $null = $listed.Add(([string]$p).Replace('\', '/')) } }
        }
        $lsdrTests = Join-Path $script:repoRoot 'Engine\LSDR\Tests'
        foreach ($dir in @(Get-ChildItem -LiteralPath $lsdrTests -Directory -Recurse)) {
            if (@(Get-ChildItem -LiteralPath $dir.FullName -File -Filter '*.Tests.ps1').Count -eq 0) { continue }
            $rel = $dir.FullName.Substring($script:repoRoot.Length + 1).Replace('\', '/')
            $listed.Contains($rel) | Should -BeTrue -Because "$rel contains active Pester tests and must be in ActiveTestManifest.json"
        }
    }

    It 'reconciles every CI-applicable active test with the workflow' {
        $ciLines = @(Get-Content -LiteralPath $script:ciPath | Where-Object { $_ -notmatch '^\s*#' })
        $manifest = Get-Content -LiteralPath $script:activeManifestPath -Raw | ConvertFrom-Json
        $entries = @($manifest.pester) + @($manifest.inspectorSelfTests) + @($manifest.harnesses)
        foreach ($entry in $entries) {
            if ($entry.PSObject.Properties['ci'] -and $entry.ci) {
                $marker = [string]$entry.ciMarker
                [string]::IsNullOrWhiteSpace($marker) | Should -BeFalse -Because "CI marker required for $($entry.id)"
                $hits = @($ciLines | Where-Object { $_ -like "*$marker*" }).Count
                $hits | Should -BeGreaterThan 0 -Because "$($entry.id) must be executed by CI"
                if ($entry.PSObject.Properties['stage'] -and $entry.stage -eq 'source-and-ps7') {
                    $hits | Should -BeGreaterThan 1 -Because "$($entry.id) must execute in both PS 5.1 and PS 7 jobs"
                }
            }
        }
    }
}

Describe 'Packaging integrity' {
    It 'uses an explicit allowlist package manifest that forbids legacy and retired assets' {
        Test-Path -LiteralPath $script:packageManifestPath | Should -BeTrue
        $manifest = Get-Content -LiteralPath $script:packageManifestPath -Raw | ConvertFrom-Json
        $manifest.schemaVersion | Should -Be '1.0'
        $manifest.sourceFiles | Should -Contain 'VERSION'
        $manifest.sourceFiles | Should -Contain 'Tools/Test-WinCarePackage.ps1'
        $manifest.sourceFiles | Should -Contain 'Docs/Qualification/CANDIDATE-STATUS.md'
        $manifest.sourceFiles | Should -Contain 'Packaging/PackageManifest.json'
        @($manifest.sourceFiles | Where-Object { $_ -match '^Docs/Qualification/WinCare-' }) | Should -BeNullOrEmpty
        $manifest.builtEngineRoot | Should -Be 'Engine/LSDR'
        @($manifest.forbiddenPathPrefixes).Count | Should -BeGreaterThan 0
        @($manifest.forbiddenPathRegexes).Count | Should -BeGreaterThan 0
        $manifest.forbiddenPathPrefixes | Should -Contain 'Legacy/'
        $manifest.forbiddenPathPrefixes | Should -Contain 'Docs/Qualification/WinCare-'
        $buildText = Get-Content -LiteralPath (Join-Path $script:repoRoot 'Tools\Build-WinCare.ps1') -Raw
        $buildText | Should -Match 'Packaging\\PackageManifest\.json'
        $buildText | Should -Not -Match 'Docs/Qualification/WinCare-\$productVersion\.md'
        $verifierText = Get-Content -LiteralPath (Join-Path $script:repoRoot 'Tools\Test-WinCarePackage.ps1') -Raw
        $verifierText | Should -Match 'Packaging/PackageManifest\.json'
    }

    It 'rejects forbidden legacy or nested APNI paths using the package manifest policy' {
        $packageRoot = Join-Path $TestDrive 'forbidden-package'
        $policyDir = Join-Path $packageRoot 'Packaging'
        $null = [IO.Directory]::CreateDirectory($policyDir)
        $policySource = Join-Path $script:repoRoot 'Packaging\PackageManifest.json'
        $policyFile = Join-Path $policyDir 'PackageManifest.json'
        Copy-Item -LiteralPath $policySource -Destination $policyFile
        $policyItem = Get-Item -LiteralPath $policyFile
        $manifest = [ordered]@{
            schemaVersion = '1.0'
            productVersion = '2.0.0-rc.4'
            profile = 'Standard'
            sourceCommit = ('0' * 40)
            engineRelease = '0.3.0'
            signerThumbprint = $null
            files = @(
                [ordered]@{ path = 'Packaging/PackageManifest.json'; sizeBytes = $policyItem.Length; sha256 = (Get-FileHash -LiteralPath $policyFile -Algorithm SHA256).Hash }
                [ordered]@{ path = 'Legacy/Forbidden.ps1'; sizeBytes = 0; sha256 = ('0' * 64) }
                [ordered]@{ path = 'Engine/LSDR/Core/Apni/NestedThing.psm1'; sizeBytes = 0; sha256 = ('0' * 64) }
            )
        }
        [IO.File]::WriteAllText((Join-Path $packageRoot 'WINCARE-MANIFEST.json'), ($manifest | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false))
        $verifier = Join-Path $script:repoRoot 'Tools\Test-WinCarePackage.ps1'
        { & $verifier -PackageRoot $packageRoot -ExpectedProfile Standard } | Should -Throw '*Forbidden package path*'
    }
}

Describe 'Documentation claims' {
    It 'does not claim unqualified Windows 10 support in product documentation' {
        $readme = Get-Content -LiteralPath (Join-Path $script:repoRoot 'README.md') -Raw
        $readme | Should -Not -Match 'Windows 10 and Windows 11'
        $readme | Should -Match '(?i)Windows 10[^\r\n]*not yet qualified'
        $engineReadme = Get-Content -LiteralPath (Join-Path $script:repoRoot 'Engine\LSDR\README.md') -Raw
        $engineReadme | Should -Not -Match 'Windows 10 22H2 \(build 19045 or later\) or Windows 11'
        $engineReadme | Should -Match '(?i)Windows 10[^\r\n]*not yet qualified'
    }

    It 'documents the trust boundary between package integrity and publisher authenticity' {
        $security = Get-Content -LiteralPath (Join-Path $script:repoRoot '.github\SECURITY.md') -Raw
        $security | Should -Match '(?i)publisher authenticity'
        $statusPath = Join-Path $script:repoRoot 'Docs\Qualification\CANDIDATE-STATUS.md'
        Test-Path -LiteralPath $statusPath | Should -BeTrue
        (Get-Content -LiteralPath $statusPath -Raw) | Should -Match '(?i)not.*operationally qualified'
    }
}
