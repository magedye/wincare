#requires -Version 5.1
<#
.SYNOPSIS
    Safety tests - verifies legacy quarantine and prohibited command enforcement
    across all production entry points, Core modules, diagnostic modules, and remediations.
#>
BeforeAll {
    $rootPath = Join-Path $PSScriptRoot '..\..'
    $corePath = Join-Path $rootPath 'Core'
    Import-Module (Join-Path $corePath 'ModuleRegistry.psm1') -Force
    Import-Module (Join-Path $corePath 'Security.psm1') -Force
}

Describe 'Safety: Legacy Quarantine' {
    It 'Legacy directory exists with quarantine manifest' {
        $manifestPath = Join-Path $rootPath 'Legacy\Incoming\2026-07-24\Aggregate\quarantine-manifest.json'
        Test-Path -LiteralPath $manifestPath | Should -BeTrue
    }

    It 'Quarantine manifest contains correct SHA-256 hashes' {
        $manifestPath = Join-Path $rootPath 'Legacy\Incoming\2026-07-24\Aggregate\quarantine-manifest.json'
        $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json

        $manifest.files[0].sha256 | Should -Be '67833a5498fdaea62ce563225b8c6d8800587200ce2d1c7a45d20a10f5273267'
        $manifest.files[1].sha256 | Should -Be 'afd0a716a3e1baff8c3214c1d6adb5c705dbe95a6608bde0f90ab5132799556b'
    }

    It 'Legacy scripts exist byte-for-byte with verified hashes' {
        $diagScript = Join-Path $rootPath 'Legacy\Incoming\2026-07-24\Aggregate\System-Diagnostics(1).ps1'
        $resScript = Join-Path $rootPath 'Legacy\Incoming\2026-07-24\Aggregate\SystemResourceDiagnostic_v6.ps1'

        (Get-FileHash -LiteralPath $diagScript -Algorithm SHA256).Hash.ToLower() | Should -Be '67833a5498fdaea62ce563225b8c6d8800587200ce2d1c7a45d20a10f5273267'
        (Get-FileHash -LiteralPath $resScript -Algorithm SHA256).Hash.ToLower() | Should -Be 'afd0a716a3e1baff8c3214c1d6adb5c705dbe95a6608bde0f90ab5132799556b'
    }

    It 'Module discovery rejects Legacy paths and does not false-match sibling Legacy2' {
        $legacyPath = Join-Path $rootPath 'Legacy\Incoming\2026-07-24\Aggregate'
        $siblingPath = Join-Path $rootPath 'Legacy2\NotLegacy'
        Test-LsdrLegacyPath -Path $legacyPath | Should -BeTrue
        Test-LsdrLegacyPath -Path $siblingPath | Should -BeFalse
    }

    It 'No production file references Legacy directory' {
        $prodFiles = @(Get-ChildItem -Path $corePath -Include '*.psm1', '*.ps1' -File -Recurse) +
            @(Get-ChildItem -Path (Join-Path $rootPath 'Modules') -Include '*.ps1' -File -Recurse) +
            @(Get-Item -LiteralPath (Join-Path $rootPath 'lsdr.ps1'), (Join-Path $rootPath 'Inspect-Windows.ps1'))
        foreach ($file in $prodFiles) {
            if ($file.Name -eq 'ModuleRegistry.psm1') { continue }
            $content = Get-Content -LiteralPath $file.FullName -Raw
            $content | Should -Not -Match 'Legacy[/\\]Incoming' -Because "$($file.FullName) must not reference Legacy/Incoming"
        }
    }
}

Describe 'Safety: Prohibited Commands' {
    It 'No Core module or static host contains prohibited commands' {
        $coreFiles = Get-ChildItem -Path $corePath -Include '*.psm1', '*.ps1' -File -Recurse
        foreach ($file in $coreFiles) {
            if ($file.Name -eq 'Security.psm1') { continue }
            $content = Get-Content -LiteralPath $file.FullName -Raw
            $result = Test-LsdrProhibitedCommand -Content $content
            $result.IsClean | Should -BeTrue -Because "$($file.Name) must not contain prohibited commands: $($result.Violations -join ', ')"
        }
    }

    It 'Production entry points (lsdr.ps1 and Inspect-Windows.ps1) contain no prohibited commands' {
        foreach ($entryName in @('lsdr.ps1', 'Inspect-Windows.ps1')) {
            $entryPoint = Join-Path $rootPath $entryName
            $content = Get-Content -LiteralPath $entryPoint -Raw
            $result = Test-LsdrProhibitedCommand -Content $content
            $result.IsClean | Should -BeTrue -Because "$entryName must not contain prohibited commands: $($result.Violations -join ', ')"
        }
    }

    It 'All diagnostic modules (including RuntimeInspector) contain no prohibited commands' {
        $diagScripts = Get-ChildItem -Path (Join-Path $rootPath 'Modules\Diagnostics') -Filter '*.ps1' -File -Recurse
        $diagScripts.Count | Should -BeGreaterOrEqual 12
        foreach ($file in $diagScripts) {
            $content = Get-Content -LiteralPath $file.FullName -Raw
            $result = Test-LsdrProhibitedCommand -Content $content
            $result.IsClean | Should -BeTrue -Because "$($file.FullName) must not contain prohibited commands: $($result.Violations -join ', ')"
        }
    }
}
