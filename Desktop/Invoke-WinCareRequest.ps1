#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[a-z][a-z0-9-]{0,39}$')][string]$Feature,
    [Parameter(Mandatory)][string]$EngineRoot,
    [ValidateLength(0,1024)][string]$InputValue,
    [ValidateLength(0,1024)][string]$OtherInput,
    [hashtable]$Options=@{},
    [object]$ExportResponse
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'Requests.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'Settings.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'History.psm1') -DisableNameChecking

$timer=[Diagnostics.Stopwatch]::StartNew()
$catalog=Get-WinCareCatalog
$prefs=Get-WinCarePreferences
$reuseProof=[bool]$prefs.performance.reuseSessionEngineProof

try {
    $matchedItems=@($catalog.Items | Where-Object Id -CEQ $Feature)
    if ($matchedItems.Count -ne 1) { throw 'Unknown feature.' }
    $definition=$matchedItems[0]

    if ($null -ne $ExportResponse) {
        if (-not $definition.SupportsExport -or
            $definition.Route -in @('ActionPreview','ActionApply','CleanupReview','TemporaryFiles','Settings','Favorites') -or
            ($ExportResponse.result.PSObject.Properties['privateEvidence'] -and $ExportResponse.result.privateEvidence)) {
            throw 'This feature displays private target evidence in WinCare only.'
        }
        if ($ExportResponse.Feature -cne $Feature -or $ExportResponse.status -notin @('Completed','Partial') -or -not $ExportResponse.result) {
            throw 'Select a completed result to export.'
        }
        $destination=Resolve-WinCareLocalPath -Path $InputValue -Directory
        $packet=$ExportResponse.result
        $proof=Confirm-WinCareEngine -EngineRoot $EngineRoot -AllowSessionReuse:$reuseProof
        if ($packet.PSObject.Properties['extensions']) {
            Import-Module (Join-Path $proof.Root 'Core/InspectorReporting.psm1') -DisableNameChecking
            $files=Export-WIResult -Result $packet -OutputDirectory $destination
        } else {
            $stem='WinCare-'+$Feature+'-'+[guid]::NewGuid().ToString('N')
            if ($packet.PSObject.Properties['scan']) {
                Import-Module (Join-Path $proof.Root 'Core/Reporting.psm1') -DisableNameChecking
                $privacy = [pscustomobject]@{defaultExportMode=if($prefs.reports.shareSafeMasking){'ShareSafe'}else{'Internal'};maskUserName=[bool]$prefs.reports.shareSafeMasking;maskMachineName=[bool]$prefs.reports.shareSafeMasking;maskIpAddressesInShareSafe=[bool]$prefs.reports.shareSafeMasking}
                $files=[ordered]@{}
                foreach ($format in @('Json','Html','Text')) {
                    $extension=if ($format -eq 'Text') {'txt'} else {$format.ToLowerInvariant()}
                    $path=Join-Path $destination ($stem+'.'+$extension)
                    Export-LsdrReport -ScanResult $packet.scan -Format $format -OutputPath $path -PrivacyConfig $privacy | Out-Null
                    $files[$format]=$path
                }
            } else {
                Import-Module (Join-Path $proof.Root 'Core/Security.psm1') -DisableNameChecking
                Import-Module (Join-Path $proof.Root 'Core/Storage.psm1') -DisableNameChecking
                $privacy = [pscustomobject]@{maskUserName=[bool]$prefs.reports.shareSafeMasking;maskMachineName=[bool]$prefs.reports.shareSafeMasking;maskIpAddressesInShareSafe=[bool]$prefs.reports.shareSafeMasking}
                $safePacket = Protect-LsdrObject -InputObject $packet -PrivacyConfig $privacy
                $path=Join-Path $destination ($stem+'.json')
                Write-LsdrJsonAtomic -InputObject $safePacket -Path $path -Depth 32
                $files=[pscustomobject]@{Json=$path}
            }
        }
        return [pscustomobject]@{version=$catalog.Version;feature=$Feature;status='Completed';elapsedMs=$timer.ElapsedMilliseconds;result=[pscustomobject]$files;message='Displayed evidence exported.';errorCode=$null}
    }

    if (($definition.Input -eq 'None' -and $InputValue) -or ($definition.Input -notin @('Pair','Baseline','RunPair','ActionPair','HistoryQuery','SettingsAction') -and $OtherInput)) {
        throw 'This feature does not accept the supplied input.'
    }
    if ($definition.Input -notin @('None','OptionalRoot','OptionalModules','HistoryQuery','SettingsAction') -and [string]::IsNullOrWhiteSpace($InputValue)) {
        throw 'Provide the required input before collecting.'
    }

    $arguments=@{Mode=$definition.Route}
    $settings=@()
    if ($catalog.Settings.ContainsKey($definition.Route)) { $settings=$catalog.Settings[$definition.Route] }
    foreach ($key in $Options.Keys) {
        if ($key -cnotin @($settings | ForEach-Object {$_.Key})) { throw 'This feature does not accept the supplied setting.' }
    }
    foreach ($setting in $settings) {
        $value=if ($Options.ContainsKey($setting.Key)) {[string]$Options[$setting.Key]} else {$setting.Default}
        if ($setting.ContainsKey('Choices')) {
            if ($value -cnotin $setting.Choices) { throw ('Select a valid value for '+$setting.Label+'.') }
            if ($setting.Key -eq 'IncludePowerShell') {
                if ($value -eq 'Yes') { $arguments.IncludePowerShell=$true }
            } elseif ($setting.Key -eq 'Source') {
                if ($value -ne 'All sources') { $arguments.Sources=@($value) }
            } else { $arguments[$setting.Key]=$value }
        } elseif ($setting.ContainsKey('Utc')) {
            if (-not $value) { continue }
            $utc=[datetimeoffset]::MinValue
            if ($value -notmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2})?Z$' -or
                -not [datetimeoffset]::TryParse($value,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal,[ref]$utc)) {
                throw 'Select UTC timestamps such as 2026-01-31T08:30Z.'
            }
            $arguments[$setting.Key]=$utc.UtcDateTime
        } elseif ($setting.ContainsKey('Minimum')) {
            if (-not $value -and $setting.Default -eq '') { continue }
            $number=0
            if (-not [int]::TryParse($value,[ref]$number) -or $number -lt $setting.Minimum -or $number -gt $setting.Maximum) {
                throw ('Select '+$setting.Label+' from '+$setting.Minimum+' to '+$setting.Maximum+'.')
            }
            $arguments[$setting.Key]=$number
        } else {
            if ($value) { $arguments[$setting.Key]=$value }
        }
    }
    if ($arguments.ContainsKey('StartUtc') -and $arguments.ContainsKey('EndUtc') -and $arguments.StartUtc -ge $arguments.EndUtc) {
        throw 'Select an end time after the start time.'
    }
    if ($definition.Route -eq 'History' -and ($arguments.Window -eq 'Custom') -ne ($arguments.ContainsKey('StartUtc') -and $arguments.ContainsKey('EndUtc'))) {
        throw 'Select Custom and provide both UTC timestamps for a custom history window.'
    }
    if ($definition.Route -eq 'History' -and $arguments.Window -ne 'Custom' -and ($arguments.ContainsKey('StartUtc') -or $arguments.ContainsKey('EndUtc'))) {
        throw 'Select Custom to specify UTC timestamps.'
    }

    switch ($definition.Input) {
        'Root' { $arguments.Root=Resolve-WinCareLocalPath -Path $InputValue -Directory }
        'OptionalRoot' { if ($InputValue) { $arguments.ProjectRoots=@(Resolve-WinCareLocalPath -Path $InputValue -Directory) } }
        'Csv' {
            $file=Resolve-WinCareLocalPath -Path $InputValue
            if ([IO.Path]::GetExtension($file) -ne '.csv' -or (Get-Item -LiteralPath $file).Length -gt 8MB) { throw 'Select an SRUM CSV no larger than 8 MiB.' }
            $arguments.SrumCsvPath=$file
        }
        'Json' {
            $file=Resolve-WinCareLocalPath -Path $InputValue
            if ([IO.Path]::GetExtension($file) -ne '.json' -or (Get-Item -LiteralPath $file).Length -gt 16MB) { throw 'Select an Inspector JSON report no larger than 16 MiB.' }
            $arguments.Path=$file
        }
        'Script' {
            $file=Resolve-WinCareLocalPath -Path $InputValue
            if ([IO.Path]::GetExtension($file) -notin @('.ps1','.psm1','.psd1','.cmd','.bat','.vbs','.js') -or
                (Get-Item -LiteralPath $file).Length -gt 1MB) { throw 'Select a supported local script no larger than 1 MiB.' }
            $parts=$file.Split([char[]]@('\','/'))
            if (@($parts | Where-Object {$_ -in @('credentials','secrets','.git','.ssh','.aws','.azure','.kube','.gnupg','.docker','.codex','CredentialManager')}).Count) {
                throw 'Credential and private data folders cannot be inspected.'
            }
            $arguments.ScriptPath=$file
        }
        'Query' {
            if ($InputValue.Trim().Length -gt 240) { throw 'Select a search phrase of up to 240 characters.' }
            $arguments.Query=$InputValue.Trim()
        }
        'Pair' {
            foreach ($pair in @(@('BeforePath',$InputValue),@('AfterPath',$OtherInput))) {
                $file=Resolve-WinCareLocalPath -Path $pair[1]
                if ([IO.Path]::GetExtension($file) -ne '.json' -or (Get-Item -LiteralPath $file).Length -gt 16MB) { throw 'Select two JSON snapshots no larger than 16 MiB.' }
                $arguments[$pair[0]]=$file
            }
        }
        'Folder' { $arguments.OutputDirectory=Resolve-WinCareLocalPath -Path $InputValue -Directory }
        'Port' {
            $port=0
            if (-not [int]::TryParse($InputValue,[ref]$port) -or $port -lt 1 -or $port -gt 65535) { throw 'Select a port from 1 through 65535.' }
            $arguments.Port=$port
        }
        'Record' {
            if ($InputValue -notmatch '^[\w.:/-]{1,128}$') { throw 'Select a valid Inspector record identifier.' }
            $arguments.RecordId=$InputValue
        }
    }

    $engineProof = $null
    if ($definition.Route -eq 'Package') {
        # Always perform full verification on explicit Package check.
        $result=Confirm-WinCareEngine -EngineRoot $EngineRoot
        $status='Completed'
    } elseif ($definition.Route -eq 'Dashboard') {
        $engineProof=Confirm-WinCareEngine -EngineRoot $EngineRoot -AllowSessionReuse:$reuseProof
        $hist=Invoke-WinCareHistoryOperation -Proof $engineProof -Operation 'List' -Options @{ Limit = 15 }
        $isElevated = $false
        try {
            $idObj = [Security.Principal.WindowsIdentity]::GetCurrent()
            try { $isElevated = ([Security.Principal.WindowsPrincipal]::new($idObj)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
            finally { $idObj.Dispose() }
        } catch { $isElevated = $false }
        $privState = if ($isElevated) { 'Administrator' } else { 'Standard user' }
        $privDetail = if ($isElevated) { 'Elevated session: read-only diagnostics and eligible standalone service/governed actions available after explicit preview.' } else { 'Read-only default session: diagnostics and user-scoped workflows ready; service mutations require starting WinCare as Administrator.' }
        $rows=@(
            [pscustomobject]@{Kind='Engine';Name="LSDR $($engineProof.Release) ($($engineProof.Profile))";Source='WinCare';State=$engineProof.HashStatus;Detail="Verified commit $($engineProof.SourceCommit.Substring(0,8)) | Mode=$($engineProof.ExecutionMode) | AllSignedReady=$($engineProof.AllSignedReady)";Evidence=$engineProof}
            [pscustomobject]@{Kind='Restriction';Name="Session privilege: $privState";Source='Security';State=if($isElevated){'Available'}else{'Partial'};Detail=$privDetail;Evidence=[pscustomobject]@{isElevated=$isElevated;executionMode=$engineProof.ExecutionMode;profile=$engineProof.Profile}}
            [pscustomobject]@{Kind='Preferences';Name="Theme: $($prefs.appearance.theme) | Density: $($prefs.appearance.density)";Source='Settings';State='Active';Detail="Auto-save history: $($prefs.dataStorage.autoSaveHistory) | ShareSafe: $($prefs.reports.shareSafeMasking) | Pinned favorites: $(@($prefs.favorites.pinnedFeatures).Count)";Evidence=$prefs}
        ) + @($hist.records)
        $status='Completed'
        $result=[pscustomobject]@{contractVersion='1.0';provider='WinCare';dataQuality='Complete';completedAtUtc=[datetime]::UtcNow.ToString('o');records=$rows;coverage=@()}
    } elseif ($definition.Route -eq 'Favorites') {
        $favRows=@(
            foreach ($fid in @($prefs.favorites.pinnedFeatures)) {
                $item=@($catalog.Items | Where-Object Id -CEQ $fid | Select-Object -First 1)
                if ($item) {
                    [pscustomobject]@{Kind='Favorite feature';Name=$item.Name;Id=$item.Id;Source='Favorites';State='Available';Detail=$item.Description;Evidence=$item}
                } else {
                    [pscustomobject]@{Kind='Favorite feature';Name=$fid;Id=$fid;Source='Favorites';State='Unavailable';Detail='This previously pinned feature is no longer registered.';Evidence=$null}
                }
            }
            foreach ($preset in @($prefs.favorites.presets)) {
                [pscustomobject]@{Kind='Saved preset';Name=$preset.name;Id=$preset.featureId;Source='Presets';State='Ready';Detail="Feature: $($preset.featureId) | Filter: $($preset.filterText) | Kind: $($preset.kindFilter)";Evidence=$preset}
            }
        )
        $status='Completed'
        $result=[pscustomobject]@{contractVersion='1.0';provider='WinCare';dataQuality='Complete';completedAtUtc=[datetime]::UtcNow.ToString('o');records=$favRows;coverage=@()}
    } elseif ($definition.Route -eq 'Settings') {
        $rows=@(
            foreach ($sec in @('general','appearance','navigation','output','diagnostics','reports','performance','favorites','dataStorage','securityReadiness','advanced')) {
                $val=$prefs.$sec
                $summary=(@($val.PSObject.Properties | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' | ')
                [pscustomobject]@{Kind='Settings category';Name=$sec;Source='Preferences';State='Configured';Detail=$summary;Evidence=$val}
            }
        )
        $status='Completed'
        $result=[pscustomobject]@{contractVersion='1.0';provider='WinCare';dataQuality='Complete';completedAtUtc=[datetime]::UtcNow.ToString('o');records=$rows;coverage=@()}
    } elseif ($definition.Route -eq 'HistoryData') {
        $engineProof=Confirm-WinCareEngine -EngineRoot $EngineRoot -AllowSessionReuse:$reuseProof
        $op=if ($arguments.ContainsKey('Operation')) { [string]$arguments.Operation } else { 'List' }
        $data=Invoke-WinCareHistoryOperation -Proof $engineProof -Operation $op -InputValue $InputValue -OtherInput $OtherInput -Options $arguments
        $status=$data.status
        $result=[pscustomobject]@{contractVersion='1.0';provider='HistoryStore';dataQuality=if($status -eq 'Completed'){'Complete'}else{'Partial'};completedAtUtc=[datetime]::UtcNow.ToString('o');records=$data.records;coverage=@()}
    } elseif ($definition.Route -eq 'OpenSnapshot') {
        $engineProof=Confirm-WinCareEngine -EngineRoot $EngineRoot -AllowSessionReuse:$reuseProof
        $result=Read-WinCareInspectorReport -Proof $engineProof -Path $arguments.Path
        $status=[string]$result.executionStatus
    } elseif ($definition.Route -in @('DiagnosticCatalog','Diagnostics','Scenario','Connections','Runs','Run','Baseline','CompareRuns')) {
        Import-Module (Join-Path $PSScriptRoot 'Diagnostics.psm1') -DisableNameChecking
        $engineProof=Confirm-WinCareEngine -EngineRoot $EngineRoot -AllowSessionReuse:$reuseProof
        $data=Invoke-WinCareDiagnostics -Proof $engineProof -Route $definition.Route -InputValue $InputValue -OtherInput $OtherInput -Options $arguments
        $status=$data.status
        $quality=switch ($status) {'Completed' {'Complete'} 'Failed' {'Unavailable'} default {$status}}
        $result=[pscustomobject]@{contractVersion='1.0';provider='LSDR';dataQuality=$quality;completedAtUtc=[datetime]::UtcNow.ToString('o');records=$data.records;coverage=@()}
        if ($data.PSObject.Properties['scan']) {
            $result.completedAtUtc=$data.scan.RunManifest.completedAtUtc
            $result | Add-Member -NotePropertyName scan -NotePropertyValue $data.scan
        }
    } elseif ($definition.Route -in @('ActionPreview','ActionApply','ActionHistory','Maintenance')) {
        Import-Module (Join-Path $PSScriptRoot 'Actions.psm1') -DisableNameChecking -ErrorAction Stop
        # ActionApply ALWAYS forces full un-cached engine verification.
        $allowReuseForAction = ($definition.Route -ne 'ActionApply') -and $reuseProof
        $engineProof=Confirm-WinCareEngine -EngineRoot $EngineRoot -AllowSessionReuse:$allowReuseForAction
        $data=Invoke-WinCareActionRequest -Proof $engineProof -Route $definition.Route -InputValue $InputValue -OtherInput $OtherInput
        $status=$data.Status
        $result=[pscustomobject]@{contractVersion='1.0';actionContractVersion='1.0';provider='WinCare';completedAtUtc=[datetime]::UtcNow.ToString('o');
            dataQuality=if($status -eq 'Completed'){'Complete'}else{'Unavailable'};records=$data.Rows;coverage=@();privateEvidence=$data.Private}
    } elseif ($definition.Route -eq 'TemporaryFiles') {
        Import-Module (Join-Path $PSScriptRoot 'TempMaintenance.psm1') -DisableNameChecking -ErrorAction Stop
        $rows=@(Get-WinCareUserTempCandidates)
        $status=if(@($rows | Where-Object State -eq 'Partial').Count){'Partial'}else{'Completed'}
        $result=[pscustomobject]@{contractVersion='1.0';provider='WinCare';completedAtUtc=[datetime]::UtcNow.ToString('o');
            dataQuality=if($status -eq 'Completed'){'Complete'}else{'Partial'};records=$rows;coverage=@();privateEvidence=$true}
    } elseif ($definition.Route -eq 'CleanupReview') {
        Import-Module (Join-Path $PSScriptRoot 'WorkspaceCleanup.psm1') -DisableNameChecking -ErrorAction Stop
        $rows=@(Get-WinCareCleanupCandidates -Root $arguments.Root)
        $status=if(@($rows | Where-Object State -in @('Unavailable','Excluded')).Count){'Partial'}else{'Completed'}
        $result=[pscustomobject]@{contractVersion='1.0';provider='WinCare';completedAtUtc=[datetime]::UtcNow.ToString('o');
            dataQuality=if($status -eq 'Completed'){'Complete'}else{'Partial'};records=$rows;coverage=@();privateEvidence=$true}
    } elseif ($definition.Route -in @('Startup','Tasks','Services','SettingsWin')) {
        Import-Module (Join-Path $PSScriptRoot 'ManagementTargets.psm1') -DisableNameChecking -ErrorAction Stop
        $scopeName = if ($definition.Route -eq 'SettingsWin') { 'Settings' } else { $definition.Route }
        $data=Get-WinCareManagementInventory -Scope $scopeName
        $quality=$data.coverage[0].Status
        $status=if($quality -eq 'Complete'){'Completed'}else{'Partial'}
        $result=[pscustomobject]@{contractVersion='1.0';provider='WinCare';completedAtUtc=[datetime]::UtcNow.ToString('o');dataQuality=$quality;records=$data.records;coverage=$data.coverage}
    } elseif ($definition.Route -in @('System','Applications','Workspace','Management','ProjectPackages')) {
        Import-Module (Join-Path $PSScriptRoot 'Providers.psm1') -DisableNameChecking
        $data=switch ($definition.Route) {
            'System' { Get-WinCareSystem }
            'Applications' { Get-WinCareApplications }
            'Workspace' { Get-WinCareWorkspace -Root $arguments.Root }
            'Management' { Get-WinCareManagementCatalog }
            'ProjectPackages' { Get-WinCareProjectPackages -Root $arguments.Root }
        }
        $quality=if (@($data.coverage | Where-Object Status -ne 'Complete').Count -eq 0) {'Complete'}
        elseif (@($data.coverage | Where-Object Status -ne 'Unavailable').Count -eq 0) {'Unavailable'} else {'Partial'}
        $status=switch ($quality) {'Complete' {'Completed'} default {$quality}}
        $result=[pscustomobject]@{contractVersion='1.0';provider='WinCare';completedAtUtc=[datetime]::UtcNow.ToString('o');dataQuality=$quality;records=$data.records;coverage=$data.coverage}
    } else {
        $result=Invoke-WinCareInspector -EngineRoot $EngineRoot -Arguments $arguments -AllowSessionReuse:$reuseProof
        $status=[string]$result.executionStatus
    }

    $responseObj = [pscustomobject]@{version=$catalog.Version;feature=$Feature;status=$status;elapsedMs=$timer.ElapsedMilliseconds;result=$result;message=$null;errorCode=$null}

    # Auto-persist eligible read-only observations into shared SQLite history store.
    if ($prefs.dataStorage.autoSaveHistory -and $status -in @('Completed','Partial') -and
        $definition.Route -notin @('Package','Dashboard','Favorites','Settings','HistoryData','ActionPreview','ActionApply','ActionHistory','Maintenance','DiagnosticCatalog','Management','Runs','Run','Baseline','CompareRuns','TemporaryFiles','CleanupReview')) {
        try {
            if ($null -eq $engineProof) { $engineProof = Confirm-WinCareEngine -EngineRoot $EngineRoot -AllowSessionReuse:$reuseProof }
            Save-WinCareObservationToHistory -Proof $engineProof -FeatureId $Feature -Response $responseObj | Out-Null
        } catch { $null = $_ }
    }

    $responseObj
} catch {
    $rawMsg = [string]$_.Exception.Message
    $errCode = 'WinCareRequestError'
    if ($rawMsg -match '^Pinned LSDR|^LSDR package|^Development engine is not prepared') { $errCode = 'EngineVerificationError' }
    elseif ($rawMsg -match '^Unexpected LSDR') { $errCode = 'EngineContractError' }
    elseif ($rawMsg -match '^Another WinCare action') { $errCode = 'ActionLockContention' }
    elseif ($rawMsg -match '^Incompatible historical') { $errCode = 'IncompatibleComparison' }
    elseif ($rawMsg -match '^This feature|^Unknown feature|^Provide the required|^Select |^Credential and private|^An absolute local path|^Reparse points') { $errCode = 'ValidationError' }

    $detail=if ($rawMsg -match '^Pinned LSDR|^LSDR package|^Development engine is not prepared|^Unexpected LSDR|^This feature|^Unknown feature|^Provide the required|^Select |^Credential and private|^Another WinCare action|^Incompatible historical|^An absolute local path|^Reparse points') { $rawMsg }
    else { "The request could not be completed ($errCode). Check the selected input and engine installation." }
    [pscustomobject]@{version=$catalog.Version;feature=$Feature;status='Unavailable';elapsedMs=$timer.ElapsedMilliseconds;result=$null;message=$detail;errorCode=$errCode}
}
