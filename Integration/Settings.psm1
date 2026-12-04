#requires -Version 5.1
<#
.SYNOPSIS
    WinCare Settings, Preferences, Favorites, and Saved View Presets architecture.
.DESCRIPTION
    Provides a validated, versioned per-user preference store with atomic persistence,
    schema migration, import/export, section reset, restore defaults, Favorites ordering,
    and saved display/query presets. Strictly isolated from trusted policies, feature
    definitions, credentials, and action approvals.
#>
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking -ErrorAction Stop

$script:PreferencesSchemaVersion = 1

function Get-WinCareDefaultPreferences {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    $defaultReports = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'WinCare\Reports'
    $defaultBackups = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'WinCare\Backups'
    $defaultDb = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'LSDR\History\lsdr-history.db'

    return [PSCustomObject]@{
        schemaVersion = $script:PreferencesSchemaVersion
        general = [PSCustomObject]@{
            startupPage         = 'dashboard'
            rememberLastPage    = $true
            lastOpenedPage      = 'dashboard'
            timeFormat          = 'Local' # Local | UTC
            confirmWindowClose  = $false
        }
        appearance = [PSCustomObject]@{
            theme               = 'System' # Light | Dark | System
            fontSize            = 'Standard' # Small | Standard | Large
            density             = 'Comfortable' # Compact | Comfortable | Spacious
            accentLabelStyle    = 'IconAndText'
        }
        navigation = [PSCustomObject]@{
            sidebarWidth        = 248
            collapsedGroups     = @()
            showFeatureSearch   = $true
            showFavoritesAtTop  = $true
        }
        output = [PSCustomObject]@{
            defaultViewMode     = 'Structured' # Structured | Compact | Detailed
            showEvidencePanel   = $true
            evidencePanelHeight = 180
            evidenceDefaultTab  = 'Structured' # Structured | RawJson
            maxDisplayRows      = 500
        }
        diagnostics = [PSCustomObject]@{
            defaultHealthProfile   = 'Quick' # Quick | Standard | Full
            defaultDiscoveryProfile = 'Quick'
            defaultResourceSeconds = 5
            defaultHistoryWindow   = 'Last30Minutes'
            defaultWatchSeconds    = 10
        }
        reports = [PSCustomObject]@{
            defaultExportFormat    = 'Html' # Html | Json | Csv | Text
            defaultOutputDirectory = $defaultReports
            shareSafeMasking       = $true
            openFolderAfterExport  = $false
        }
        performance = [PSCustomObject]@{
            reuseSessionEngineProof = $true
            cachedResponseLimit     = 10
            enableGridVirtualization = $true
            requestTimeoutScale     = 'Standard' # Standard | Extended
        }
        favorites = [PSCustomObject]@{
            pinnedFeatures      = @('dashboard', 'diagnostics', 'inventory', 'resources', 'network', 'history-data')
            openFavoritesOnStart = $false
            presets             = @()
        }
        dataStorage = [PSCustomObject]@{
            autoSaveHistory     = $true
            databasePath        = $defaultDb
            retentionDays       = 90
            maxUnprotectedRuns  = 5000
            backupDirectory     = $defaultBackups
            protectBaselines    = $true
        }
        securityReadiness = [PSCustomObject]@{
            showPrivilegeBanners   = $true
            requireApprovalConfirm = $true
            mandatorySecretRedaction = $true
        }
        advanced = [PSCustomObject]@{
            showCoverageRowsByDefault = $true
            diagnosticParallelism     = 3
        }
        featureOverrides = [PSCustomObject]@{}
    }
}

function Get-WinCarePreferencesPath {
    [CmdletBinding()]
    [OutputType([string])]
    param([string]$OverridePath = $null)

    if (-not [string]::IsNullOrWhiteSpace($OverridePath)) {
        $full = [IO.Path]::GetFullPath($OverridePath)
        $parent = Split-Path $full -Parent
        if (-not (Test-Path -LiteralPath $parent -PathType Container)) { $null = [IO.Directory]::CreateDirectory($parent) }
        $null = Resolve-WinCareLocalPath -Path $parent -Directory
        return $full
    }
    $local = Resolve-WinCareLocalPath -Path ([Environment]::GetFolderPath('LocalApplicationData')) -Directory
    $dir = Join-Path $local 'WinCare'
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { $null = [IO.Directory]::CreateDirectory($dir) }
    $dir = Resolve-WinCareLocalPath -Path $dir -Directory
    return (Join-Path $dir 'preferences.json')
}

function Test-WinCareSafeLocalPreferencePath {
    param([AllowNull()][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    if ($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.Substring(2) -match '[:*?"]' -or $Path -match '[\x00-\x1F]' -or $Path.Length -gt 512) { return $false }
    if ($Path -match '(?i)\.(?:ps1|psm1|psd1|exe|cmd|bat|vbs|js|msi)$') { return $false }
    return $true
}

function Test-WinCarePreferencesValid {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][object]$Preferences,
        [string[]]$AllowedFeatureIds = @()
    )

    $errors = [System.Collections.Generic.List[string]]::new()
    if ($null -eq $Preferences) { return [PSCustomObject]@{ IsValid = $false; Errors = @('Preferences object is null.') } }

    # Reject forbidden keys (arbitrary commands, script paths, approvals, credentials)
    $rawJson = $Preferences | ConvertTo-Json -Depth 12 -Compress
    if ($rawJson -match '(?i)"(?:command|scriptPath|approvalPhrase|planId|password|token|secret|executionPolicy)"\s*:') {
        $errors.Add('Preferences contain forbidden policy, credential, approval, or command fields.')
    }

    $defaults = Get-WinCareDefaultPreferences
    $theme = if ($null -ne $Preferences.PSObject.Properties['appearance'] -and $null -ne $Preferences.appearance.PSObject.Properties['theme']) { [string]$Preferences.appearance.theme } else { $defaults.appearance.theme }
    if ($theme -notin @('Light', 'Dark', 'System')) { $errors.Add("Unsupported theme: $theme") }

    $fontSize = if ($null -ne $Preferences.PSObject.Properties['appearance'] -and $null -ne $Preferences.appearance.PSObject.Properties['fontSize']) { [string]$Preferences.appearance.fontSize } else { $defaults.appearance.fontSize }
    if ($fontSize -notin @('Small', 'Standard', 'Large')) { $errors.Add("Unsupported fontSize: $fontSize") }

    $density = if ($null -ne $Preferences.PSObject.Properties['appearance'] -and $null -ne $Preferences.appearance.PSObject.Properties['density']) { [string]$Preferences.appearance.density } else { $defaults.appearance.density }
    if ($density -notin @('Compact', 'Comfortable', 'Spacious')) { $errors.Add("Unsupported density: $density") }

    if ($null -ne $Preferences.PSObject.Properties['general'] -and $null -ne $Preferences.general.PSObject.Properties['timeFormat']) {
        if ([string]$Preferences.general.timeFormat -notin @('Local', 'UTC')) { $errors.Add('Unsupported timeFormat.') }
    }

    if ($null -ne $Preferences.PSObject.Properties['dataStorage']) {
        $ds = $Preferences.dataStorage
        if ($null -ne $ds.PSObject.Properties['retentionDays'] -and ([int]$ds.retentionDays -lt 1 -or [int]$ds.retentionDays -gt 3650)) {
            $errors.Add('retentionDays must be between 1 and 3650.')
        }
        if ($null -ne $ds.PSObject.Properties['databasePath'] -and -not (Test-WinCareSafeLocalPreferencePath -Path ([string]$ds.databasePath))) {
            $errors.Add('Invalid databasePath.')
        }
        if ($null -ne $ds.PSObject.Properties['backupDirectory'] -and -not (Test-WinCareSafeLocalPreferencePath -Path ([string]$ds.backupDirectory))) {
            $errors.Add('Invalid backupDirectory.')
        }
    }

    if ($null -ne $Preferences.PSObject.Properties['securityReadiness'] -and $null -ne $Preferences.securityReadiness.PSObject.Properties['mandatorySecretRedaction']) {
        if (-not [bool]$Preferences.securityReadiness.mandatorySecretRedaction) {
            $errors.Add('Mandatory secret redaction cannot be disabled.')
        }
    }

    if ($AllowedFeatureIds.Count -gt 0 -and $null -ne $Preferences.PSObject.Properties['favorites'] -and $null -ne $Preferences.favorites.PSObject.Properties['pinnedFeatures']) {
        foreach ($fid in @($Preferences.favorites.pinnedFeatures)) {
            if ([string]$fid -notmatch '^[a-z][a-z0-9-]{0,39}$') {
                $errors.Add("Invalid favorite feature ID format: $fid")
            }
        }
    }

    return [PSCustomObject]@{ IsValid = ($errors.Count -eq 0); Errors = $errors.ToArray() }
}

function Merge-WinCarePreferencesWithDefaults {
    param([object]$Loaded)
    $defaults = Get-WinCareDefaultPreferences
    if ($null -eq $Loaded) { return $defaults }

    foreach ($section in @('general','appearance','navigation','output','diagnostics','reports','performance','favorites','dataStorage','securityReadiness','advanced')) {
        if ($null -eq $Loaded.PSObject.Properties[$section] -or $null -eq $Loaded.$section) { continue }
        $target = $defaults.$section
        $src = $Loaded.$section
        foreach ($prop in $target.PSObject.Properties) {
            $sp = $src.PSObject.Properties[$prop.Name]
            if ($null -ne $sp -and $null -ne $sp.Value) {
                $target.$($prop.Name) = $sp.Value
            }
        }
    }
    if ($null -ne $Loaded.PSObject.Properties['featureOverrides'] -and $null -ne $Loaded.featureOverrides) {
        $defaults.featureOverrides = $Loaded.featureOverrides
    }
    # Mandatory security controls can never be turned off via preferences.
    $defaults.securityReadiness.mandatorySecretRedaction = $true
    $defaults.securityReadiness.requireApprovalConfirm = $true
    $defaults.schemaVersion = $script:PreferencesSchemaVersion
    return $defaults
}

function Get-WinCarePreferences {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([string]$OverridePath = $null)

    $path = Get-WinCarePreferencesPath -OverridePath $OverridePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return (Get-WinCareDefaultPreferences)
    }
    try {
        $info = Get-Item -LiteralPath $path -Force
        if ($info.Length -gt 524288) { return (Get-WinCareDefaultPreferences) }
        $raw = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
        $loaded = $raw | ConvertFrom-Json -ErrorAction Stop
        $merged = Merge-WinCarePreferencesWithDefaults -Loaded $loaded
        $check = Test-WinCarePreferencesValid -Preferences $merged
        if (-not $check.IsValid) { return (Get-WinCareDefaultPreferences) }
        return $merged
    }
    catch {
        return (Get-WinCareDefaultPreferences)
    }
}

function Save-WinCarePreferences {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][PSCustomObject]$Preferences,
        [string]$OverridePath = $null,
        [string[]]$AllowedFeatureIds = @()
    )

    $merged = Merge-WinCarePreferencesWithDefaults -Loaded $Preferences
    $check = Test-WinCarePreferencesValid -Preferences $merged -AllowedFeatureIds $AllowedFeatureIds
    if (-not $check.IsValid) {
        throw ('Invalid WinCare preferences: ' + ($check.Errors -join '; '))
    }

    $path = Get-WinCarePreferencesPath -OverridePath $OverridePath
    $dir = Split-Path $path -Parent
    $temp = Join-Path $dir ('prefs-' + [guid]::NewGuid().ToString('N') + '.tmp')
    $json = $merged | ConvertTo-Json -Depth 12
    try {
        [IO.File]::WriteAllText($temp, $json, [Text.UTF8Encoding]::new($false))
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            [IO.File]::Replace($temp, $path, [NullString]::Value)
        }
        else {
            [IO.File]::Move($temp, $path)
        }
    }
    finally {
        if (Test-Path -LiteralPath $temp -PathType Leaf) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
    }
    return $merged
}

function Reset-WinCarePreferencesSection {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [ValidateSet('All','general','appearance','navigation','output','diagnostics','reports','performance','favorites','dataStorage','securityReadiness','advanced')]
        [string]$Section = 'All',
        [string]$OverridePath = $null
    )

    $defaults = Get-WinCareDefaultPreferences
    if ($Section -eq 'All') {
        return (Save-WinCarePreferences -Preferences $defaults -OverridePath $OverridePath)
    }
    $current = Get-WinCarePreferences -OverridePath $OverridePath
    $current.$Section = $defaults.$Section
    return (Save-WinCarePreferences -Preferences $current -OverridePath $OverridePath)
}

function Export-WinCarePreferences {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$DestinationPath,
        [string]$OverridePath = $null
    )

    $full = [IO.Path]::GetFullPath($DestinationPath)
    if (-not (Test-WinCareSafeLocalPreferencePath -Path $full)) { throw 'Select a safe local JSON file path.' }
    $parent = Split-Path $full -Parent
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) { $null = [IO.Directory]::CreateDirectory($parent) }
    $null = Resolve-WinCareLocalPath -Path $parent -Directory
    $prefs = Get-WinCarePreferences -OverridePath $OverridePath
    [IO.File]::WriteAllText($full, ($prefs | ConvertTo-Json -Depth 12), [Text.UTF8Encoding]::new($false))
    return $full
}

function Import-WinCarePreferences {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [string]$OverridePath = $null,
        [string[]]$AllowedFeatureIds = @()
    )

    $safe = Resolve-WinCareLocalPath -Path $SourcePath
    if ((Get-Item -LiteralPath $safe -Force).Length -gt 524288) { throw 'Preferences import file exceeds 512 KiB.' }
    $raw = [IO.File]::ReadAllText($safe, [Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
    return (Save-WinCarePreferences -Preferences $raw -OverridePath $OverridePath -AllowedFeatureIds $AllowedFeatureIds)
}

function Set-WinCareFavoriteToggle {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][ValidatePattern('^[a-z][a-z0-9-]{0,39}$')][string]$FeatureId,
        [ValidateSet('Toggle','Add','Remove','MoveUp','MoveDown')][string]$Operation = 'Toggle',
        [string]$OverridePath = $null
    )

    $prefs = Get-WinCarePreferences -OverridePath $OverridePath
    $list = [System.Collections.Generic.List[string]]::new()
    foreach ($f in @($prefs.favorites.pinnedFeatures)) {
        $s = [string]$f
        if ($s -and -not $list.Contains($s)) { $list.Add($s) }
    }

    $idx = $list.IndexOf($FeatureId)
    switch ($Operation) {
        'Toggle' { if ($idx -ge 0) { $list.RemoveAt($idx) } else { $list.Add($FeatureId) } }
        'Add'    { if ($idx -lt 0) { $list.Add($FeatureId) } }
        'Remove' { if ($idx -ge 0) { $list.RemoveAt($idx) } }
        'MoveUp' {
            if ($idx -gt 0) {
                $list.RemoveAt($idx)
                $list.Insert($idx - 1, $FeatureId)
            }
        }
        'MoveDown' {
            if ($idx -ge 0 -and $idx -lt ($list.Count - 1)) {
                $list.RemoveAt($idx)
                $list.Insert($idx + 1, $FeatureId)
            }
        }
    }

    $prefs.favorites.pinnedFeatures = $list.ToArray()
    return (Save-WinCarePreferences -Preferences $prefs -OverridePath $OverridePath)
}

function Save-WinCareViewPreset {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9 _.-]{1,64}$')][string]$Name,
        [Parameter(Mandatory)][ValidatePattern('^[a-z][a-z0-9-]{0,39}$')][string]$FeatureId,
        [string]$FilterText = '',
        [string]$KindFilter = 'All kinds',
        [string]$SortColumn = '',
        [hashtable]$ViewOptions = @{},
        [string]$OverridePath = $null
    )

    $prefs = Get-WinCarePreferences -OverridePath $OverridePath
    $presets = [System.Collections.Generic.List[object]]::new()
    foreach ($p in @($prefs.favorites.presets)) {
        if ($null -ne $p -and [string]$p.name -ine $Name.Trim()) { $presets.Add($p) }
    }
    if ($presets.Count -ge 40) { throw 'Maximum of 40 saved presets reached.' }
    $presets.Add([PSCustomObject]@{
        name       = $Name.Trim()
        featureId  = $FeatureId
        filterText = $FilterText
        kindFilter = $KindFilter
        sortColumn = $SortColumn
        options    = $ViewOptions
        savedAtUtc = [DateTime]::UtcNow.ToString('o')
    })
    $prefs.favorites.presets = $presets.ToArray()
    return (Save-WinCarePreferences -Preferences $prefs -OverridePath $OverridePath)
}

Export-ModuleMember -Function Get-WinCareDefaultPreferences,Get-WinCarePreferencesPath,Test-WinCarePreferencesValid,
    Get-WinCarePreferences,Save-WinCarePreferences,Reset-WinCarePreferencesSection,Export-WinCarePreferences,
    Import-WinCarePreferences,Set-WinCareFavoriteToggle,Save-WinCareViewPreset
