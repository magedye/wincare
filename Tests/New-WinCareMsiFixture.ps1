#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$FixtureRoot)

Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$path=Join-Path $FixtureRoot 'WinCareDisposable.msi'
if (Test-Path -LiteralPath $path) { throw 'Use a fresh MSI fixture path.' }
$token=[guid]::NewGuid().ToString('N')
$displayName="WinCare MSI Fixture $token"
$productCode=[guid]::NewGuid().ToString('B').ToUpperInvariant()
$componentCode=[guid]::NewGuid().ToString('B').ToUpperInvariant()
$registryKey="Software\WinCare-MSI-Fixture-$token"
$installer=New-Object -ComObject WindowsInstaller.Installer
try {
    $database=$installer.OpenDatabase($path,3)
    try {
        $summary=$database.GetType().InvokeMember('SummaryInformation','GetProperty',$null,$database,@(5))
        try {
            $fields=@{7='Intel;1033';9=[guid]::NewGuid().ToString('B').ToUpperInvariant();14=200;15=8}
            foreach($field in $fields.GetEnumerator()) {
                $null=$summary.GetType().InvokeMember('Property','SetProperty',$null,$summary,@([int]$field.Key,$field.Value))
            }
            $null=$summary.Persist()
        } finally { $null=[Runtime.InteropServices.Marshal]::ReleaseComObject($summary) }

        $statements=@(
            'CREATE TABLE `Property` (`Property` CHAR(72) NOT NULL, `Value` LONGCHAR NOT NULL PRIMARY KEY `Property`)'
            'CREATE TABLE `Directory` (`Directory` CHAR(72) NOT NULL, `Directory_Parent` CHAR(72), `DefaultDir` CHAR(255) NOT NULL PRIMARY KEY `Directory`)'
            'CREATE TABLE `Component` (`Component` CHAR(72) NOT NULL, `ComponentId` CHAR(38), `Directory_` CHAR(72) NOT NULL, `Attributes` SHORT NOT NULL, `Condition` CHAR(255), `KeyPath` CHAR(72) PRIMARY KEY `Component`)'
            'CREATE TABLE `Feature` (`Feature` CHAR(38) NOT NULL, `Feature_Parent` CHAR(38), `Title` CHAR(64), `Description` CHAR(255), `Display` SHORT, `Level` SHORT NOT NULL, `Directory_` CHAR(72), `Attributes` SHORT NOT NULL PRIMARY KEY `Feature`)'
            'CREATE TABLE `FeatureComponents` (`Feature_` CHAR(38) NOT NULL, `Component_` CHAR(72) NOT NULL PRIMARY KEY `Feature_`, `Component_`)'
            'CREATE TABLE `Registry` (`Registry` CHAR(72) NOT NULL, `Root` SHORT NOT NULL, `Key` CHAR(255) NOT NULL, `Name` CHAR(255), `Value` LONGCHAR, `Component_` CHAR(72) NOT NULL PRIMARY KEY `Registry`)'
            'CREATE TABLE `InstallExecuteSequence` (`Action` CHAR(72) NOT NULL, `Condition` CHAR(255), `Sequence` SHORT PRIMARY KEY `Action`)'
            'CREATE TABLE `Media` (`DiskId` SHORT NOT NULL, `LastSequence` LONG NOT NULL, `DiskPrompt` CHAR(64), `Cabinet` CHAR(255), `VolumeLabel` CHAR(32), `Source` CHAR(72) PRIMARY KEY `DiskId`)'
            "INSERT INTO Directory (Directory, DefaultDir) VALUES ('TARGETDIR', 'SourceDir')"
            "INSERT INTO Component (Component, ComponentId, Directory_, Attributes, KeyPath) VALUES ('FixtureComponent', '$componentCode', 'TARGETDIR', 4, 'FixtureMarker')"
            "INSERT INTO Feature (Feature, Level, Attributes) VALUES ('Fixture', 1, 0)"
            "INSERT INTO FeatureComponents (Feature_, Component_) VALUES ('Fixture', 'FixtureComponent')"
            'INSERT INTO Media (DiskId, LastSequence) VALUES (1, 0)'
            ('INSERT INTO Registry (Registry, Root, {0}Key{0}, Name, Value, Component_) VALUES (''FixtureMarker'', 1, ''{1}'', ''Marker'', ''{2}'', ''FixtureComponent'')' -f [char]96,$registryKey,$token)
        )
        $properties=@{ProductCode=$productCode;ProductName=$displayName;ProductVersion='1.0.0';Manufacturer='WinCare Qualification';ProductLanguage='1033'}
        $sequence=[ordered]@{CostInitialize=800;FileCost=900;CostFinalize=1000;InstallValidate=1400;InstallInitialize=1500;
            ProcessComponents=1600;UnpublishFeatures=1800;RemoveRegistryValues=2600;WriteRegistryValues=5000;
            RegisterUser=6000;RegisterProduct=6100;PublishFeatures=6300;PublishProduct=6400;InstallFinalize=6600}
        $statements+=@($properties.GetEnumerator() | ForEach-Object {
            "INSERT INTO Property (Property, Value) VALUES ('$($_.Key)', '$($_.Value)')"
        })
        $statements+=@($sequence.GetEnumerator() | ForEach-Object {
            "INSERT INTO InstallExecuteSequence (Action, Sequence) VALUES ('$($_.Key)', $($_.Value))"
        })
        foreach($sql in $statements) {
            $view=$database.OpenView($sql)
            try { $null=$view.Execute() } finally { $null=$view.Close(); $null=[Runtime.InteropServices.Marshal]::ReleaseComObject($view) }
        }
        $null=$database.Commit()
    } finally { $null=[Runtime.InteropServices.Marshal]::ReleaseComObject($database) }
} finally { $null=[Runtime.InteropServices.Marshal]::ReleaseComObject($installer) }
[pscustomobject]@{Path=$path;Name=$displayName;ProductCode=$productCode;RegistryPath="HKCU:\$registryKey";Marker=$token}
