#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$EngineRoot,
    [Parameter(Mandatory)][ValidatePattern('^[a-f0-9]{32}$')][string]$OperationId)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking
$proof=Confirm-WinCareEngine -EngineRoot $EngineRoot
$store=Resolve-WinCareLocalPath -Path (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'WinCare/Actions-v1') -Directory
$space=Join-Path $store "$OperationId.tempwork"
$stage=Resolve-WinCareLocalPath -Path (Join-Path $space 'payload') -Directory
$work=Resolve-WinCareLocalPath -Path (Join-Path $space 'engine') -Directory
if ($env:TEMP -ine $stage -or $env:TMP -ine $stage) { throw 'The scoped worker requires its dedicated temporary directory.' }
$items=@(Get-ChildItem -LiteralPath $stage -Force)
if ($items.Count -ne 1 -or $items[0].PSIsContainer -or $items[0].Name -cne 'artifact.tmp' -or
    ($items[0].Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'The temporary directory does not contain the exact staged artifact.' }
foreach($name in @('Audit','Bootstrap','Security','Storage','ModuleRegistry','Config','Contracts','RemediationEngine')) {
    Import-Module (Join-Path $proof.Root "Core/$name.psm1") -DisableNameChecking
}
$context=[pscustomobject]@{RunId=[guid]::NewGuid().ToString();AuditPath=$store;TempPath=$work;Mode='Operator';IsElevated=(Test-LsdrElevation)}
$config=Get-LsdrEffectiveConfig -DataRoot $work
$parameters=@{RuntimeContext=$context;RemediationId='LSDR.REM.ClearSafeTempFiles';Config=$config;Target=$OperationId;ApproveRisk='Low';Force=$true}
$result=Invoke-LsdrRemediation @parameters
$change=$result.changes | Where-Object {$_.PSObject.Properties['filesDeleted']} | Select-Object -First 1
[pscustomobject]@{Status=$result.executionStatus;
    Verification=if($result.verification.PSObject.Properties['status']){$result.verification.status};
    FilesDeleted=if($change){$change.filesDeleted}} | ConvertTo-Json -Compress
