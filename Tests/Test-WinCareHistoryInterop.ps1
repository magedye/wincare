#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$AppRoot,
    [Parameter(Mandatory)][string]$EngineRoot,
    [Parameter(Mandatory)][string]$LsdrRoot
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$sandbox=Join-Path ([IO.Path]::GetTempPath()) ('wincare-interop-'+[Guid]::NewGuid().ToString('N'))
$dataRoot=Join-Path $sandbox 'LSDR'
$null=New-Item -ItemType Directory -Path (Join-Path $dataRoot 'History'),(Join-Path $sandbox 'WinCare') -Force
$env:LOCALAPPDATA=$sandbox

$requestScript=Join-Path $AppRoot 'Integration/Invoke-WinCareRequest.ps1'
$lsdrScript=Join-Path $LsdrRoot 'lsdr.ps1'
if (-not (Test-Path -LiteralPath $lsdrScript -PathType Leaf)) { throw 'LSDR entry point is missing.' }

function Invoke-LsdrCli {
    param([string[]]$Arguments)
    $lines=& powershell.exe -NoProfile -NonInteractive -File $lsdrScript @Arguments 2>&1
    $code=$LASTEXITCODE
    return [pscustomobject]@{ ExitCode=$code; Text=(@($lines) -join [Environment]::NewLine) }
}

# Direction 1: a WinCare observation must be visible to the LSDR CLI.
$winResponse=& $requestScript -Feature 'system' -EngineRoot $EngineRoot
if ($winResponse.status -notin @('Completed','Partial')) { throw ('WinCare system observation failed: '+$winResponse.status+' '+$winResponse.message) }

Import-Module (Join-Path $AppRoot 'Integration/Engine.psm1') -DisableNameChecking
Import-Module (Join-Path $AppRoot 'Integration/History.psm1') -DisableNameChecking
$proof=Confirm-WinCareEngine -EngineRoot $EngineRoot
$list=Invoke-WinCareHistoryOperation -Proof $proof -Operation 'List' -Options @{ Limit = 50 }
$winRow=@($list.records | Where-Object { $_.PSObject.Properties['IsHistorical'] -and $_.IsHistorical -and $_.PSObject.Properties['RecordKind'] -and $_.RecordKind -eq 'WinCare.system' }) | Select-Object -First 1
if (-not $winRow) { throw 'The WinCare observation was not persisted into shared SQLite history.' }
$winRunId=[string]$winRow.Id

$historyCli=Invoke-LsdrCli -Arguments @('-Action','History','-DataPath',$dataRoot)
if ($historyCli.ExitCode -ne 0) { throw ('LSDR History failed: '+$historyCli.Text) }
if ($historyCli.Text -notmatch [regex]::Escape($winRunId)) { throw 'LSDR History did not list the WinCare SQLite record.' }
if ($historyCli.Text -notmatch 'WinCare \(SQLite\)') { throw 'LSDR History did not attribute the record to WinCare SQLite.' }

$reportCli=Invoke-LsdrCli -Arguments @('-Action','Report','-RunId',$winRunId,'-ReportFormat','Console','-DataPath',$dataRoot)
if ($reportCli.ExitCode -ne 0) { throw ('LSDR Report failed for the WinCare record: '+$reportCli.Text) }
if ($reportCli.Text -notmatch [regex]::Escape($winRunId) -and $reportCli.Text -notmatch 'Report') { throw 'LSDR Report did not render the WinCare record.' }

# Direction 2: an LSDR CLI scan must be visible and openable inside WinCare history.
$scanCli=Invoke-LsdrCli -Arguments @('-Action','Scan','-Profile','Quick','-Mode','ReadOnly','-DataPath',$dataRoot,'-NonInteractive')
if ($scanCli.ExitCode -ne 0) { throw ('LSDR Scan failed: '+$scanCli.Text) }
$scanId=[regex]::Match($scanCli.Text,'\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b')
if (-not $scanId.Success) {
    $dbList=Invoke-WinCareHistoryOperation -Proof $proof -Operation 'List' -Options @{ Limit = 50; RecordKind = 'DiagnosticScan' }
    $scanRow=@($dbList.records | Where-Object { $_.PSObject.Properties['IsHistorical'] -and $_.IsHistorical }) | Select-Object -First 1
    if (-not $scanRow) { throw 'The LSDR CLI scan was not persisted into shared SQLite history.' }
    $scanRunId=[string]$scanRow.Id
} else { $scanRunId=$scanId.Value }

$dbList=Invoke-WinCareHistoryOperation -Proof $proof -Operation 'List' -Options @{ Limit = 50; RecordKind = 'DiagnosticScan' }
$scanRow=@($dbList.records | Where-Object { $_.PSObject.Properties['IsHistorical'] -and $_.IsHistorical -and $_.Id -ceq $scanRunId }) | Select-Object -First 1
if (-not $scanRow) { throw 'WinCare history did not list the LSDR CLI scan.' }
$opened=Invoke-WinCareHistoryOperation -Proof $proof -Operation 'Open' -InputValue $scanRunId
if ($opened.status -ne 'Completed') { throw 'WinCare could not open the LSDR CLI scan.' }
if (-not @($opened.records | Where-Object Kind -eq 'Historical snapshot').Count) { throw 'Opened LSDR scan has no historical snapshot.' }

[pscustomobject]@{
    Passed=$true
    WinCareRunId=$winRunId
    LsdrRunId=$scanRunId
    LsdrHistoryMentionsWinCare=($historyCli.Text -match 'WinCare \(SQLite\)')
    WinCareOpensLsdrRecord=$true
    ReportExitCode=$reportCli.ExitCode
} | ConvertTo-Json -Depth 4
