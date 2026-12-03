#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AppRoot,[Parameter(Mandatory)][string]$FixtureRoot,[string]$EngineRoot)

Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'An explicitly elevated session is required.' }
if (-not $EngineRoot) { $EngineRoot=Join-Path $AppRoot 'Engine/LSDR' }
Import-Module (Join-Path $AppRoot 'Integration/Engine.psm1') -DisableNameChecking
$root=Resolve-WinCareLocalPath -Path $FixtureRoot -Directory
if (@(Get-ChildItem -LiteralPath $root -Force).Count) { throw 'Select an empty fixture folder for the elevated service test.' }
if ($root -match '\s') { throw 'Use a fixture path without spaces for the temporary service registration.' }
$suffix=[guid]::NewGuid().ToString('N')
$name="WinCare-Qualification-$suffix"
$dependent="WinCare-Dependent-$suffix"
$executable=Join-Path $root 'WinCareFixtureService.exe'
$script=Join-Path $AppRoot 'Tests/Test-WinCareRemainingDesktop.ps1'
$native=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell/v1.0/powershell.exe'
$sc=Join-Path ([Environment]::SystemDirectory) 'sc.exe'
$created=[Collections.Generic.List[string]]::new()
$serviceAccount='NT AUTHORITY'+[char]92+'LocalService'
$errorText=$null
try {
    Add-Type -Language CSharp -OutputType WindowsApplication -OutputAssembly $executable -ReferencedAssemblies 'System.ServiceProcess' -TypeDefinition @'
using System.ServiceProcess;

public sealed class WinCareFixtureService : ServiceBase {
    private WinCareFixtureService(string name) {
        ServiceName = name;
        AutoLog = false;
    }
    public static void Main(string[] args) {
        if (args.Length == 1) ServiceBase.Run(new WinCareFixtureService(args[0]));
    }
    protected override void OnStart(string[] args) {}
    protected override void OnStop() {}
}
'@
    & $sc create $name 'binPath=' "$executable $name" 'start=' 'demand' 'obj=' $serviceAccount | Out-Null
    if ($LASTEXITCODE) { throw "Could not register the dedicated service ($LASTEXITCODE)." }
    $created.Add($name)
    $signal=Join-Path $root 'service-fixture.json'
    [pscustomobject]@{Name=$name;DependentName=$dependent;StandardCheck='standard-elevation.json'} |
        ConvertTo-Json -Compress | Set-Content -LiteralPath $signal -Encoding UTF8
    $standardCheck=Join-Path $root 'standard-elevation.json'
    $deadline=[datetime]::UtcNow.AddSeconds(140)
    while (-not (Test-Path -LiteralPath $standardCheck -PathType Leaf)) {
        if ([datetime]::UtcNow -ge $deadline) { throw 'The standard-user verification did not arrive within 140 seconds.' }
        Start-Sleep -Milliseconds 300
    }
    $standard=Get-Content -Raw -LiteralPath $standardCheck | ConvertFrom-Json
    if ($standard.Status -cne 'Completed' -or $standard.State -cne 'Elevation required' -or $standard.HasPlanId -or
        $standard.Elevated -or $standard.Name -cne $name) {
        throw 'The standard-user verification did not prove that elevation is required.'
    }
    & $sc create $dependent 'binPath=' "$executable $dependent" 'start=' 'demand' 'obj=' $serviceAccount 'depend=' $name | Out-Null
    if ($LASTEXITCODE) { throw "Could not register the disposable dependent service ($LASTEXITCODE)." }
    $created.Add($dependent)
    & $native -STA -NoProfile -NonInteractive -File $script -AppRoot $AppRoot -EngineRoot $EngineRoot -FixtureRoot $root -ServiceName $name -DependentName $dependent |
        Set-Content -LiteralPath (Join-Path $root 'GUI-SERVICE.json') -Encoding UTF8
    if ($LASTEXITCODE -ne 0) {throw 'A service desktop assertion failed.'}
} catch { $errorText=$_.Exception.Message }
finally {
    foreach($serviceName in @($dependent,$name) | Where-Object {$_ -in $created}) {
        try {
            $item=Get-CimInstance Win32_Service -Filter ("Name='"+$serviceName+"'") -OperationTimeoutSec 4 -ErrorAction Stop
            if (-not $item) {continue}
            if ($item.PathName -notlike "*$executable*$serviceName") { throw "Unrecognized fixture registration: $serviceName." }
            if ($item.State -ne 'Stopped') {
                Stop-Service -Name $serviceName -ErrorAction Stop
                (Get-Service -Name $serviceName).WaitForStatus([ServiceProcess.ServiceControllerStatus]::Stopped,[timespan]::FromSeconds(10))
            }
            & $sc delete $serviceName | Out-Null
            if ($LASTEXITCODE) {throw "Could not remove fixture $serviceName ($LASTEXITCODE)."}
        } catch { $errorText=(@($errorText,$_.Exception.Message) | Where-Object {$_}) -join ' ' }
    }
    $remaining=@(foreach($serviceName in $created) {
        if (Get-CimInstance Win32_Service -Filter ("Name='"+$serviceName+"'") -OperationTimeoutSec 4 -ErrorAction Stop) {$serviceName}
    })
    if (-not $remaining.Count -and (Test-Path -LiteralPath $executable -PathType Leaf)) {
        [IO.File]::Delete((Resolve-WinCareLocalPath -Path $executable))
    }
    [pscustomobject]@{Passed=(-not $errorText -and -not $remaining.Count);Error=$errorText;RemainingServices=@($remaining);
        Elevated=$true;ServiceName=$name;DependentName=$dependent} | ConvertTo-Json -Depth 4 |
        Set-Content -LiteralPath (Join-Path $root 'SERVICE-RESULT.json') -Encoding UTF8
}
if ($errorText -or $remaining.Count) {exit 1}
