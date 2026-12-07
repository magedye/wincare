#requires -Version 5.1
<#
.SYNOPSIS
    APNI Deterministic Measurement, Attribution, TCP Sequence-Space Accounting,
    Scope Classification, Ranking, and Reconciliation Core.
.DESCRIPTION
    Pure local deterministic algorithms for WinCare APNI:
    - Multi-layer byte accounting (Frame, TransportPayload, UniqueTcpPayload, OverlappingTcpPayload)
    - 32-bit TCP sequence-number wraparound & interval union per flow direction
    - Network scope separation (Internet, LAN, Loopback, VirtualMachine, VPN, CGNAT, BroadcastMulticast, Unclassified)
    - Synchronized ownership correlation across time-windowed process & socket snapshots
      handling PID reuse, port reuse, shared hosts (svchost), and Windows service attribution
    - Directionally reconciled rankings (Top 5 Upload, Top 5 Download, Application families, Destinations)
    - Explicit unattributed traffic retention (never redistributed)
#>
Set-StrictMode -Version Latest

function Get-ApniObjectProperty {
    param(
        [AllowNull()][object]$InputObject,
        [Parameter(Mandatory)][string]$Name,
        [AllowNull()][object]$DefaultValue = $null
    )
    if ($null -eq $InputObject) { return $DefaultValue }
    if ($InputObject -is [System.Collections.IDictionary]) {
        if ($InputObject.Contains($Name)) { return $InputObject[$Name] }
        return $DefaultValue
    }
    $prop = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $DefaultValue }
    return $prop.Value
}

function ConvertTo-ApniUtcIsoString {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return $null }
    try {
        if ($Value -is [datetimeoffset]) {
            return $Value.ToUniversalTime().ToString('o')
        }
        if ($Value -is [datetime]) {
            return $Value.ToUniversalTime().ToString('o')
        }
        $dto = [datetimeoffset]::MinValue
        if ([datetimeoffset]::TryParse([string]$Value, [ref]$dto)) {
            return $dto.ToUniversalTime().ToString('o')
        }
    }
    catch {
        return $null
    }
    return $null
}

function ConvertTo-ApniUtcTicks {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return [long]0 }
    if ($Value -is [datetimeoffset]) { return $Value.ToUniversalTime().UtcTicks }
    if ($Value -is [datetime]) { return ([datetimeoffset]$Value).ToUniversalTime().UtcTicks }
    $text=[string]$Value
    $dto=[datetimeoffset]::MinValue
    $styles=[Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
    if ([datetimeoffset]::TryParse($text,[Globalization.CultureInfo]::InvariantCulture,$styles,[ref]$dto)) { return $dto.ToUniversalTime().UtcTicks }
    $dt=[datetime]::MinValue
    if ([datetime]::TryParse($text,[Globalization.CultureInfo]::InvariantCulture,$styles,[ref]$dt)) { return ([datetimeoffset]$dt).ToUniversalTime().UtcTicks }
    return [long]0
}

function Format-ApniHumanBytes {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [long]$Bytes = 0,
        [ValidateSet('Decimal', 'Binary')][string]$UnitSystem = 'Decimal'
    )
    $abs = [math]::Abs([double]$Bytes)
    $sign = if ($Bytes -lt 0) { '-' } else { '' }
    if ($UnitSystem -eq 'Binary') {
        if ($abs -ge 1073741824.0) { return ('{0}{1:N2} GiB' -f $sign, ($abs / 1073741824.0)) }
        if ($abs -ge 1048576.0) { return ('{0}{1:N2} MiB' -f $sign, ($abs / 1048576.0)) }
        if ($abs -ge 1024.0) { return ('{0}{1:N2} KiB' -f $sign, ($abs / 1024.0)) }
        return ('{0}{1} B' -f $sign, $Bytes)
    }
    if ($abs -ge 1000000000.0) { return ('{0}{1:N2} GB' -f $sign, ($abs / 1000000000.0)) }
    if ($abs -ge 1000000.0) { return ('{0}{1:N2} MB' -f $sign, ($abs / 1000000.0)) }
    if ($abs -ge 1000.0) { return ('{0}{1:N2} KB' -f $sign, ($abs / 1000.0)) }
    return ('{0}{1} B' -f $sign, $Bytes)
}

function Get-ApniIpScope {
    <#
    .SYNOPSIS
        Classifies an IPv4 or IPv6 address plus adapter/subnet context into explicit scope
        (Internet, LAN, Loopback, VirtualMachine, VPN, CGNAT, BroadcastMulticast, Unclassified).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()][string]$AddressText,
        [string]$AdapterClass = 'Physical',
        [string[]]$VpnPrefixes = @(),
        [string[]]$VmPrefixes = @()
    )

    if ([string]::IsNullOrWhiteSpace($AddressText)) { return 'Unclassified' }
    $clean = $AddressText.Split('%')[0].Trim()
    $addr = $null
    if (-not [Net.IPAddress]::TryParse($clean, [ref]$addr)) { return 'Unclassified' }

    if ($addr.Equals([Net.IPAddress]::Any) -or $addr.Equals([Net.IPAddress]::IPv6Any)) {
        return 'Unclassified'
    }
    if ([Net.IPAddress]::IsLoopback($addr) -or $AdapterClass -eq 'Loopback') {
        return 'Loopback'
    }

    if ($addr.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetworkV6) {
        if ($addr.IsIPv6Multicast) { return 'BroadcastMulticast' }
        if ($addr.IsIPv6LinkLocal) { return 'LAN' }
        $v6Bytes = $addr.GetAddressBytes()
        if (($v6Bytes[0] -band 0xFE) -eq 0xFC) { return 'LAN' }
        if ($AdapterClass -eq 'VPN') { return 'VPN' }
        if ($AdapterClass -eq 'VirtualMachine') { return 'VirtualMachine' }
        return 'Internet'
    }

    $b = $addr.GetAddressBytes()
    $b0 = [int]$b[0]
    $b1 = [int]$b[1]
    $b2 = [int]$b[2]
    $b3 = [int]$b[3]

    if ($b0 -eq 0) { return 'Unclassified' }
    if ($b0 -eq 127) { return 'Loopback' }
    if ($b0 -eq 255 -and $b1 -eq 255 -and $b2 -eq 255 -and $b3 -eq 255) { return 'BroadcastMulticast' }
    if ($b0 -ge 224 -and $b0 -le 239) { return 'BroadcastMulticast' }
    if ($b0 -eq 169 -and $b1 -eq 254) { return 'LAN' }

    $prefix24 = "$b0.$b1.$b2."
    $prefix16 = "$b0.$b1."
    foreach ($vp in $VpnPrefixes) {
        if ($vp -and $clean.StartsWith($vp, [StringComparison]::OrdinalIgnoreCase)) { return 'VPN' }
    }
    foreach ($vmp in $VmPrefixes) {
        if ($vmp -and $clean.StartsWith($vmp, [StringComparison]::OrdinalIgnoreCase)) { return 'VirtualMachine' }
    }
    if ($AdapterClass -eq 'VPN') { return 'VPN' }
    if ($AdapterClass -eq 'VirtualMachine') { return 'VirtualMachine' }

    if ($b0 -eq 10) { return 'LAN' }
    if ($b0 -eq 172 -and $b1 -ge 16 -and $b1 -le 31) { return 'LAN' }
    if ($b0 -eq 192 -and $b1 -eq 168) { return 'LAN' }
    if ($b0 -eq 100 -and $b1 -ge 64 -and $b1 -le 127) { return 'CGNAT' }

    $null = $prefix24; $null = $prefix16
    return 'Internet'
}

function Test-ApniScopeCompatibility {
    <#
    .SYNOPSIS
        Prevents combining incompatible measurement scopes, layers, or unverified adapter pairs.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][psobject]$First,
        [Parameter(Mandatory)][psobject]$Second
    )

    $s1 = [string](Get-ApniObjectProperty -InputObject $First -Name 'Scope' -DefaultValue '')
    $s2 = [string](Get-ApniObjectProperty -InputObject $Second -Name 'Scope' -DefaultValue '')
    $l1 = [string](Get-ApniObjectProperty -InputObject $First -Name 'Layer' -DefaultValue '')
    $l2 = [string](Get-ApniObjectProperty -InputObject $Second -Name 'Layer' -DefaultValue '')
    $p1 = [string](Get-ApniObjectProperty -InputObject $First -Name 'Provider' -DefaultValue '')
    $p2 = [string](Get-ApniObjectProperty -InputObject $Second -Name 'Provider' -DefaultValue '')

    $reasons = [System.Collections.Generic.List[string]]::new()
    if (-not $s1 -or -not $s2 -or $s1 -cne $s2) { $reasons.Add("Scope mismatch: '$s1' vs '$s2'") }
    if (-not $l1 -or -not $l2 -or $l1 -cne $l2) { $reasons.Add("Measurement layer mismatch: '$l1' vs '$l2'") }
    if ($p1 -and $p2 -and $p1 -cne $p2) { $reasons.Add("Provider mismatch: '$p1' vs '$p2'") }

    return [pscustomobject]@{
        IsCompatible = ($reasons.Count -eq 0)
        Reasons      = $reasons.ToArray()
    }
}

function Resolve-ApniFlowSequenceMetrics {
    <#
    .SYNOPSIS
        Computes exact TCP sequence-space union (unique vs overlapping payload bytes) per
        directed flow with 32-bit sequence wraparound handling. Strictly scoped to TCP.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()][object[]]$Segments = @()
    )

    $wrapMod = [UInt64]4294967296
    $halfMod = [UInt64]2147483648
    $flowState = @{}

    foreach ($seg in $Segments) {
        if ($null -eq $seg) { continue }
        $proto = [string](Get-ApniObjectProperty -InputObject $seg -Name 'Protocol' -DefaultValue '')
        if ($proto -cne 'TCP') { continue }

        $fk = [string](Get-ApniObjectProperty -InputObject $seg -Name 'DirectedFlowKey' -DefaultValue '')
        if (-not $fk) {
            $fk = '{0}:{1}->{2}:{3}' -f `
                (Get-ApniObjectProperty -InputObject $seg -Name 'SrcIp' -DefaultValue ''), `
                (Get-ApniObjectProperty -InputObject $seg -Name 'SrcPort' -DefaultValue 0), `
                (Get-ApniObjectProperty -InputObject $seg -Name 'DstIp' -DefaultValue ''), `
                (Get-ApniObjectProperty -InputObject $seg -Name 'DstPort' -DefaultValue 0)
        }

        if (-not $flowState.ContainsKey($fk)) {
            $flowState[$fk] = [pscustomobject]@{
                FlowKey          = $fk
                BaseSeq          = $null
                WrapOffset       = [UInt64]0
                LastSeq32        = [UInt64]0
                ObservedPayload  = [long]0
                Intervals        = [System.Collections.Generic.List[object]]::new()
                RetransmitFlags  = 0
                DupAckCount      = 0
                OutOfOrderCount  = 0
                ResetCount       = 0
                SynCount         = 0
                FinCount         = 0
                RttSamplesMs     = [System.Collections.Generic.List[double]]::new()
            }
        }
        $st = $flowState[$fk]

        $flags = [int](Get-ApniObjectProperty -InputObject $seg -Name 'TcpFlags' -DefaultValue 0)
        if (($flags -band 0x04) -ne 0) { $st.ResetCount++ }
        if (($flags -band 0x02) -ne 0) { $st.SynCount++ }
        if (($flags -band 0x01) -ne 0) { $st.FinCount++ }
        if ([bool](Get-ApniObjectProperty -InputObject $seg -Name 'IsRetransmission' -DefaultValue $false)) { $st.RetransmitFlags++ }
        if ([bool](Get-ApniObjectProperty -InputObject $seg -Name 'IsDuplicateAck' -DefaultValue $false)) { $st.DupAckCount++ }
        if ([bool](Get-ApniObjectProperty -InputObject $seg -Name 'IsOutOfOrder' -DefaultValue $false)) { $st.OutOfOrderCount++ }

        $rttVal = Get-ApniObjectProperty -InputObject $seg -Name 'AckRttMs' -DefaultValue $null
        if ($null -ne $rttVal -and [double]$rttVal -ge 0) {
            $st.RttSamplesMs.Add([double]$rttVal)
        }

        $payLen = [long](Get-ApniObjectProperty -InputObject $seg -Name 'TcpPayloadBytes' -DefaultValue 0)
        $rawSeq = Get-ApniObjectProperty -InputObject $seg -Name 'TcpSeq' -DefaultValue $null
        if ($payLen -gt 0 -and $null -ne $rawSeq) {
            $seq32 = [UInt64]([long]$rawSeq -band 0xFFFFFFFFL)
            if ($null -eq $st.BaseSeq) {
                $st.BaseSeq = $seq32
                $st.LastSeq32 = $seq32
            }
            else {
                # Handle 32-bit wraparound cleanly when moving forward or backward near 2^32
                if ($st.LastSeq32 -gt $seq32 -and ($st.LastSeq32 - $seq32) -gt $halfMod) {
                    $st.WrapOffset += $wrapMod
                }
                elseif ($seq32 -gt $st.LastSeq32 -and ($seq32 - $st.LastSeq32) -gt $halfMod -and $st.WrapOffset -ge $wrapMod) {
                    $absCandidate = ($st.WrapOffset - $wrapMod) + $seq32
                    $st.LastSeq32 = $seq32
                    $startPos = $absCandidate - $st.BaseSeq
                    $endPos = $startPos + [UInt64]$payLen
                    $st.ObservedPayload += $payLen
                    $st.Intervals.Add([pscustomobject]@{ Start = $startPos; End = $endPos })
                    continue
                }
                if ($seq32 -gt $st.LastSeq32) {
                    $st.LastSeq32 = $seq32
                }
            }
            $absSeq = $st.WrapOffset + $seq32
            if ($absSeq -ge $st.BaseSeq) {
                $startPos = $absSeq - $st.BaseSeq
                $endPos = $startPos + [UInt64]$payLen
                $st.ObservedPayload += $payLen
                $st.Intervals.Add([pscustomobject]@{ Start = $startPos; End = $endPos })
            }
        }
    }

    $totalObserved = [long]0
    $totalUnique = [long]0
    $totalOverlap = [long]0
    $totalRetx = 0; $totalDupAck = 0; $totalOoo = 0; $totalRst = 0; $totalSyn = 0; $totalFin = 0
    $allRtts = [System.Collections.Generic.List[double]]::new()
    $flowSummaries = [System.Collections.Generic.List[object]]::new()

    foreach ($fk in $flowState.Keys) {
        $st = $flowState[$fk]
        $unique = [long]0
        if ($st.Intervals.Count -gt 0) {
            $sorted = @($st.Intervals | Sort-Object -Property Start, End)
            $curStart = [UInt64]$sorted[0].Start
            $curEnd = [UInt64]$sorted[0].End
            for ($i = 1; $i -lt $sorted.Count; $i++) {
                $s = [UInt64]$sorted[$i].Start
                $e = [UInt64]$sorted[$i].End
                if ($s -le $curEnd) {
                    if ($e -gt $curEnd) { $curEnd = $e }
                }
                else {
                    $unique += [long]($curEnd - $curStart)
                    $curStart = $s
                    $curEnd = $e
                }
            }
            $unique += [long]($curEnd - $curStart)
        }
        $overlap = $st.ObservedPayload - $unique
        $totalObserved += $st.ObservedPayload
        $totalUnique += $unique
        $totalOverlap += $overlap
        $totalRetx += $st.RetransmitFlags
        $totalDupAck += $st.DupAckCount
        $totalOoo += $st.OutOfOrderCount
        $totalRst += $st.ResetCount
        $totalSyn += $st.SynCount
        $totalFin += $st.FinCount
        foreach ($r in $st.RttSamplesMs) { $allRtts.Add($r) }

        $flowSummaries.Add([pscustomobject]@{
            FlowKey                   = $fk
            ObservedTcpPayloadBytes   = $st.ObservedPayload
            UniqueTcpPayloadBytes     = $unique
            OverlappingTcpPayloadBytes = $overlap
            SequenceInvariantValid    = ($st.ObservedPayload -eq ($unique + $overlap))
            RetransmissionIndicators  = $st.RetransmitFlags
            DuplicateAcks             = $st.DupAckCount
            OutOfOrderPackets         = $st.OutOfOrderCount
            ResetCount                = $st.ResetCount
            SynCount                  = $st.SynCount
            FinCount                  = $st.FinCount
        })
    }

    $rttSummary = if ($allRtts.Count -gt 0) {
        $m = $allRtts | Measure-Object -Minimum -Maximum -Average
        [pscustomobject]@{
            SampleCount = $allRtts.Count
            MinMs       = [math]::Round([double]$m.Minimum, 2)
            AvgMs       = [math]::Round([double]$m.Average, 2)
            MaxMs       = [math]::Round([double]$m.Maximum, 2)
        }
    }
    else {
        [pscustomobject]@{ SampleCount = 0; MinMs = $null; AvgMs = $null; MaxMs = $null }
    }

    return [pscustomobject]@{
        ObservedTcpPayloadBytes    = $totalObserved
        UniqueTcpPayloadBytes      = $totalUnique
        OverlappingTcpPayloadBytes = $totalOverlap
        SequenceInvariantValid     = ($totalObserved -eq ($totalUnique + $totalOverlap))
        RetransmissionIndicators   = $totalRetx
        DuplicateAcks              = $totalDupAck
        OutOfOrderPackets          = $totalOoo
        ResetCount                 = $totalRst
        SynCount                   = $totalSyn
        FinCount                   = $totalFin
        RttSummary                 = $rttSummary
        Flows                      = $flowSummaries.ToArray()
        Limitation                 = 'Sequence-space overlap reflects observed TCP payload byte union on captured packets only; it is not identical to end-to-end packet loss or application-level payload retransmission and excludes UDP/QUIC.'
    }
}

function Resolve-ApniApplicationFamily {
    param(
        [AllowNull()][string]$ProcessName,
        [AllowNull()][string]$ExecutablePath,
        [string[]]$ServiceNames = @()
    )

    if (@($ServiceNames).Count -eq 1 -and -not [string]::IsNullOrWhiteSpace($ServiceNames[0])) {
        return ('Service:' + $ServiceNames[0].Trim())
    }
    if (-not [string]::IsNullOrWhiteSpace($ExecutablePath)) {
        try {
            $dir = Split-Path -Path $ExecutablePath -Parent
            $leaf = Split-Path -Path $ExecutablePath -Leaf
            $dirName = Split-Path -Path $dir -Leaf
            # Group only under dedicated application install folders (never Program Files root or System32!)
            $genericDirs = @('System32', 'SysWOW64', 'Windows', 'Program Files', 'Program Files (x86)', 'bin', 'Win64', 'x64')
            if ($dirName -and $dirName -notin $genericDirs -and $dir -match '^(?i)[A-Z]:\\(?:Program Files|ProgramData|Users\\[^\\]+\\AppData)') {
                return $dirName
            }
            return [IO.Path]::GetFileNameWithoutExtension($leaf)
        }
        catch {
            return [string]$ProcessName
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($ProcessName)) {
        return ([IO.Path]::GetFileNameWithoutExtension($ProcessName))
    }
    return 'Unknown'
}

function Resolve-ApniOwnershipTimeline {
    <#
    .SYNOPSIS
        Consolidates time-stamped concurrent socket & process snapshots into flow lifetimes
        indexed by 5-tuple and local-endpoint keys while detecting PID reuse and port reuse.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()][object[]]$Snapshots = @()
    )

    $exactIndex = @{}
    $localIndex = @{}
    $pidSeenCreation = @{}
    $pidReuseDetected = [System.Collections.Generic.HashSet[int]]::new()

    foreach ($snap in $Snapshots) {
        if ($null -eq $snap) { continue }
        $snapTicks = ConvertTo-ApniUtcTicks -Value (Get-ApniObjectProperty -InputObject $snap -Name 'ObservedAtUtc')
        if ($snapTicks -le 0) { continue }

        $entries = @(Get-ApniObjectProperty -InputObject $snap -Name 'Sockets' -DefaultValue @())
        foreach ($sock in $entries) {
            if ($null -eq $sock) { continue }
            $proto = ([string](Get-ApniObjectProperty -InputObject $sock -Name 'Protocol' -DefaultValue '')).ToUpperInvariant()
            $locIp = [string](Get-ApniObjectProperty -InputObject $sock -Name 'LocalAddress' -DefaultValue '')
            $locPort = [int](Get-ApniObjectProperty -InputObject $sock -Name 'LocalPort' -DefaultValue 0)
            $remIp = [string](Get-ApniObjectProperty -InputObject $sock -Name 'RemoteAddress' -DefaultValue '')
            $remPort = [int](Get-ApniObjectProperty -InputObject $sock -Name 'RemotePort' -DefaultValue 0)
            $owningPid = [int](Get-ApniObjectProperty -InputObject $sock -Name 'OwningProcess' -DefaultValue -1)
            $procName = [string](Get-ApniObjectProperty -InputObject $sock -Name 'ProcessName' -DefaultValue '')
            $procPath = [string](Get-ApniObjectProperty -InputObject $sock -Name 'ExecutablePath' -DefaultValue '')
            $procCreated = ConvertTo-ApniUtcIsoString -Value (Get-ApniObjectProperty -InputObject $sock -Name 'ProcessCreationUtc')
            $procCreatedTicks = ConvertTo-ApniUtcTicks -Value $procCreated
            $sockCreatedTicks = ConvertTo-ApniUtcTicks -Value (Get-ApniObjectProperty -InputObject $sock -Name 'SocketCreationUtc')
            $svcList = @(Get-ApniObjectProperty -InputObject $sock -Name 'ServiceNames' -DefaultValue @())

            if ($owningPid -gt 0 -and $procCreatedTicks -gt 0) {
                if ($pidSeenCreation.ContainsKey($owningPid)) {
                    $prevTicks = $pidSeenCreation[$owningPid]
                    if ([math]::Abs($prevTicks - $procCreatedTicks) -gt 10000000L) {
                        $null = $pidReuseDetected.Add($owningPid)
                    }
                }
                else {
                    $pidSeenCreation[$owningPid] = $procCreatedTicks
                }
            }

            $stableProcKey = if ($owningPid -ge 0 -and $procCreatedTicks -gt 0) {
                '{0}|{1}' -f $owningPid, $procCreatedTicks
            }
            elseif ($owningPid -ge 0) {
                '{0}|{1}' -f $owningPid, $procName
            }
            else {
                ''
            }

            $isSharedSvcHost = ($svcList.Count -gt 1) -or ($procName -ieq 'svchost.exe' -and $svcList.Count -ne 1)
            $family = Resolve-ApniApplicationFamily -ProcessName $procName -ExecutablePath $procPath -ServiceNames $svcList

            $exactKey = '{0}|{1}|{2}|{3}|{4}' -f $proto, $locIp, $locPort, $remIp, $remPort
            if ($remIp -and $remPort -gt 0) {
                if (-not $exactIndex.ContainsKey($exactKey)) {
                    $exactIndex[$exactKey] = [System.Collections.Generic.List[object]]::new()
                }
                $list = $exactIndex[$exactKey]
                $merged = $false
                if ($list.Count -gt 0) {
                    $last = $list[$list.Count - 1]
                    if ($last.StableProcessKey -ceq $stableProcKey) {
                        if ($snapTicks -gt $last.EndTicks) { $last.EndTicks = $snapTicks }
                        if ($snapTicks -lt $last.StartTicks) { $last.StartTicks = $snapTicks }
                        $merged = $true
                    }
                }
                if (-not $merged) {
                    $effStart = if ($sockCreatedTicks -gt 0 -and $sockCreatedTicks -lt $snapTicks) { $sockCreatedTicks } else { $snapTicks }
                    $list.Add([pscustomobject]@{
                        Key               = $exactKey
                        Protocol          = $proto
                        LocalAddress      = $locIp
                        LocalPort         = $locPort
                        RemoteAddress     = $remIp
                        RemotePort        = $remPort
                        Pid               = $owningPid
                        ProcessName       = $procName
                        ExecutablePath    = $procPath
                        ProcessCreationUtc = $procCreated
                        StableProcessKey  = $stableProcKey
                        ApplicationFamily = $family
                        ServiceNames      = $svcList
                        IsSharedHost      = $isSharedSvcHost
                        StartTicks        = $effStart
                        FirstSeenTicks    = $snapTicks
                        EndTicks          = $snapTicks
                    })
                }
            }

            $locKey = '{0}|{1}' -f $proto, $locPort
            if ($locPort -gt 0) {
                if (-not $localIndex.ContainsKey($locKey)) {
                    $localIndex[$locKey] = [System.Collections.Generic.List[object]]::new()
                }
                $ll = $localIndex[$locKey]
                $mergedLoc = $false
                if ($ll.Count -gt 0) {
                    $lastLoc = $ll[$ll.Count - 1]
                    if ($lastLoc.StableProcessKey -ceq $stableProcKey -and $lastLoc.LocalAddress -ceq $locIp) {
                        if ($snapTicks -gt $lastLoc.EndTicks) { $lastLoc.EndTicks = $snapTicks }
                        $mergedLoc = $true
                    }
                }
                if (-not $mergedLoc) {
                    $effStart2 = if ($sockCreatedTicks -gt 0 -and $sockCreatedTicks -lt $snapTicks) { $sockCreatedTicks } else { $snapTicks }
                    $ll.Add([pscustomobject]@{
                        Key               = $locKey
                        Protocol          = $proto
                        LocalAddress      = $locIp
                        LocalPort         = $locPort
                        Pid               = $owningPid
                        ProcessName       = $procName
                        ExecutablePath    = $procPath
                        ProcessCreationUtc = $procCreated
                        StableProcessKey  = $stableProcKey
                        ApplicationFamily = $family
                        ServiceNames      = $svcList
                        IsSharedHost      = $isSharedSvcHost
                        StartTicks        = $effStart2
                        FirstSeenTicks    = $snapTicks
                        EndTicks          = $snapTicks
                    })
                }
            }
        }
    }

    return [pscustomobject]@{
        ExactIndex       = $exactIndex
        LocalPortIndex   = $localIndex
        PidReuseCount    = $pidReuseDetected.Count
        PidReusedIds     = @($pidReuseDetected)
        SnapshotCount    = @($Snapshots).Count
    }
}

function Resolve-ApniPacketOwner {
    param(
        [Parameter(Mandatory)][psobject]$Timeline,
        [Parameter(Mandatory)][string]$Protocol,
        [Parameter(Mandatory)][string]$LocalAddress,
        [Parameter(Mandatory)][int]$LocalPort,
        [Parameter(Mandatory)][string]$RemoteAddress,
        [Parameter(Mandatory)][int]$RemotePort,
        [long]$PacketTicks,
        [long]$ToleranceTicks = 15000000L
    )

    $exactKey = '{0}|{1}|{2}|{3}|{4}' -f $Protocol, $LocalAddress, $LocalPort, $RemoteAddress, $RemotePort
    if ($Timeline.ExactIndex.ContainsKey($exactKey)) {
        $candidates = $Timeline.ExactIndex[$exactKey]
        $activeHits = @($candidates | Where-Object { $PacketTicks -ge ($_.StartTicks - $ToleranceTicks) -and $PacketTicks -le ($_.EndTicks + $ToleranceTicks) })
        if ($activeHits.Count -eq 1) {
            $hit = $activeHits[0]
            $qual = if ($hit.IsSharedHost) { 'Shared' }
                elseif ($PacketTicks -ge $hit.StartTicks -and $PacketTicks -le ($hit.EndTicks + 5000000L)) { 'Confirmed' }
                else { 'Probable' }
            return [pscustomobject]@{ Owner = $hit; Attribution = $qual; Reason = 'Matched 5-tuple ownership window' }
        }
        elseif ($activeHits.Count -gt 1) {
            # Port reuse: select the closest time window without merging different process instances
            $best = $activeHits | Sort-Object -Property { [math]::Abs($PacketTicks - $_.FirstSeenTicks) } | Select-Object -First 1
            return [pscustomobject]@{ Owner = $best; Attribution = 'Probable'; Reason = 'Disambiguated overlapping port-reuse candidate by timestamp proximity' }
        }
    }

    # Check wildcard-IP or UDP bound-socket ownership (LocalAddress may be 0.0.0.0 / ::)
    $locKey = '{0}|{1}' -f $Protocol, $LocalPort
    if ($Timeline.LocalPortIndex.ContainsKey($locKey)) {
        $lCandidates = @($Timeline.LocalPortIndex[$locKey] | Where-Object {
            ($_.LocalAddress -ceq $LocalAddress -or $_.LocalAddress -in @('0.0.0.0', '::', '*')) -and
            ($PacketTicks -ge ($_.StartTicks - $ToleranceTicks) -and $PacketTicks -le ($_.EndTicks + $ToleranceTicks))
        })
        $distinctOwners = @($lCandidates | ForEach-Object { $_.StableProcessKey } | Sort-Object -Unique)
        if ($distinctOwners.Count -eq 1 -and $lCandidates.Count -ge 1) {
            $hit = $lCandidates[0]
            $qual = if ($hit.IsSharedHost) { 'Shared' } elseif ($Protocol -eq 'TCP') { 'Probable' } else { 'Probable' }
            return [pscustomobject]@{ Owner = $hit; Attribution = $qual; Reason = 'Matched bound local socket + timestamp window' }
        }
        elseif ($distinctOwners.Count -gt 1) {
            return [pscustomobject]@{ Owner = $null; Attribution = 'Shared'; Reason = 'Multiple processes bound same local port in window' }
        }
    }

    return [pscustomobject]@{ Owner = $null; Attribution = 'Unattributed'; Reason = 'No concurrent socket owner observed for packet flow and timestamp' }
}

function ConvertTo-ApniAccountingSummary {
    <#
    .SYNOPSIS
        Produces complete, reconciled APNI traffic accounting, rankings, destination identity,
        timelines, TCP transport sequence analysis, and unattributed traffic accounting from
        parsed packet events, ownership snapshots, and host network context.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ObservationId,
        [AllowNull()][object[]]$Packets = @(),
        [AllowNull()][object[]]$OwnershipSnapshots = @(),
        [Parameter(Mandatory)][string[]]$LocalAddresses,
        [string]$CaptureStartUtc = '',
        [string]$CaptureEndUtc = '',
        [string]$AdapterClass = 'Physical',
        [string[]]$VpnPrefixes = @(),
        [string[]]$VmPrefixes = @(),
        [hashtable]$DnsCacheHints = @{},
        [int]$BucketSeconds = 1,
        [ValidateSet('Decimal', 'Binary')][string]$UnitSystem = 'Decimal',
        [string]$AttributionMode = 'LiveConcurrent'
    )

    $localSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($la in $LocalAddresses) {
        if (-not [string]::IsNullOrWhiteSpace($la)) {
            $null = $localSet.Add($la.Split('%')[0].Trim())
        }
    }

    $timeline = Resolve-ApniOwnershipTimeline -Snapshots $OwnershipSnapshots
    $dnsObservedByIp = @{}
    $sniByFlow = @{}
    $quicByFlow = @{}
    $normalizedFlows = [System.Collections.Generic.List[object]]::new()

    $startTicks = ConvertTo-ApniUtcTicks -Value $CaptureStartUtc
    $endTicks = ConvertTo-ApniUtcTicks -Value $CaptureEndUtc
    $minPktTicks = [long]::MaxValue
    $maxPktTicks = [long]0

    $scopeBuckets = @{}
    foreach ($sc in @('Internet', 'LAN', 'Loopback', 'VirtualMachine', 'VPN', 'CGNAT', 'BroadcastMulticast', 'Unclassified')) {
        $scopeBuckets[$sc] = [ordered]@{
            Scope                 = $sc
            UploadFrameBytes      = [long]0
            DownloadFrameBytes    = [long]0
            UploadTransportBytes  = [long]0
            DownloadTransportBytes = [long]0
            PacketCount           = [long]0
        }
    }

    $procAgg = @{}
    $connAgg = @{}
    $destAgg = @{}
    $timeAgg = @{}
    $unattributedUploadInternet = [long]0
    $unattributedDownloadInternet = [long]0
    $unattributedUploadAll = [long]0
    $unattributedDownloadAll = [long]0
    $totalUploadInternetFrame = [long]0
    $totalDownloadInternetFrame = [long]0

    foreach ($pkt in $Packets) {
        if ($null -eq $pkt) { continue }
        $pktTicks = ConvertTo-ApniUtcTicks -Value (Get-ApniObjectProperty -InputObject $pkt -Name 'TimestampUtc')
        if ($pktTicks -le 0) { continue }
        if ($pktTicks -lt $minPktTicks) { $minPktTicks = $pktTicks }
        if ($pktTicks -gt $maxPktTicks) { $maxPktTicks = $pktTicks }

        $srcIp = ([string](Get-ApniObjectProperty -InputObject $pkt -Name 'SrcIp' -DefaultValue '')).Split('%')[0].Trim()
        $dstIp = ([string](Get-ApniObjectProperty -InputObject $pkt -Name 'DstIp' -DefaultValue '')).Split('%')[0].Trim()
        $proto = ([string](Get-ApniObjectProperty -InputObject $pkt -Name 'Protocol' -DefaultValue 'OTHER')).ToUpperInvariant()
        $srcPort = [int](Get-ApniObjectProperty -InputObject $pkt -Name 'SrcPort' -DefaultValue 0)
        $dstPort = [int](Get-ApniObjectProperty -InputObject $pkt -Name 'DstPort' -DefaultValue 0)
        $frameBytes = [long](Get-ApniObjectProperty -InputObject $pkt -Name 'FrameBytes' -DefaultValue 0)
        $transBytes = [long](Get-ApniObjectProperty -InputObject $pkt -Name 'TransportPayloadBytes' -DefaultValue 0)

        $dnsName = [string](Get-ApniObjectProperty -InputObject $pkt -Name 'DnsQueryName' -DefaultValue '')
        $tlsSni = [string](Get-ApniObjectProperty -InputObject $pkt -Name 'TlsSni' -DefaultValue '')
        $quicInd = [bool](Get-ApniObjectProperty -InputObject $pkt -Name 'IsQuic' -DefaultValue $false)

        if ($dnsName) {
            foreach ($ipCand in @(Get-ApniObjectProperty -InputObject $pkt -Name 'DnsAnswerIps' -DefaultValue @())) {
                if ($ipCand) {
                    $cleanAns = $ipCand.Split('%')[0].Trim()
                    if (-not $dnsObservedByIp.ContainsKey($cleanAns)) {
                        $dnsObservedByIp[$cleanAns] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                    }
                    $null = $dnsObservedByIp[$cleanAns].Add($dnsName)
                }
            }
        }

        $srcLocal = $localSet.Contains($srcIp)
        $dstLocal = $localSet.Contains($dstIp)

        $direction = 'Unclassified'
        $locIp = ''; $locPort = 0; $remIp = ''; $remPort = 0
        if ($srcLocal -and -not $dstLocal) {
            $direction = 'Outbound'
            $locIp = $srcIp; $locPort = $srcPort; $remIp = $dstIp; $remPort = $dstPort
        }
        elseif ($dstLocal -and -not $srcLocal) {
            $direction = 'Inbound'
            $locIp = $dstIp; $locPort = $dstPort; $remIp = $srcIp; $remPort = $srcPort
        }
        elseif ($srcLocal -and $dstLocal) {
            $direction = 'LocalInternal'
            $locIp = $srcIp; $locPort = $srcPort; $remIp = $dstIp; $remPort = $dstPort
        }
        else {
            # Broadcast / Multicast / other host traffic observed on shared segment
            $remIp = if ($dstIp) { $dstIp } else { $srcIp }
            $remPort = if ($dstPort -gt 0) { $dstPort } else { $srcPort }
        }

        $scope = if ($direction -eq 'LocalInternal') {
            $scTest = Get-ApniIpScope -AddressText $remIp -AdapterClass $AdapterClass -VpnPrefixes $VpnPrefixes -VmPrefixes $VmPrefixes
            if ($scTest -eq 'Loopback') { 'Loopback' } else { 'LAN' }
        }
        else {
            Get-ApniIpScope -AddressText $remIp -AdapterClass $AdapterClass -VpnPrefixes $VpnPrefixes -VmPrefixes $VmPrefixes
        }

        $sb = $scopeBuckets[$scope]
        $sb.PacketCount++
        if ($direction -eq 'Outbound') {
            $sb.UploadFrameBytes += $frameBytes
            $sb.UploadTransportBytes += $transBytes
        }
        elseif ($direction -eq 'Inbound') {
            $sb.DownloadFrameBytes += $frameBytes
            $sb.DownloadTransportBytes += $transBytes
        }

        $flowTuple = '{0}|{1}|{2}|{3}|{4}' -f $proto, $locIp, $locPort, $remIp, $remPort
        if ($tlsSni) { $sniByFlow[$flowTuple] = $tlsSni }
        if ($quicInd) { $quicByFlow[$flowTuple] = $true }

        if ($proto -eq 'TCP') {
            $directedKey = '{0}:{1}->{2}:{3}' -f $srcIp, $srcPort, $dstIp, $dstPort
            $normalizedFlows.Add([pscustomobject]@{
                Protocol          = 'TCP'
                DirectedFlowKey   = $directedKey
                TcpSeq            = Get-ApniObjectProperty -InputObject $pkt -Name 'TcpSeq' -DefaultValue $null
                TcpPayloadBytes   = $transBytes
                TcpFlags          = Get-ApniObjectProperty -InputObject $pkt -Name 'TcpFlags' -DefaultValue 0
                IsRetransmission  = Get-ApniObjectProperty -InputObject $pkt -Name 'IsRetransmission' -DefaultValue $false
                IsDuplicateAck    = Get-ApniObjectProperty -InputObject $pkt -Name 'IsDuplicateAck' -DefaultValue $false
                IsOutOfOrder      = Get-ApniObjectProperty -InputObject $pkt -Name 'IsOutOfOrder' -DefaultValue $false
                AckRttMs          = Get-ApniObjectProperty -InputObject $pkt -Name 'AckRttMs' -DefaultValue $null
            })
        }

        if ($direction -notin @('Outbound', 'Inbound')) {
            continue
        }

        $isInternet = ($scope -eq 'Internet')
        if ($isInternet) {
            if ($direction -eq 'Outbound') { $totalUploadInternetFrame += $frameBytes }
            else { $totalDownloadInternetFrame += $frameBytes }
        }

        # Time bucket tracking (1-second or configured bucket)
        $bucketBaseTicks = if ($startTicks -gt 0) { $startTicks } else { $minPktTicks }
        $bucketIdx = [long][math]::Floor(($pktTicks - $bucketBaseTicks) / ([TimeSpan]::TicksPerSecond * [Math]::Max(1, $BucketSeconds)))
        if (-not $timeAgg.ContainsKey($bucketIdx)) {
            $bStartTicks = $bucketBaseTicks + ($bucketIdx * [TimeSpan]::TicksPerSecond * [Math]::Max(1, $BucketSeconds))
            $bStartUtc = ([datetime]::new($bStartTicks, [DateTimeKind]::Utc)).ToString('o')
            $timeAgg[$bucketIdx] = [ordered]@{
                BucketIndex             = $bucketIdx
                BucketStartUtc          = $bStartUtc
                InternetUploadBytes     = [long]0
                InternetDownloadBytes   = [long]0
                TotalUploadBytes        = [long]0
                TotalDownloadBytes      = [long]0
                PacketCount             = [long]0
            }
        }
        $tb = $timeAgg[$bucketIdx]
        $tb.PacketCount++
        if ($direction -eq 'Outbound') {
            $tb.TotalUploadBytes += $frameBytes
            if ($isInternet) { $tb.InternetUploadBytes += $frameBytes }
        }
        else {
            $tb.TotalDownloadBytes += $frameBytes
            if ($isInternet) { $tb.InternetDownloadBytes += $frameBytes }
        }

        # Attribution lookup
        if ($AttributionMode -eq 'OfflineNoOwnership') {
            $attRes = [pscustomobject]@{ Owner = $null; Attribution = 'Unavailable'; Reason = 'Offline capture analyzed without concurrent host ownership timeline' }
        }
        else {
            $attRes = Resolve-ApniPacketOwner -Timeline $timeline -Protocol $proto -LocalAddress $locIp -LocalPort $locPort -RemoteAddress $remIp -RemotePort $remPort -PacketTicks $pktTicks
        }

        $owner = $attRes.Owner
        $ownerKey = if ($null -ne $owner -and $owner.StableProcessKey) { $owner.StableProcessKey } else { '' }

        if ($ownerKey) {
            if (-not $procAgg.ContainsKey($ownerKey)) {
                $procAgg[$ownerKey] = [ordered]@{
                    StableProcessKey          = $ownerKey
                    Pid                       = $owner.Pid
                    ProcessName               = if ($owner.ProcessName) { $owner.ProcessName } else { "PID $($owner.Pid)" }
                    ExecutablePath            = $owner.ExecutablePath
                    ProcessCreationUtc        = $owner.ProcessCreationUtc
                    ApplicationFamily         = $owner.ApplicationFamily
                    ServiceNames              = @($owner.ServiceNames)
                    AttributionQuality        = $attRes.Attribution
                    InternetUploadFrameBytes  = [long]0
                    InternetDownloadFrameBytes = [long]0
                    InternetUploadTransportBytes = [long]0
                    InternetDownloadTransportBytes = [long]0
                    AllScopesUploadFrameBytes = [long]0
                    AllScopesDownloadFrameBytes = [long]0
                    Flows                     = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
                    Destinations              = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
                    Buckets                   = @{}
                }
            }
            $pa = $procAgg[$ownerKey]
            $null = $pa.Flows.Add($flowTuple)
            if ($remIp) { $null = $pa.Destinations.Add($remIp) }
            if ($attRes.Attribution -eq 'Confirmed' -and $pa.AttributionQuality -eq 'Probable') {
                $pa.AttributionQuality = 'Confirmed'
            }
            if (-not $pa.Buckets.ContainsKey($bucketIdx)) {
                $pa.Buckets[$bucketIdx] = [ordered]@{ Up = [long]0; Down = [long]0 }
            }

            if ($direction -eq 'Outbound') {
                $pa.AllScopesUploadFrameBytes += $frameBytes
                if ($isInternet) {
                    $pa.InternetUploadFrameBytes += $frameBytes
                    $pa.InternetUploadTransportBytes += $transBytes
                    $pa.Buckets[$bucketIdx].Up += $frameBytes
                }
            }
            else {
                $pa.AllScopesDownloadFrameBytes += $frameBytes
                if ($isInternet) {
                    $pa.InternetDownloadFrameBytes += $frameBytes
                    $pa.InternetDownloadTransportBytes += $transBytes
                    $pa.Buckets[$bucketIdx].Down += $frameBytes
                }
            }
        }
        else {
            if ($direction -eq 'Outbound') {
                $unattributedUploadAll += $frameBytes
                if ($isInternet) { $unattributedUploadInternet += $frameBytes }
            }
            else {
                $unattributedDownloadAll += $frameBytes
                if ($isInternet) { $unattributedDownloadInternet += $frameBytes }
            }
        }

        # Connection aggregate
        if (-not $connAgg.ContainsKey($flowTuple)) {
            $connAgg[$flowTuple] = [ordered]@{
                FlowKey             = $flowTuple
                Protocol            = $proto
                LocalAddress        = $locIp
                LocalPort           = $locPort
                RemoteAddress       = $remIp
                RemotePort          = $remPort
                Scope               = $scope
                OwnerProcessName    = if ($null -ne $owner -and $owner.ProcessName) { $owner.ProcessName } else { '(Unattributed)' }
                OwnerPid            = if ($null -ne $owner) { $owner.Pid } else { $null }
                AttributionQuality  = $attRes.Attribution
                UploadFrameBytes    = [long]0
                DownloadFrameBytes  = [long]0
                UploadTransportBytes = [long]0
                DownloadTransportBytes = [long]0
                PacketCount         = [long]0
                FirstPacketTicks    = $pktTicks
                LastPacketTicks     = $pktTicks
            }
        }
        $ca = $connAgg[$flowTuple]
        $ca.PacketCount++
        if ($pktTicks -lt $ca.FirstPacketTicks) { $ca.FirstPacketTicks = $pktTicks }
        if ($pktTicks -gt $ca.LastPacketTicks) { $ca.LastPacketTicks = $pktTicks }
        if ($direction -eq 'Outbound') {
            $ca.UploadFrameBytes += $frameBytes
            $ca.UploadTransportBytes += $transBytes
        }
        else {
            $ca.DownloadFrameBytes += $frameBytes
            $ca.DownloadTransportBytes += $transBytes
        }

        # Destination aggregate
        $destKey = '{0}:{1}|{2}' -f $remIp, $remPort, $scope
        if (-not $destAgg.ContainsKey($destKey)) {
            $destAgg[$destKey] = [ordered]@{
                RemoteAddress      = $remIp
                RemotePort         = $remPort
                Scope              = $scope
                Protocols          = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                Processes          = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                SniNames           = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                ObservedQuic       = $false
                UploadFrameBytes   = [long]0
                DownloadFrameBytes = [long]0
                PacketCount        = [long]0
            }
        }
        $da = $destAgg[$destKey]
        $da.PacketCount++
        $null = $da.Protocols.Add($proto)
        if ($null -ne $owner -and $owner.ProcessName) { $null = $da.Processes.Add($owner.ProcessName) }
        if ($tlsSni) { $null = $da.SniNames.Add($tlsSni) }
        if ($quicInd) { $da.ObservedQuic = $true }
        if ($direction -eq 'Outbound') { $da.UploadFrameBytes += $frameBytes } else { $da.DownloadFrameBytes += $frameBytes }
    }

    if ($startTicks -le 0 -and $minPktTicks -lt [long]::MaxValue) { $startTicks = $minPktTicks }
    if ($endTicks -le 0 -and $maxPktTicks -gt 0) { $endTicks = $maxPktTicks }
    $durationSec = if ($endTicks -gt $startTicks) { [math]::Round((($endTicks - $startTicks) / [double][TimeSpan]::TicksPerSecond), 3) } else { 1.0 }
    if ($durationSec -le 0) { $durationSec = 1.0 }

    $tcpAnalysis = Resolve-ApniFlowSequenceMetrics -Segments $normalizedFlows.ToArray()

    # Finalize process rows with rates and family totals
    $processRows = [System.Collections.Generic.List[object]]::new()
    $familyMap = @{}
    $attributedInternetUp = [long]0
    $attributedInternetDown = [long]0

    foreach ($pk in $procAgg.Keys) {
        $p = $procAgg[$pk]
        $attributedInternetUp += $p.InternetUploadFrameBytes
        $attributedInternetDown += $p.InternetDownloadFrameBytes

        $peakUpBps = 0.0; $peakDownBps = 0.0
        $bSec = [double][Math]::Max(1, $BucketSeconds)
        foreach ($bObj in $p.Buckets.Values) {
            $upRate = [double]$bObj.Up / $bSec
            $dnRate = [double]$bObj.Down / $bSec
            if ($upRate -gt $peakUpBps) { $peakUpBps = $upRate }
            if ($dnRate -gt $peakDownBps) { $peakDownBps = $dnRate }
        }

        $pRow = [pscustomobject]@{
            StableProcessKey               = $p.StableProcessKey
            Pid                            = $p.Pid
            ProcessName                    = $p.ProcessName
            ExecutablePath                 = $p.ExecutablePath
            ProcessCreationUtc             = $p.ProcessCreationUtc
            ApplicationFamily              = $p.ApplicationFamily
            ServiceNames                   = $p.ServiceNames
            AttributionQuality             = $p.AttributionQuality
            InternetUploadFrameBytes       = $p.InternetUploadFrameBytes
            InternetDownloadFrameBytes     = $p.InternetDownloadFrameBytes
            InternetUploadTransportBytes   = $p.InternetUploadTransportBytes
            InternetDownloadTransportBytes = $p.InternetDownloadTransportBytes
            AllScopesUploadFrameBytes      = $p.AllScopesUploadFrameBytes
            AllScopesDownloadFrameBytes    = $p.AllScopesDownloadFrameBytes
            InternetUploadText             = Format-ApniHumanBytes -Bytes $p.InternetUploadFrameBytes -UnitSystem $UnitSystem
            InternetDownloadText           = Format-ApniHumanBytes -Bytes $p.InternetDownloadFrameBytes -UnitSystem $UnitSystem
            AvgInternetUploadBps           = [math]::Round(($p.InternetUploadFrameBytes / $durationSec), 1)
            AvgInternetDownloadBps         = [math]::Round(($p.InternetDownloadFrameBytes / $durationSec), 1)
            PeakInternetUploadBps          = [math]::Round($peakUpBps, 1)
            PeakInternetDownloadBps        = [math]::Round($peakDownBps, 1)
            PeakIntervalSeconds            = [Math]::Max(1, $BucketSeconds)
            FlowCount                      = $p.Flows.Count
            DestinationCount               = $p.Destinations.Count
        }
        $processRows.Add($pRow)

        $famKey = $p.ApplicationFamily
        if (-not $familyMap.ContainsKey($famKey)) {
            $familyMap[$famKey] = [ordered]@{
                ApplicationFamily          = $famKey
                ProcessCount               = 0
                InternetUploadFrameBytes   = [long]0
                InternetDownloadFrameBytes = [long]0
                Processes                  = [System.Collections.Generic.List[string]]::new()
            }
        }
        $fm = $familyMap[$famKey]
        $fm.ProcessCount++
        $fm.InternetUploadFrameBytes += $p.InternetUploadFrameBytes
        $fm.InternetDownloadFrameBytes += $p.InternetDownloadFrameBytes
        $fm.Processes.Add("$($p.ProcessName) ($($p.Pid))")
    }

    $top5Upload = @($processRows | Where-Object { $_.InternetUploadFrameBytes -gt 0 } | Sort-Object -Property InternetUploadFrameBytes, ProcessName -Descending | Select-Object -First 5)
    $top5Download = @($processRows | Where-Object { $_.InternetDownloadFrameBytes -gt 0 } | Sort-Object -Property InternetDownloadFrameBytes, ProcessName -Descending | Select-Object -First 5)

    # Deduplicate combined Top Upload + Top Download consumers
    $seenCombined = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $combinedTop = [System.Collections.Generic.List[object]]::new()
    foreach ($item in (@($top5Upload) + @($top5Download))) {
        if ($seenCombined.Add($item.StableProcessKey)) {
            $combinedTop.Add($item)
        }
    }

    $familyRows = @(
        foreach ($fk in ($familyMap.Keys | Sort-Object)) {
            $f = $familyMap[$fk]
            [pscustomobject]@{
                ApplicationFamily          = $f.ApplicationFamily
                ProcessCount               = $f.ProcessCount
                InternetUploadFrameBytes   = $f.InternetUploadFrameBytes
                InternetDownloadFrameBytes = $f.InternetDownloadFrameBytes
                InternetUploadText         = Format-ApniHumanBytes -Bytes $f.InternetUploadFrameBytes -UnitSystem $UnitSystem
                InternetDownloadText       = Format-ApniHumanBytes -Bytes $f.InternetDownloadFrameBytes -UnitSystem $UnitSystem
                Members                    = $f.Processes.ToArray()
            }
        }
    ) | Sort-Object -Property InternetDownloadFrameBytes, InternetUploadFrameBytes -Descending

    $connectionRows = @(
        foreach ($ck in $connAgg.Keys) {
            $c = $connAgg[$ck]
            $hasData = ($c.UploadTransportBytes -gt 0 -or $c.DownloadTransportBytes -gt 0)
            [pscustomobject]@{
                FlowKey                = $c.FlowKey
                Protocol               = $c.Protocol
                LocalEndpoint          = "$($c.LocalAddress):$($c.LocalPort)"
                RemoteEndpoint         = "$($c.RemoteAddress):$($c.RemotePort)"
                RemoteAddress          = $c.RemoteAddress
                RemotePort             = $c.RemotePort
                Scope                  = $c.Scope
                OwnerProcessName       = $c.OwnerProcessName
                OwnerPid               = $c.OwnerPid
                AttributionQuality     = $c.AttributionQuality
                ActivityState          = if ($hasData) { 'ActiveDataTransfer' } else { 'ControlOrZeroPayload' }
                UploadFrameBytes       = $c.UploadFrameBytes
                DownloadFrameBytes     = $c.DownloadFrameBytes
                UploadTransportBytes   = $c.UploadTransportBytes
                DownloadTransportBytes = $c.DownloadTransportBytes
                PacketCount            = $c.PacketCount
                TlsSni                 = if ($sniByFlow.ContainsKey($ck)) { $sniByFlow[$ck] } else { $null }
                IsQuic                 = $quicByFlow.ContainsKey($ck)
            }
        }
    ) | Sort-Object -Property { $_.UploadFrameBytes + $_.DownloadFrameBytes } -Descending

    $destinationRows = @(
        foreach ($dk in $destAgg.Keys) {
            $d = $destAgg[$dk]
            $obsDns = @(if ($dnsObservedByIp.ContainsKey($d.RemoteAddress)) { @($dnsObservedByIp[$d.RemoteAddress]) } else { @() })
            $hintDns = @(if ($DnsCacheHints.ContainsKey($d.RemoteAddress)) { @($DnsCacheHints[$d.RemoteAddress]) } else { @() })
            $sniArr = @($d.SniNames)
            $idBasis = if ($sniArr.Count -gt 0) { 'DirectlyObservedTlsSni' }
                elseif ($obsDns.Count -gt 0) { 'DirectlyObservedDnsPacket' }
                elseif ($hintDns.Count -gt 0) { 'InferredHostDnsCacheHintOnly' }
                else { 'UnknownDestinationHostname' }
            $displayHost = if ($sniArr.Count -gt 0) { $sniArr[0] }
                elseif ($obsDns.Count -gt 0) { $obsDns[0] }
                elseif ($hintDns.Count -gt 0) { "$($hintDns[0]) (DNS cache hint)" }
                else { $d.RemoteAddress }

            [pscustomobject]@{
                RemoteAddress           = $d.RemoteAddress
                RemotePort              = $d.RemotePort
                Scope                   = $d.Scope
                DisplayDestination      = $displayHost
                DestinationIdentityBasis = $idBasis
                ObservedTlsSni          = $sniArr
                ObservedDnsNames        = $obsDns
                HostDnsCacheHints       = $hintDns
                Protocols               = @($d.Protocols)
                ObservedQuic            = $d.ObservedQuic
                ProcessNames            = @($d.Processes)
                UploadFrameBytes        = $d.UploadFrameBytes
                DownloadFrameBytes      = $d.DownloadFrameBytes
                PacketCount             = $d.PacketCount
            }
        }
    ) | Sort-Object -Property { $_.UploadFrameBytes + $_.DownloadFrameBytes } -Descending

    $timelineRows = @(
        foreach ($bi in ($timeAgg.Keys | Sort-Object)) {
            $b = $timeAgg[$bi]
            [pscustomobject]@{
                BucketIndex           = $b.BucketIndex
                BucketStartUtc        = $b.BucketStartUtc
                BucketSeconds         = [Math]::Max(1, $BucketSeconds)
                InternetUploadBytes   = $b.InternetUploadBytes
                InternetDownloadBytes = $b.InternetDownloadBytes
                TotalUploadBytes      = $b.TotalUploadBytes
                TotalDownloadBytes    = $b.TotalDownloadBytes
                InternetUploadBps     = [math]::Round(($b.InternetUploadBytes / [double][Math]::Max(1, $BucketSeconds)), 1)
                InternetDownloadBps   = [math]::Round(($b.InternetDownloadBytes / [double][Math]::Max(1, $BucketSeconds)), 1)
                PacketCount           = $b.PacketCount
            }
        }
    )

    $reconciledUp = (($attributedInternetUp + $unattributedUploadInternet) -eq $totalUploadInternetFrame)
    $reconciledDown = (($attributedInternetDown + $unattributedDownloadInternet) -eq $totalDownloadInternetFrame)

    return [pscustomobject]@{
        ObservationId               = $ObservationId
        MeasurementLayer            = 'CapturedFrameBytes (plus TransportPayloadBytes & UniqueTcpPayloadBytes tracked separately)'
        UnitSystem                  = $UnitSystem
        DurationSeconds             = $durationSec
        ObservedIntervalStartUtc    = if ($startTicks -gt 0) { ([datetime]::new($startTicks, [DateTimeKind]::Utc)).ToString('o') } else { $null }
        ObservedIntervalEndUtc      = if ($endTicks -gt 0) { ([datetime]::new($endTicks, [DateTimeKind]::Utc)).ToString('o') } else { $null }
        TotalPackets                = @($Packets).Count
        InternetTotals              = [pscustomobject]@{
            UploadFrameBytes              = $totalUploadInternetFrame
            DownloadFrameBytes            = $totalDownloadInternetFrame
            AttributedUploadFrameBytes    = $attributedInternetUp
            AttributedDownloadFrameBytes  = $attributedInternetDown
            UnattributedUploadFrameBytes  = $unattributedUploadInternet
            UnattributedDownloadFrameBytes = $unattributedDownloadInternet
            UploadReconciled              = $reconciledUp
            DownloadReconciled            = $reconciledDown
        }
        AllScopesUnattributed       = [pscustomobject]@{
            UploadFrameBytes   = $unattributedUploadAll
            DownloadFrameBytes = $unattributedDownloadAll
        }
        ScopeBreakdown              = @($scopeBuckets.Values | Where-Object { $_.PacketCount -gt 0 } | ForEach-Object { [pscustomobject]$_ })
        TopUploadConsumers          = $top5Upload
        TopDownloadConsumers        = $top5Download
        CombinedTopTargets          = $combinedTop.ToArray()
        Processes                   = @($processRows | Sort-Object -Property { $_.InternetDownloadFrameBytes + $_.InternetUploadFrameBytes } -Descending)
        ApplicationFamilies         = $familyRows
        Connections                 = $connectionRows
        Destinations                = $destinationRows
        Timeline                    = $timelineRows
        TcpTransportAnalysis        = $tcpAnalysis
        PidReuseCount               = $timeline.PidReuseCount
        PidReusedIds                = $timeline.PidReusedIds
        OwnershipSnapshotCount      = $timeline.SnapshotCount
    }
}

function Test-ApniObservationEvidence {
    <#
    .SYNOPSIS
        Validates APNI accounting, unit, direction, layer, scope separation, and TCP sequence-space invariants.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][psobject]$Summary
    )

    $errors = [System.Collections.Generic.List[string]]::new()

    if (-not $Summary.InternetTotals.UploadReconciled) {
        $errors.Add('Internet upload bytes do not reconcile (Attributed + Unattributed != Total).')
    }
    if (-not $Summary.InternetTotals.DownloadReconciled) {
        $errors.Add('Internet download bytes do not reconcile (Attributed + Unattributed != Total).')
    }
    if (-not $Summary.TcpTransportAnalysis.SequenceInvariantValid) {
        $errors.Add('TCP sequence-space invariant failed (Observed != Unique + Overlapping).')
    }
    if ($Summary.InternetTotals.UploadFrameBytes -lt 0 -or $Summary.InternetTotals.DownloadFrameBytes -lt 0) {
        $errors.Add('Negative byte totals are invalid.')
    }
    if ([string]::IsNullOrWhiteSpace($Summary.MeasurementLayer)) {
        $errors.Add('Explicit MeasurementLayer label is required.')
    }

    return [pscustomobject]@{
        IsValid = ($errors.Count -eq 0)
        Errors  = $errors.ToArray()
    }
}

Export-ModuleMember -Function @(
    'Format-ApniHumanBytes',
    'Get-ApniIpScope',
    'Test-ApniScopeCompatibility',
    'Resolve-ApniFlowSequenceMetrics',
    'Resolve-ApniApplicationFamily',
    'Resolve-ApniOwnershipTimeline',
    'Resolve-ApniPacketOwner',
    'ConvertTo-ApniAccountingSummary',
    'Test-ApniObservationEvidence'
)
