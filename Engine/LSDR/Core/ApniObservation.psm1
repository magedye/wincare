#requires -Version 5.1
Set-StrictMode -Version Latest

function Test-ApniWindowsPlatform {
    return ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
}

function Get-ApniProviderCapability {
    [CmdletBinding()]
    param()
    $isAdmin=$false
    if (Test-ApniWindowsPlatform) {
        try {
            $id=[Security.Principal.WindowsIdentity]::GetCurrent()
            try { $isAdmin=[Security.Principal.WindowsPrincipal]::new($id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } finally { $id.Dispose() }
        } catch { $isAdmin=$false }
    }
    $kernelEtw=if(Test-ApniWindowsPlatform){Get-WinEvent -ListProvider 'Microsoft-Windows-Kernel-Network' -ErrorAction SilentlyContinue}else{$null}
    $tshark=Get-Command tshark -ErrorAction SilentlyContinue
    $dumpcap=Get-Command dumpcap -ErrorAction SilentlyContinue
    $npcapDriver=Test-Path -LiteralPath 'C:\Windows\System32\drivers\npcap.sys'
    $providerAvailable=[bool]($kernelEtw -and $isAdmin)
    [pscustomobject]@{
        Provider='NativeWindowsKernelNetworkEtW'
        LiveProcessByteMeasurement=$providerAvailable
        State=if($providerAvailable){'Available'}elseif(-not(Test-ApniWindowsPlatform)){'Unsupported'}elseif(-not $isAdmin){'Restricted'}else{'Unavailable'}
        IsAdministrator=$isAdmin
        KernelNetworkProviderFound=[bool]$kernelEtw
        TsharkAvailable=[bool]$tshark
        DumpcapAvailable=[bool]$dumpcap
        NpcapDriverPresent=$npcapDriver
        Reason=if($providerAvailable){'KernelNetworkEtwProviderAndElevationVerified'}elseif(-not(Test-ApniWindowsPlatform)){'UnsupportedPlatform'}elseif(-not $isAdmin){'ElevationRequired'}else{'ProviderNotVerified'}
        Limitation='Get-NetTCPConnection and Get-NetUDPEndpoint establish ownership/discovery only; they do not measure transferred bytes.'
        MeasurementLayer='UnavailableLiveProcessBytes'
        SupportedProtocols='TCP/UDP discovery; live byte protocol coverage unverified'
        IPv4Coverage='IPv4/IPv6 discovery only; live byte attribution unverified'
    }
}

function Get-ApniOwnershipSnapshot {
    [CmdletBinding()]
    param([string]$ObservedAtUtc)
    if([string]::IsNullOrWhiteSpace($ObservedAtUtc)){$ObservedAtUtc=[datetime]::UtcNow.ToString('o')}
    $sockets=[System.Collections.Generic.List[object]]::new()
    $processes=@{}
    try {
        foreach($p in @(Get-Process -ErrorAction SilentlyContinue)){
            $created=$null
            try{$created=$p.StartTime.ToUniversalTime().ToString('o')}catch{$created=$null}
            $processes[[int]$p.Id]=[pscustomobject]@{Pid=[int]$p.Id;ProcessName=$p.ProcessName+'.exe';ExecutablePath=$p.Path;ProcessCreationUtc=$created}
        }
    }catch{$processes=@{}}
    try {
        foreach($c in @(Get-NetTCPConnection -ErrorAction SilentlyContinue)){
            $pid=[int]$c.OwningProcess
            $p=if($processes.ContainsKey($pid)){$processes[$pid]}else{$null}
            $sockets.Add([pscustomobject]@{Protocol='TCP';LocalAddress=[string]$c.LocalAddress;LocalPort=[int]$c.LocalPort;RemoteAddress=[string]$c.RemoteAddress;RemotePort=[int]$c.RemotePort;OwningProcess=$pid;ProcessName=if($p){$p.ProcessName}else{"PID $pid"};ExecutablePath=if($p){$p.ExecutablePath}else{$null};ProcessCreationUtc=if($p){$p.ProcessCreationUtc}else{$null};SocketCreationUtc=$null;ServiceNames=@()})
        }
    }catch{Write-Verbose 'APNI TCP ownership snapshot collector encountered a partial provider failure.'}
    try {
        foreach($u in @(Get-NetUDPEndpoint -ErrorAction SilentlyContinue)){
            $pid=[int]$u.OwningProcess
            $p=if($processes.ContainsKey($pid)){$processes[$pid]}else{$null}
            $sockets.Add([pscustomobject]@{Protocol='UDP';LocalAddress=[string]$u.LocalAddress;LocalPort=[int]$u.LocalPort;RemoteAddress='';RemotePort=0;OwningProcess=$pid;ProcessName=if($p){$p.ProcessName}else{"PID $pid"};ExecutablePath=if($p){$p.ExecutablePath}else{$null};ProcessCreationUtc=if($p){$p.ProcessCreationUtc}else{$null};SocketCreationUtc=$null;ServiceNames=@()})
        }
    }catch{Write-Verbose 'APNI UDP ownership snapshot collector encountered a partial provider failure.'}
    [pscustomobject]@{ObservedAtUtc=$ObservedAtUtc;Sockets=@($sockets.ToArray())}
}

function Invoke-ApniObservation {
    [CmdletBinding()]
    param([ValidateRange(1,300)][int]$DurationSeconds=5,[string]$Objective='AutomaticDiscovery',[AllowNull()][object]$Target=$null)
    $started=[datetime]::UtcNow
    $before=Get-ApniOwnershipSnapshot -ObservedAtUtc $started.ToString('o')
    try {
        if($DurationSeconds -gt 0){Start-Sleep -Milliseconds ([Math]::Min($DurationSeconds,300)*1000)}
    } finally {
        $ended=[datetime]::UtcNow
    }
    $after=Get-ApniOwnershipSnapshot -ObservedAtUtc $ended.ToString('o')
    $provider=Get-ApniProviderCapability
    [pscustomobject]@{
        ObservationId=[guid]::NewGuid().ToString()
        Objective=$Objective
        SelectedTarget=$Target
        CollectorStartUtc=$started.ToString('o')
        CollectorEndUtc=$ended.ToString('o')
        CommonOverlappingIntervalUtc=$before.ObservedAtUtc
        CommonOverlappingIntervalEndUtc=$after.ObservedAtUtc
        ActualDurationSeconds=[math]::Round(($ended-$started).TotalSeconds,3)
        Provider=$provider
        OwnershipSnapshots=@($before,$after)
        MeasurementStatus=if($provider.LiveProcessByteMeasurement){'ProviderAvailable'}else{'Unavailable'}
        Rankings=@()
        UnattributedTraffic=$null
        CollectorFailures=@()
        KnownExclusions=@('No live process byte provider verified','Connection-count rankings are not traffic rankings','NAT, VPN, virtual adapters and tunnel double-counting remain excluded')
        CancellationReason=$null
    }
}

Export-ModuleMember -Function Get-ApniProviderCapability,Get-ApniOwnershipSnapshot,Invoke-ApniObservation
