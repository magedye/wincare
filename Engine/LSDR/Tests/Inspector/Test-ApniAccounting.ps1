#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

$testRoot=if([string]::IsNullOrWhiteSpace($PSScriptRoot)){Join-Path (Get-Location).Path 'Engine/LSDR/Tests/Inspector'}else{$PSScriptRoot}
$modulePath=Join-Path $testRoot '../../Core/ApniAccounting.psm1'
$modulePath=(Resolve-Path -LiteralPath $modulePath).Path
Import-Module $modulePath -Force -DisableNameChecking

function Assert-Apni { param([bool]$Condition,[string]$Message); if(-not $Condition){throw $Message} }

$start='2026-12-07T10:00:00.0000000Z'
$end='2026-12-07T10:00:05.0000000Z'
$sockets=@(
    [pscustomobject]@{Protocol='TCP';LocalAddress='10.0.0.10';LocalPort=50001;RemoteAddress='1.1.1.1';RemotePort=443;OwningProcess=101;ProcessName='browser.exe';ExecutablePath='C:\Apps\Browser\browser.exe';ProcessCreationUtc='2026-12-07T09:59:00Z';SocketCreationUtc='2026-12-07T10:00:00Z';ServiceNames=@()},
    [pscustomobject]@{Protocol='TCP';LocalAddress='10.0.0.10';LocalPort=50002;RemoteAddress='8.8.8.8';RemotePort=443;OwningProcess=202;ProcessName='sync.exe';ExecutablePath='C:\Apps\Sync\sync.exe';ProcessCreationUtc='2026-12-07T09:58:00Z';SocketCreationUtc='2026-12-07T10:00:01Z';ServiceNames=@()}
)
$ownership=@([pscustomobject]@{ObservedAtUtc='2026-12-07T10:00:02Z';Sockets=$sockets})
$packets=@(
    [pscustomobject]@{TimestampUtc='2026-12-07T10:00:01Z';SrcIp='10.0.0.10';SrcPort=50001;DstIp='1.1.1.1';DstPort=443;Protocol='TCP';FrameBytes=100;TransportPayloadBytes=80;TcpSeq=1000;TcpFlags=24},
    [pscustomobject]@{TimestampUtc='2026-12-07T10:00:02Z';SrcIp='1.1.1.1';SrcPort=443;DstIp='10.0.0.10';DstPort=50001;Protocol='TCP';FrameBytes=300;TransportPayloadBytes=200;TcpSeq=5000;TcpFlags=24},
    [pscustomobject]@{TimestampUtc='2026-12-07T10:00:03Z';SrcIp='10.0.0.10';SrcPort=50002;DstIp='8.8.8.8';DstPort=443;Protocol='UDP';FrameBytes=50;TransportPayloadBytes=30},
    [pscustomobject]@{TimestampUtc='2026-12-07T10:00:04Z';SrcIp='1.1.1.1';SrcPort=443;DstIp='10.0.0.10';DstPort=50001;Protocol='TCP';FrameBytes=200;TransportPayloadBytes=160;TcpSeq=5200;TcpFlags=17}
)

try {
$summary=ConvertTo-ApniAccountingSummary -ObservationId ([guid]::NewGuid().ToString()) -Packets $packets -OwnershipSnapshots $ownership -LocalAddresses @('10.0.0.10') -CaptureStartUtc $start -CaptureEndUtc $end -UnitSystem Decimal -BucketSeconds 1
} catch {
Write-Error ("APNI summary failed: " + $_.Exception.Message + "`n" + $_.ScriptStackTrace)
throw
}

Assert-Apni ($summary.InternetTotals.UploadFrameBytes -eq 150) 'Outbound frame totals must be reconciled.'
Assert-Apni ($summary.InternetTotals.DownloadFrameBytes -eq 500) 'Inbound frame totals must be reconciled.'
Assert-Apni ($summary.InternetTotals.UploadReconciled -and $summary.InternetTotals.DownloadReconciled) 'Internet totals must reconcile.'
Assert-Apni ($summary.TcpTransportAnalysis.SequenceInvariantValid) 'TCP sequence invariant must hold.'
Assert-Apni ($summary.TopUploadConsumers.Count -eq 1) 'One process is confirmed as a synthetic upload consumer.'
Assert-Apni ($summary.TopDownloadConsumers.Count -eq 1) 'One process should rank in the synthetic download ranking.'
Assert-Apni ($summary.InternetTotals.UnattributedUploadFrameBytes -eq 50) 'The synthetic UDP flow remains unattributed without a provider-verified owner.'

$pidReuse=@(
    [pscustomobject]@{Protocol='TCP';LocalAddress='10.0.0.10';LocalPort=60001;RemoteAddress='1.1.1.1';RemotePort=443;OwningProcess=77;ProcessName='one.exe';ExecutablePath='C:\One\one.exe';ProcessCreationUtc='2026-12-07T09:50:00Z'},
    [pscustomobject]@{Protocol='TCP';LocalAddress='10.0.0.10';LocalPort=60001;RemoteAddress='1.1.1.1';RemotePort=443;OwningProcess=77;ProcessName='two.exe';ExecutablePath='C:\Two\two.exe';ProcessCreationUtc='2026-12-07T10:00:00Z'}
)
$timeline=Resolve-ApniOwnershipTimeline -Snapshots @(
    [pscustomobject]@{ObservedAtUtc='2026-12-07T09:55:00Z';Sockets=@($pidReuse[0])},
    [pscustomobject]@{ObservedAtUtc='2026-12-07T10:01:00Z';Sockets=@($pidReuse[1])}
)
Assert-Apni ($timeline.PidReuseCount -eq 1) 'PID reuse with changed process creation time must be detected.'

$segments=@(
    [pscustomobject]@{Protocol='TCP';DirectedFlowKey='A';TcpSeq=100;TcpPayloadBytes=100},
    [pscustomobject]@{Protocol='TCP';DirectedFlowKey='A';TcpSeq=150;TcpPayloadBytes=100},
    [pscustomobject]@{Protocol='UDP';DirectedFlowKey='B';TcpSeq=1;TcpPayloadBytes=999}
)
$tcp=Resolve-ApniFlowSequenceMetrics -Segments $segments
Assert-Apni ($tcp.ObservedTcpPayloadBytes -eq 200) 'TCP observed payload must include overlap.'
Assert-Apni ($tcp.UniqueTcpPayloadBytes -eq 150) 'TCP unique payload must use sequence union.'
Assert-Apni ($tcp.OverlappingTcpPayloadBytes -eq 50) 'TCP overlap must be 50 bytes.'
Assert-Apni $tcp.SequenceInvariantValid 'TCP invariant must reconcile observed=unique+overlap.'

Assert-Apni ((Get-ApniIpScope -AddressText '10.0.0.1') -eq 'LAN') 'RFC1918 address must be LAN.'
Assert-Apni ((Get-ApniIpScope -AddressText '1.1.1.1') -eq 'Internet') 'Public address must be Internet.'
Assert-Apni ((Get-ApniIpScope -AddressText '127.0.0.1') -eq 'Loopback') 'Loopback address must be classified.'

[pscustomobject]@{Status='Passed';Tests=13;Module=$modulePath} | ConvertTo-Json -Compress
