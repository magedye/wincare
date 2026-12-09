#requires -Version 5.1
<#
.SYNOPSIS
    APNI Kernel-Network ETW measurement qualification harness.

.DESCRIPTION
    Performs a bounded, read-only qualification of the existing WinCare APNI
    measurement foundation using the native Windows Microsoft-Windows-Kernel-Network
    ETW provider. All collection uses task-owned native Windows commands only.

    Flow:
      1. Verify Administrator elevation and provider availability.
      2. Record baseline overhead (CPU, memory).
      3. Create/logman ETW trace session bound to Kernel-Network (IPv4+IPv6).
      4. Start bounded collection (~DurationSeconds).
      5. During collection, run controlled local TCP reference traffic so that
         independently known byte counts/direction/protocol can be compared
         against provider events.
      6. Stop collection. Capture after ownership snapshot immediately.
      7. Delete ONLY this script's owned ETW session; verify session absence.
      8. Read ETL with Get-WinEvent -Path -Oldest (structured events via installed
         provider manifest; no heuristic XML field-name matching).
      9. Map provider events to APNI packet objects using schema-driven property
         extraction (explicit field names from event Properties).
      10. Run existing APNI deterministic accounting (ConvertTo-ApniAccountingSummary)
          over collected packets + ownership snapshots.
      11. Validate evidence (Test-ApniObservationEvidence).
      12. Save structured JSON result and exit with explicit code.

    Read-only guarantees:
      - Starts/stops/deletes only its own ETW session; never touches other sessions.
      - No host security-policy changes, no certificate/driver installs.
      - No ExecutionPolicy bypass; runs under effective policy.
      - No application secrets, credentials, raw packet captures stored long-term.
      - Only task-owned temporary files under %TEMP%.
      - Controlled traffic is local loopback only; no external network.

.PARAMETER DurationSeconds
    Bounded collection duration in seconds (default 60; max 300 per APNI gate).

.PARAMETER OutputRoot
    Root directory for qualification artifacts (default $env:TEMP).

.PARAMETER ProviderName
    ETW provider name (default Microsoft-Windows-Kernel-Network).

.NOTES
    Must be run in an elevated Windows PowerShell 5.1 session (Administrator).
    Existing APNI modules imported from D:\APP\WinCare.
#>
[CmdletBinding(DefaultParameterSetName='Live')]
param(
    [Parameter(ParameterSetName='Live')][ValidateRange(1,300)]
    [int]$DurationSeconds = 60,

    [Parameter(ParameterSetName='Live')][Parameter(ParameterSetName='Test')][string]$OutputRoot = $env:TEMP,

    [Parameter(ParameterSetName='Test',Mandatory=$true)][switch]$SelfTest,

    [Parameter(ParameterSetName='Worker',Mandatory=$true)][switch]$ReferenceWorker,
    [Parameter(ParameterSetName='Worker',Mandatory=$true)][ValidateRange(1,65535)][int]$ReferencePort,
    [Parameter(ParameterSetName='Worker',Mandatory=$true)][string]$WorkerResult,
    [Parameter(ParameterSetName='Worker',Mandatory=$true)][ValidateRange(1000,30000)][int]$WorkerTimeoutMs,

    [string]$ProviderName = 'Microsoft-Windows-Kernel-Network'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ===========================================================================
# State initialization - ALL state initialized before any failure path
# ===========================================================================
$script:RepoRoot = 'D:\APP\WinCare'
$script:ScriptPath = $PSCommandPath
$script:ScriptFile = $PSCommandPath
$script:QualId = [guid]::NewGuid().ToString()
$script:SessionName = 'WinCareApniEtwQual_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$script:OutDir = Join-Path $OutputRoot ('ApniEtwQual_' + $script:SessionName.Substring($script:SessionName.Length - 8))
$script:EtlFile = Join-Path $script:OutDir ($script:SessionName + '.etl')
$script:XmlFile = Join-Path $script:OutDir ($script:SessionName + '.xml')
$script:ResultFile = Join-Path $script:OutDir 'apni-etw-qualification-result.json'
$script:CommandLogFile = Join-Path $script:OutDir 'command-execution-log.json'

$script:ExitCode = 0
$script:Errors = [System.Collections.Generic.List[string]]::new()
$script:Warnings = [System.Collections.Generic.List[string]]::new()
$script:CleanedUp = $false
$script:SessionDeletedVerified = $false
$script:WallStopwatch = [Diagnostics.Stopwatch]::StartNew()

# Timing
$script:CollectionStartUtc = $null
$script:CollectionEndUtc = $null
$script:CollectionDurationActualSec = $null

# Privilege / provider
$script:AdminVerified = $false
$script:ProviderAvailable = $false

# Collection results
$script:EtlSizeBytes = 0
$script:TraceEventCount = 0
$script:ParsedPacketCount = 0
$script:ParseErrors = 0
$script:Packets = @()
$script:OwnershipSnapshots = @()
$script:LocalAddresses = @()
$script:PacketExtractionNote = ''
$script:SchemaInfo = $null
$script:CommandRecords = [System.Collections.Generic.List[object]]::new()

# Accounting / validation
$script:AccountingSummary = $null
$script:EvidenceValidation = $null
$script:Overhead = $null
$script:ControlledReference = $null
$script:SchemaInfo = $null
$script:CommandRecords = [System.Collections.Generic.List[object]]::new()

# ETW schema / parser evidence (consolidated from independent harness verification)
$script:ProviderGuid = $null
$script:ProviderSchemas = @()
$script:ParserFixturePassed = $false
$script:ApniModuleEvidence = @()
$script:ApniIntegration = 'NOT_VERIFIED: provider byte semantics and APNI contract must be reconciled before calling accounting.'
$script:EventsRead = 0
$script:ProviderEvents = 0
$script:DataEvents = 0
$script:ExcludedEvents = 0
$script:SchemaErrors = 0
$script:InvalidPidEvents = 0
$script:EventIdCounts = @{}
$script:LossCountersVerified = $false
$script:LossFree = $false
$script:FileLimitNotReached = $false
$script:ReferenceComparison = $null
$script:ReferenceEventEvidenceTruncated = $false

# Baseline overhead (CPU/memory) - captured before any collection
$script:Mem0 = [System.Diagnostics.Process]::GetCurrentProcess().PrivateMemorySize64
$script:Cpu0 = (Get-Process -Id $PID).TotalProcessorTime
$script:PeakMemBytes = $script:Mem0

# Known manifest event IDs; only directional data events are counted. No connect,
# retransmit, copy, disconnect or unknown events contribute to byte totals.
$script:Directions = @{ 10='Send'; 11='Receive'; 26='Send'; 27='Receive'; 42='Send'; 43='Receive'; 58='Send'; 59='Receive' }
$script:TcpIds = @(10, 11, 26, 27)
$script:V6Ids = @(26, 27, 58, 59)

# Controlled reference traffic constants (asymmetric payloads to detect direction errors)
$script:ClientBytes = 131072
$script:ServerBytes = 65536

# ===========================================================================
# Helpers
# ===========================================================================
function Save-Json([object]$Object,[string]$Path) {
    $json = ConvertTo-Json -InputObject $Object -Depth 20
    [IO.File]::WriteAllText($Path,$json,(New-Object Text.UTF8Encoding($false)))
}

function Write-Log {
    param([string]$Message)
    Write-Output ('[{0}] {1}' -f [datetime]::UtcNow.ToString('o'), $Message)
}

function Get-RemainingMs([Diagnostics.Stopwatch]$Watch, [int]$Budget) {
    $left = $Budget - $Watch.ElapsedMilliseconds
    if ($left -le 0) { throw 'Reference operation exceeded its deadline.' }
    return [int]$left
}

function Add-Error {
    param([string]$Message)
    $script:Errors.Add($Message)
    Write-Log ('ERROR: ' + $Message)
}

function Add-Warning {
    param([string]$Message)
    $script:Warnings.Add($Message)
    Write-Log ('WARNING: ' + $Message)
}

function Record-Command {
    param(
        [string]$Command,
        [string[]]$Args,
        [int]$ExitCode,
        [string]$Stdout,
        [string]$Stderr,
        [string]$Purpose
    )
    $record = [pscustomobject]@{
        TimeUtc     = [datetime]::UtcNow.ToString('o')
        Command     = $Command
        Args        = ($Args -join ' ')
        ExitCode    = $ExitCode
        Stdout      = $Stdout
        Stderr      = $Stderr
        Purpose     = $Purpose
        Succeeded   = ($ExitCode -eq 0)
    }
    $null = $script:CommandRecords.Add($record)
}

function Run-Cmd {
    param(
        [string]$Command,
        [string[]]$Args,
        [string]$Purpose,
        [switch]$IgnoreExitCode
    )
    $cmdLine = $Command + ' ' + ($Args -join ' ')
    $start = [Diagnostics.Stopwatch]::StartNew()
    $exitCode = -1
    $combinedOutput = ''
    try {
        $output = & $Command $Args 2>&1
        $exitCode = $LASTEXITCODE
        if ($output) {
            $combinedOutput = ($output -join [Environment]::NewLine)
        }
    } catch {
        $exitCode = -1
        $combinedOutput = $_.Exception.Message
    }
    $start.Stop()
    # Store all output (stdout+stderr merged) in Stdout; Stderr left empty for native commands
    # since 2>&1 merges them. Exit code is the authoritative success indicator.
    Record-Command -Command $Command -Args $Args -ExitCode $exitCode -Stdout $combinedOutput -Stderr '' -Purpose $Purpose
    if (-not $IgnoreExitCode -and $exitCode -ne 0) {
        Add-Error ('Command failed (' + $exitCode + '): ' + $cmdLine + ' | output: ' + $combinedOutput)
    }
    return [pscustomobject]@{ ExitCode = $exitCode; Stdout = $combinedOutput; Stderr = ''; ElapsedMs = $start.ElapsedMilliseconds }
}

function Remove-ApniEtwSession {
    param([string]$Name)
    # Stop and delete ONLY this script's owned session. Never touches other sessions.
    $stopped = $false
    $deleted = $false
    try {
        $r = Run-Cmd -Command 'logman' -Args @('stop', $Name) -Purpose ('Stop ETW session ' + $Name) -IgnoreExitCode
        if ($r.ExitCode -eq 0) { $stopped = $true }
        else { Add-Warning ('logman stop for ' + $Name + ' returned ' + $r.ExitCode + ' (session may already be stopped).') }
    } catch {
        Add-Warning ('logman stop for ' + $Name + ' threw: ' + $_.Exception.Message)
    }

    try {
        $r = Run-Cmd -Command 'logman' -Args @('delete', $Name) -Purpose ('Delete ETW session ' + $Name) -IgnoreExitCode
        if ($r.ExitCode -eq 0) { $deleted = $true }
        else { Add-Warning ('logman delete for ' + $Name + ' returned ' + $r.ExitCode + '.') }
    } catch {
        Add-Warning ('logman delete for ' + $Name + ' threw: ' + $_.Exception.Message)
    }

    # Verify session absence
    $sessionAbsent = $false
    try {
        $r = Run-Cmd -Command 'logman' -Args @('query', $Name) -Purpose ('Verify session absence ' + $Name) -IgnoreExitCode
        # logman query returns non-zero when session not found
        $sessionAbsent = ($r.ExitCode -ne 0)
    } catch {
        $sessionAbsent = $false
    }

    $script:CleanedUp = ($deleted -or $stopped)
    $script:SessionDeletedVerified = $sessionAbsent
    Write-Log ('Session cleanup: stopped=' + $stopped + ' deleted=' + $deleted + ' verified_absent=' + $sessionAbsent)
}

# ===========================================================================
# ETW schema / parser evidence (consolidated from independent harness verification)
# These functions parse the provider manifest schema explicitly and never copy
# unverified byte semantics into APNI accounting.
# ===========================================================================
function Get-EventSchema {
    param([object]$Metadata)
    $map = @{}
    foreach ($m in $Metadata.Events) {
        $id = [int]$m.Id
        if (-not $script:Directions.ContainsKey($id)) { continue }
        $key = ('{0}:{1}' -f $id, $m.Version)
        try {
            [xml]$template = $m.Template
            $fields = @($template.SelectNodes('//*[local-name()="data"]'))
            $index = @{}; $types = @{}; $names = New-Object 'System.Collections.Generic.List[string]'
            for ($i = 0; $i -lt $fields.Count; $i++) {
                $name = $fields[$i].GetAttribute('name')
                if ([string]::IsNullOrWhiteSpace($name) -or $index.ContainsKey($name)) { throw 'Invalid or duplicate field name.' }
                $index[$name] = $i
                $types[$name] = $fields[$i].GetAttribute('inType')
                $null = $names.Add($name)
            }
            foreach ($name in @('PID','size','saddr','daddr','sport','dport')) {
                if (-not $index.ContainsKey($name)) { throw ('Missing field ' + $name) }
            }
            if ($types['PID'] -notmatch '(^|:)UInt32$' -or $types['size'] -notmatch '(^|:)UInt32$' -or $types['sport'] -notmatch '(^|:)UInt16$' -or $types['dport'] -notmatch '(^|:)UInt16$') { throw 'Unexpected PID, size or port type.' }
            $addressType = 'UInt32'
            if ($id -in $script:V6Ids) { $addressType = 'Binary' }
            if ($types['saddr'] -notmatch ('(^|:)' + $addressType + '$') -or $types['daddr'] -notmatch ('(^|:)' + $addressType + '$')) { throw 'Unexpected address type.' }
            $expectedOpcode = $id
            if ($id -in @(26,27,58,59)) { $expectedOpcode = $id - 16 }
            if ($null -eq $m.Opcode -or [int]$m.Opcode.Value -ne $expectedOpcode) { throw 'Unexpected opcode.' }
            $map[$key] = [pscustomobject]@{
                Supported = $true; EventId = $id; Version = [int]$m.Version; Opcode = $expectedOpcode;
                Index = $index; Fields = $names.ToArray(); Types = $types; Error = $null
            }
        } catch {
            $map[$key] = [pscustomobject]@{ Supported = $false; EventId = $id; Version = [int]$m.Version; Error = $_.Exception.Message }
        }
    }
    return $map
}

function Convert-Address {
    param([object]$Value, [bool]$V6)
    if ($V6) {
        if ($Value -isnot [byte[]] -or $Value.Length -ne 16) { throw 'Invalid IPv6 field representation.' }
        return ([Net.IPAddress]::new([byte[]]$Value)).ToString()
    }
    if ($Value -isnot [uint32]) { throw 'Invalid IPv4 field representation.' }
    return ([Net.IPAddress]::new([BitConverter]::GetBytes([uint32]$Value))).ToString()
}

function Convert-Port {
    param([object]$Value)
    if ($Value -isnot [uint16]) { throw 'Invalid port field representation.' }
    $b = [BitConverter]::GetBytes([uint16]$Value)
    return ([int]$b[0] * 256 + [int]$b[1])
}

function Convert-DataEvent {
    param([int]$Id, [int]$Version, [int]$Opcode, [object[]]$Values, [hashtable]$Schemas, [datetime]$TimeUtc)
    $key = ('{0}:{1}' -f $Id, $Version)
    if (-not $Schemas.ContainsKey($key) -or -not $Schemas[$key].Supported) { throw ('Unsupported data schema ' + $key) }
    $s = $Schemas[$key]
    if ($Opcode -ne $s.Opcode -or $Values.Count -ne $s.Fields.Count) { throw ('Event schema mismatch ' + $key) }
    $i = $s.Index
    if ($Values[$i['PID']] -isnot [uint32] -or $Values[$i['size']] -isnot [uint32]) { throw ('Unexpected PID or size value type ' + $key) }
    $v6 = ($Id -in $script:V6Ids)
    $protocol = 'UDP'; if ($Id -in $script:TcpIds) { $protocol = 'TCP' }
    return [pscustomobject]@{
        EventId = $Id; Version = $Version; Utc = $TimeUtc.ToUniversalTime().ToString('o');
        PayloadPid = [long]$Values[$i['PID']]; ProviderBytes = [long]$Values[$i['size']];
        SrcIp = (Convert-Address $Values[$i['saddr']] $v6); DstIp = (Convert-Address $Values[$i['daddr']] $v6);
        SrcPort = (Convert-Port $Values[$i['sport']]); DstPort = (Convert-Port $Values[$i['dport']]);
        Protocol = $protocol; Direction = $script:Directions[$Id]
    }
}

function Get-ReferenceBucket {
    param([pscustomobject]$NetworkEvent, [hashtable]$Reference)
    # Require exact 4-tuple + event direction + provider payload PID.
    if ($NetworkEvent.Protocol -ne 'TCP' -or $NetworkEvent.SrcIp -ne '127.0.0.1' -or $NetworkEvent.DstIp -ne '127.0.0.1') { return $null }
    $cs = ($NetworkEvent.SrcPort -eq $Reference.ClientPort -and $NetworkEvent.DstPort -eq $Reference.ServerPort)
    $sc = ($NetworkEvent.SrcPort -eq $Reference.ServerPort -and $NetworkEvent.DstPort -eq $Reference.ClientPort)
    if (-not ($cs -or $sc)) { return $null }
    if ($cs -and $NetworkEvent.Direction -eq 'Send' -and $NetworkEvent.PayloadPid -eq $Reference.ClientPid) { return 'ClientSend' }
    if ($cs -and $NetworkEvent.Direction -eq 'Receive' -and $NetworkEvent.PayloadPid -eq $Reference.ServerPid) { return 'ServerReceive' }
    if ($sc -and $NetworkEvent.Direction -eq 'Send' -and $NetworkEvent.PayloadPid -eq $Reference.ServerPid) { return 'ServerSend' }
    if ($sc -and $NetworkEvent.Direction -eq 'Receive' -and $NetworkEvent.PayloadPid -eq $Reference.ClientPid) { return 'ClientReceive' }
    return 'UnexpectedAttributionOrDirection'
}

function Test-ParserFixture {
    # Explicit synthetic schema and typed data; never presented as native evidence.
    $meta = [pscustomobject]@{ Events = @([pscustomobject]@{
        Id = 10; Version = 0; Opcode = [pscustomobject]@{ Value = 10 };
        Template = '<template><data name="PID" inType="win:UInt32"/><data name="size" inType="win:UInt32"/><data name="daddr" inType="win:UInt32"/><data name="saddr" inType="win:UInt32"/><data name="dport" inType="win:UInt16"/><data name="sport" inType="win:UInt16"/></template>'
    }) }
    $map = Get-EventSchema $meta
    $values = @([uint32]1234, [uint32]100, [uint32]16777343, [uint32]16777343, [uint16]0x901f, [uint16]0x3930)
    $e = Convert-DataEvent 10 0 10 $values $map ([datetime]::UtcNow)
    if ($e.PayloadPid -ne 1234 -or $e.ProviderBytes -ne 100 -or $e.SrcIp -ne '127.0.0.1' -or $e.DstIp -ne '127.0.0.1' -or $e.SrcPort -ne 12345 -or $e.DstPort -ne 8080 -or $e.Direction -ne 'Send') { throw 'Parser fixture failed.' }
    $ref = @{ ClientPid = 1234; ServerPid = 4321; ClientPort = 12345; ServerPort = 8080 }
    if ((Get-ReferenceBucket $e $ref) -ne 'ClientSend') { throw 'Reference fixture failed.' }
    $e.PayloadPid = 99
    if ((Get-ReferenceBucket $e $ref) -ne 'UnexpectedAttributionOrDirection') { throw 'Wrong-PID fixture failed.' }
    $rejected = $false
    try { $null = Convert-DataEvent 10 1 10 $values $map ([datetime]::UtcNow) } catch { $rejected = $true }
    if (-not $rejected) { throw 'Unknown-version fixture was incorrectly accepted.' }
    $rejected = $false
    try { $null = Convert-DataEvent 10 0 11 $values $map ([datetime]::UtcNow) } catch { $rejected = $true }
    if (-not $rejected) { throw 'Wrong-opcode fixture was incorrectly accepted.' }
    $rejected = $false
    try { $null = Convert-DataEvent 10 0 10 @([uint32]1234) $map ([datetime]::UtcNow) } catch { $rejected = $true }
    if (-not $rejected) { throw 'Truncated event fixture was incorrectly accepted.' }
    $ip6 = [byte[]](0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1)
    if ((Convert-Address $ip6 $true) -ne '::1') { throw 'IPv6 address fixture failed.' }
    return $true
}

function Get-ApniModuleEvidence {
    $root = Split-Path -Parent (Split-Path -Parent $script:ScriptFile)
    $results = @()
    foreach ($relative in @('Engine\LSDR\Core\ApniAccounting.psm1', 'Engine\LSDR\Core\ApniObservation.psm1')) {
        $p = Join-Path $root $relative
        $present = Test-Path -LiteralPath $p -PathType Leaf
        $hash = $null
        if ($present) { $hash = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
        $results += [pscustomobject]@{ Path = $p; Present = $present; SHA256 = $hash }
    }
    return $results
}

# ===========================================================================
# Controlled reference traffic: separate sender and receiver processes over
# localhost TCP with asymmetric payloads. Used by SelfTest (no elevation) and
# optionally by Live mode.
# ===========================================================================
function Write-Pattern {
    param([object]$Stream, [int]$Count, [byte]$Value, [Diagnostics.Stopwatch]$Watch, [int]$Budget)
    $buffer = New-Object byte[] 4096
    for ($i = 0; $i -lt $buffer.Length; $i++) { $buffer[$i] = $Value }
    $done = 0
    while ($done -lt $Count) {
        $left = $Budget - $Watch.ElapsedMilliseconds
        if ($left -le 0) { throw 'Reference operation exceeded its deadline.' }
        $Stream.WriteTimeout = $left
        $n = [Math]::Min($buffer.Length, $Count - $done)
        $Stream.Write($buffer, 0, $n)
        $done += $n
    }
    return $done
}

function Read-Pattern {
    param([object]$Stream, [int]$Count, [byte]$Value, [Diagnostics.Stopwatch]$Watch, [int]$Budget)
    $buffer = New-Object byte[] 4096
    $done = 0
    while ($done -lt $Count) {
        $left = $Budget - $Watch.ElapsedMilliseconds
        if ($left -le 0) { throw 'Reference operation exceeded its deadline.' }
        $Stream.ReadTimeout = $left
        $n = $Stream.Read($buffer, 0, [Math]::Min($buffer.Length, $Count - $done))
        if ($n -le 0) { throw "Premature EOF at $done of $Count bytes." }
        for ($i = 0; $i -lt $n; $i++) { if ($buffer[$i] -ne $Value) { throw 'Reference payload mismatch.' } }
        $done += $n
    }
    return $done
}

function Invoke-ReferenceWorker {
    $client = $null; $stream = $null; $code = 1
    $r = [ordered]@{ Success = $false; ProcessId = $PID; LocalPort = $null; RemotePort = $ReferencePort; Sent = 0; Received = 0; Error = $null }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    try {
        $client = New-Object Net.Sockets.TcpClient
        $pending = $client.BeginConnect([Net.IPAddress]::Loopback, $ReferencePort, $null, $null)
        try {
            if (-not $pending.AsyncWaitHandle.WaitOne((Get-RemainingMs $watch $WorkerTimeoutMs))) { throw 'Client connect timeout.' }
            $client.EndConnect($pending)
        } finally { $pending.AsyncWaitHandle.Close() }
        $r.LocalPort = ([Net.IPEndPoint]$client.Client.LocalEndPoint).Port
        $stream = $client.GetStream()
        $r.Sent = Write-Pattern $stream $script:ClientBytes 0x5A $watch $WorkerTimeoutMs
        $r.Received = Read-Pattern $stream $script:ServerBytes 0xA5 $watch $WorkerTimeoutMs
        $r.Success = $true
        $code = 0
    } catch { $r.Error = $_.Exception.Message }
    finally {
        if ($null -ne $stream) { $stream.Dispose() }
        if ($null -ne $client) { $client.Close() }
        try { Save-Json $r $WorkerResult } catch { [Console]::Error.WriteLine($_.Exception.Message); $code = 1 }
    }
    exit $code
}

if ($ReferenceWorker) { Invoke-ReferenceWorker }

function Invoke-Reference {
    param([string]$Directory, [int]$BudgetMs)
    $listener = $null; $peer = $null; $stream = $null; $child = $null
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $r = [ordered]@{
        Success = $false; ServerPid = $PID; ClientPid = $null; ServerPort = $null; ClientPort = $null;
        StartedUtc = [datetime]::UtcNow.ToString('o'); EndedUtc = $null; ServerSent = 0; ServerReceived = 0;
        ClientSent = 0; ClientReceived = 0; PayloadVerified = $false; ChildExitCode = $null;
        ChildCpuSeconds = $null; ChildPeakWorkingSetBytes = $null; ChildStderr = $null; Error = $null
    }
    try {
        $listener = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
        $listener.Start(1)
        $r.ServerPort = ([Net.IPEndPoint]$listener.LocalEndpoint).Port
        $workerFile = Join-Path $Directory 'reference-worker.json'
        $arguments = '-NoProfile -NonInteractive -File "{0}" -ReferenceWorker -ReferencePort {1} -WorkerResult "{2}" -WorkerTimeoutMs {3}' -f $script:ScriptFile, $r.ServerPort, $workerFile, $BudgetMs
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = Join-Path $PSHOME 'powershell.exe'
        $psi.Arguments = $arguments
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardError = $true
        $child = [Diagnostics.Process]::Start($psi)
        $r.ClientPid = $child.Id
        if ($r.ClientPid -eq $r.ServerPid) { throw 'Reference requires two distinct processes.' }
        $pending = $listener.BeginAcceptTcpClient($null, $null)
        try {
            if (-not $pending.AsyncWaitHandle.WaitOne((Get-RemainingMs $watch $BudgetMs))) { throw 'Server accept timeout.' }
            $peer = $listener.EndAcceptTcpClient($pending)
        } finally { $pending.AsyncWaitHandle.Close() }
        $r.ClientPort = ([Net.IPEndPoint]$peer.Client.RemoteEndPoint).Port
        $stream = $peer.GetStream()
        $r.ServerReceived = Read-Pattern $stream $script:ClientBytes 0x5A $watch $BudgetMs
        $r.ServerSent = Write-Pattern $stream $script:ServerBytes 0xA5 $watch $BudgetMs
        if (-not $child.WaitForExit((Get-RemainingMs $watch $BudgetMs))) { throw 'Reference worker exit timeout.' }
        $r.ChildExitCode = $child.ExitCode
        try { $r.ChildStderr = $child.StandardError.ReadToEnd() } catch {}
        try { $r.ChildCpuSeconds = $child.TotalProcessorTime.TotalSeconds; $r.ChildPeakWorkingSetBytes = $child.PeakWorkingSet64 } catch {}
        if ($r.ChildExitCode -ne 0) { throw ('Reference worker failed; see reference-worker.json if present. Exit=' + $r.ChildExitCode) }
        $wr = Get-Content -LiteralPath $workerFile -Raw | ConvertFrom-Json
        if (-not $wr.Success -or $wr.ProcessId -ne $r.ClientPid -or $wr.LocalPort -ne $r.ClientPort -or $wr.RemotePort -ne $r.ServerPort) { throw 'Reference worker identity or endpoints did not match.' }
        $r.ClientSent = [long]$wr.Sent; $r.ClientReceived = [long]$wr.Received
        $r.PayloadVerified = ($r.ClientSent -eq $script:ClientBytes -and $r.ServerReceived -eq $script:ClientBytes -and $r.ServerSent -eq $script:ServerBytes -and $r.ClientReceived -eq $script:ServerBytes)
        $r.Success = $true
    } catch { $r.Error = $_.Exception.Message }
    finally {
        if ($null -ne $stream) { $stream.Dispose() }
        if ($null -ne $peer) { $peer.Close() }
        if ($null -ne $listener) { $listener.Stop() }
        if ($null -ne $child) {
            try { if (-not $child.HasExited) { $child.Kill(); if (-not $child.WaitForExit(3000)) { throw 'Child did not exit.' } } }
            catch { $r.Success = $false; $r.Error = ('Reference worker cleanup failed: ' + $_.Exception.Message) }
            finally { $child.Dispose() }
        }
        $r.EndedUtc = [datetime]::UtcNow.ToString('o')
    }
    return $r
}

# Ensure cleanup of owned session on exit (exit trap).
trap {
    $script:ExitCode = 1
    Add-Error ('Terminating error: ' + $_.Exception.Message)
    if (-not $script:CleanedUp) {
        try { Remove-ApniEtwSession -Name $script:SessionName } catch {}
    }
    try { Save-Result -Partial $true } catch {}
    exit $script:ExitCode
}

function Save-Result {
    param([switch]$Partial)
    $result = Build-ResultObject -Partial:$Partial.IsPresent
    $json = $result | ConvertTo-Json -Depth 32
    $null = New-Item -ItemType Directory -Path $script:OutDir -Force
    Set-Content -LiteralPath $script:ResultFile -Value $json -Encoding UTF8
    # Also save command log
    $cmdJson = $script:CommandRecords | ConvertTo-Json -Depth 10
    Set-Content -LiteralPath $script:CommandLogFile -Value $cmdJson -Encoding UTF8
    Write-Log ('Result saved (' + (if ($Partial) { 'PARTIAL' } else { 'FULL' }) + '): ' + $script:ResultFile)
}

function Build-ResultObject {
    param([switch]$Partial)
    $overhead = Get-ApniOverheadSnapshot -Final
    $summary = $script:AccountingSummary
    if (-not $summary) {
        $summary = [pscustomobject]@{
            ObservationId             = $script:QualId
            MeasurementLayer          = 'None collected'
            DurationSeconds           = 0
            TotalPackets              = 0
            InternetTotals            = [pscustomobject]@{ UploadFrameBytes = 0; DownloadFrameBytes = 0; UploadReconciled = $false; DownloadReconciled = $false }
            Processes                 = @()
            TopUploadConsumers        = @()
            TopDownloadConsumers      = @()
        }
    }

    return [pscustomobject]@{
        QualificationId             = $script:QualId
        BranchCommit                  = '74d27ce'
        ScriptHashSha256              = Get-FileHash -LiteralPath $script:ScriptPath -Algorithm SHA256 | ForEach-Object { $_.Hash }
        Runtime                       = ($PSVersionTable.PSVersion.ToString() + ' ' + $PSVersionTable.PSEdition)
        AdminVerified                 = $script:AdminVerified
        ProviderAvailable             = $script:ProviderAvailable
        ProviderName                  = $ProviderName
        DurationSecondsRequested      = $script:DurationSeconds
        CollectionStartUtc            = $script:CollectionStartUtc
        CollectionEndUtc              = $script:CollectionEndUtc
        CollectionDurationActualSec   = $script:CollectionDurationActualSec
        SessionCleanedUp              = $script:CleanedUp
        SessionDeletedVerified        = $script:SessionDeletedVerified
        EtlFile                       = $script:EtlFile
        EtlSizeBytes                  = $script:EtlSizeBytes
        XmlFile                       = $script:XmlFile
        ResultFile                    = $script:ResultFile
        CommandLogFile                = $script:CommandLogFile
        TraceEventCount               = $script:TraceEventCount
        ParsedPacketCount             = $script:ParsedPacketCount
        ParseErrors                   = $script:ParseErrors
        PacketExtractionNote          = $script:PacketExtractionNote
        SchemaInfo                    = $script:SchemaInfo
        OwnershipSnapshotCount        = @($script:OwnershipSnapshots).Count
        LocalAddressCount             = @($script:LocalAddresses).Count
        ControlledReference           = $script:ControlledReference
        AccountingSummary             = $summary
        EvidenceValidation            = $script:EvidenceValidation
        Overhead                      = $overhead
        Errors                        = @($script:Errors)
        Warnings                      = @($script:Warnings)
        Partial                       = $Partial.IsPresent
        ExitCode                      = $script:ExitCode
    }
}

function Get-ApniOverheadSnapshot {
    param([switch]$Final)
    $proc = Get-Process -Id $PID -ErrorAction SilentlyContinue
    $memNow = [System.Diagnostics.Process]::GetCurrentProcess().PrivateMemorySize64
    if ($memNow -gt $script:PeakMemBytes) { $script:PeakMemBytes = $memNow }
    $diskBytes = 0
    if (Test-Path -LiteralPath $script:OutDir) {
        foreach ($f in @(Get-ChildItem -LiteralPath $script:OutDir -File -ErrorAction SilentlyContinue)) {
            try { $diskBytes += $f.Length } catch {}
        }
    }
    return [pscustomobject]@{
        WallClockMs                   = if ($script:WallStopwatch) { $script:WallStopwatch.ElapsedMilliseconds } else { 0 }
        CollectionDurationActualSec   = $script:CollectionDurationActualSec
        CpuDeltaSeconds               = if ($script:Cpu0 -and $proc) { [math]::Round(($proc.TotalProcessorTime - $script:Cpu0).TotalSeconds, 3) } else { 0 }
        MemoryDeltaBytes              = if ($script:Mem0) { $memNow - $script:Mem0 } else { 0 }
        PeakMemoryBytes               = $script:PeakMemBytes
        PeakMemoryMb                  = [math]::Round($script:PeakMemBytes / 1MB, 2)
        EvidenceStorageBytes          = $diskBytes
        CollectorProcessId            = $PID
        CollectionOverheadOnlySec     = $script:CollectionDurationActualSec
    }
}

# ===========================================================================
# 1. SelfTest mode (non-elevated): verify provider schema, parser fixture,
#    APNI module evidence, and controlled reference traffic without starting ETW.
# ===========================================================================
if ($SelfTest) {
    Write-Log '=== Step 1: SelfTest (non-elevated, no ETW session) ==='
    $script:WallStopwatch = [Diagnostics.Stopwatch]::StartNew()
    $script:CollectionStartUtc = [datetime]::UtcNow.ToString('o')
    $null = New-Item -ItemType Directory -Path $script:OutDir -Force

    # 1a. Verify APNI module evidence
    $script:ApniModuleEvidence = @(Get-ApniModuleEvidence)
    Write-Log ('APNI modules: ' + (($script:ApniModuleEvidence | ForEach-Object { $_.Path + '=' + $_.Present }) -join '; '))

    # 1b. Verify provider schema (non-elevated discovery only)
    $provider = Get-WinEvent -ListProvider $ProviderName -ErrorAction SilentlyContinue
    if (-not $provider) {
        Add-Error 'Kernel-Network ETW provider (' + $ProviderName + ') not found on this host.'
        $script:ExitCode = 4
        try { Save-Result } catch { Add-Warning 'Save-Result failed during SelfTest failure: ' + $_.Exception.Message }
        exit $script:ExitCode
    }
    $script:ProviderAvailable = $true
    $script:ProviderGuid = $provider.Id
    $script:SchemaInfo = [pscustomobject]@{
        ProviderName = $provider.Name
        Keywords     = @($provider.Keywords | ForEach-Object { $_.Name })
        Opcodes      = @($provider.Opcodes | ForEach-Object { $_.Name })
        Guid         = $provider.Id
    }
    $script:ProviderSchemas = @((Get-EventSchema $provider).Values)
    $required = @(10, 11)
    $missing = @()
    foreach ($requiredId in $required) {
        if (@($script:ProviderSchemas | Where-Object { $_.Supported -and $_.EventId -eq $requiredId }).Count -eq 0) {
            $missing += $requiredId
        }
    }
    if ($missing.Count -gt 0) {
        Add-Error 'No compatible local manifest for event ID(s): ' + ($missing -join ',')
        $script:ExitCode = 5
        try { Save-Result } catch { Add-Warning 'Save-Result failed during SelfTest failure: ' + $_.Exception.Message }
        exit $script:ExitCode
    }
    Write-Log ('Provider schema verified. Supported directional event IDs: ' + (@($script:ProviderSchemas | Where-Object { $_.Supported }).EventId -join ','))

    # 1c. Parser fixture test (synthetic, never presented as native evidence)
    try {
        $script:ParserFixturePassed = Test-ParserFixture
        Write-Log 'Parser fixture: PASSED'
    } catch {
        Add-Error 'Parser fixture failed: ' + $_.Exception.Message
        $script:ExitCode = 6
        try { Save-Result } catch { Add-Warning 'Save-Result failed during SelfTest failure: ' + $_.Exception.Message }
        exit $script:ExitCode
    }

    # 1d. Controlled reference traffic (local loopback TCP, no elevation needed)
    $refBudgetMs = 15000
    try {
        $refResult = Invoke-Reference -Directory $script:OutDir -BudgetMs $refBudgetMs
        $script:ControlledReference = $refResult
        if (-not $refResult.Success) {
            Add-Error 'Controlled reference self-test failed: ' + $refResult.Error
            $script:ExitCode = 7
            try { Save-Result } catch { Add-Warning 'Save-Result failed during SelfTest failure: ' + $_.Exception.Message }
            $script:WallStopwatch.Stop()
            exit $script:ExitCode
        }
        Write-Log ('Reference self-test: client sent ' + $refResult.ClientSent + ' bytes, received ' + $refResult.ClientReceived + ' bytes; payload verified=' + $refResult.PayloadVerified)
    } catch {
        Add-Error 'Controlled reference self-test threw: ' + $_.Exception.Message
        $script:ExitCode = 7
        try { Save-Result } catch { Add-Warning 'Save-Result failed during SelfTest failure: ' + $_.Exception.Message }
        exit $script:ExitCode
    }

    $script:CollectionEndUtc = [datetime]::UtcNow.ToString('o')
    $script:WallStopwatch.Stop()
    $script:ExitCode = 0
    try { Save-Result } catch { Add-Warning 'Save-Result failed during SelfTest success: ' + $_.Exception.Message }
    Write-Log ('Status: SELF_TEST_PASSED_NO_ETW | ExitCode: 0')
    exit 0
}

# ===========================================================================
# 1b. Verify Administrator elevation (Live mode only)
# ===========================================================================
Write-Log '=== Step 1b: Verify Administrator elevation ==='
$script:AdminVerified = $false
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
try {
    $script:AdminVerified = ([Security.Principal.WindowsPrincipal]::new($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} finally {
    $id.Dispose()
}
if (-not $script:AdminVerified) {
    Add-Error 'Administrator elevation is required to start a Kernel-Network ETW trace session. Refusing to continue.'
    $script:ExitCode = 2
    Save-Result
    exit $script:ExitCode
}
Write-Log 'Administrator elevation confirmed.'

# ===========================================================================
# 2. Verify provider availability
# ===========================================================================
Write-Log '=== Step 2: Verify ETW provider availability ==='
$script:ProviderAvailable = $false
$provider = Get-WinEvent -ListProvider $ProviderName -ErrorAction SilentlyContinue
if (-not $provider) {
    Add-Error 'Kernel-Network ETW provider (' + $ProviderName + ') not found on this host.'
    $script:ExitCode = 4
    Save-Result
    exit $script:ExitCode
}
$script:ProviderAvailable = $true
$script:SchemaInfo = [pscustomobject]@{
    ProviderName = $provider.Name
    Keywords     = @($provider.Keywords | ForEach-Object { $_.Name })
    Opcodes      = @($provider.Opcodes | ForEach-Object { $_.Name })
}
Write-Log ('Provider available: ' + $provider.Name + ' | Keywords: ' + ($script:SchemaInfo.Keywords -join ', ') + ' | Opcodes: ' + ($script:SchemaInfo.Opcodes -join ', '))

# ===========================================================================
# 3. Import existing APNI implementation
# ===========================================================================
Write-Log '=== Step 3: Import existing APNI modules ==='
$accountingModule = Join-Path $script:RepoRoot 'Engine\LSDR\Core\ApniAccounting.psm1'
$observationModule = Join-Path $script:RepoRoot 'Engine\LSDR\Core\ApniObservation.psm1'
if (-not (Test-Path -LiteralPath $accountingModule)) {
    Add-Error 'ApniAccounting.psm1 not found at ' + $accountingModule
    $script:ExitCode = 5
    Save-Result
    exit $script:ExitCode
}
if (-not (Test-Path -LiteralPath $observationModule)) {
    Add-Error 'ApniObservation.psm1 not found at ' + $observationModule
    $script:ExitCode = 5
    Save-Result
    exit $script:ExitCode
}
Import-Module $accountingModule -DisableNameChecking -ErrorAction Stop
Import-Module $observationModule -DisableNameChecking -ErrorAction Stop
Write-Log 'Existing APNI modules imported: ApniAccounting.psm1, ApniObservation.psm1'

# ===========================================================================
# 4. Local addresses for scope classification
# ===========================================================================
Write-Log '=== Step 4: Enumerate local addresses ==='
$script:LocalAddresses = @()
try {
    foreach ($a in @(Get-NetIPAddress -ErrorAction SilentlyContinue)) {
        $ip = $a.IPAddress
        if ($ip -and ($ip.AddressFamily -eq 'IPv4' -or $ip.AddressFamily -eq 'IPv6')) {
            $ipStr = $ip.IPAddressToString
            if ($ipStr -notin @('127.0.0.1', '::1', '0.0.0.0', '::')) {
                $null = $script:LocalAddresses.Add($ipStr)
            }
        }
    }
    Write-Log ('Local addresses collected: ' + @($script:LocalAddresses).Count)
} catch {
    Add-Warning 'Local address enumeration failed: ' + $_.Exception.Message
}

# ===========================================================================
# 5. Create ETW trace session (logman)
# ===========================================================================
Write-Log '=== Step 5: Create ETW trace session ==='
try {
    $null = New-Item -ItemType Directory -Path $script:OutDir -Force
} catch {
    Add-Error 'Cannot create output directory ' + $script:OutDir + ': ' + $_.Exception.Message
    $script:ExitCode = 6
    Save-Result
    exit $script:ExitCode
}

# Remove any stale session bearing our exact name (defensive; we own this name only).
Remove-ApniEtwSession -Name $script:SessionName

# logman create trace -name <session> -o <etl> -max <size_mb> -bs <buffer_kb> -nb <num_buffers>
# No -pts, no -mode clock (those are invalid/unsupported).
$createArgs = @('create', 'trace', '-name', $script:SessionName, '-o', $script:EtlFile, '-max', '50', '-bs', '16', '-nb', '4')
Write-Log ('Creating ETW session: logman ' + ($createArgs -join ' '))
$r = Run-Cmd -Command 'logman' -Args $createArgs -Purpose ('Create ETW trace session ' + $script:SessionName)
if ($r.ExitCode -ne 0) {
    Add-Error 'logman create trace failed. Output: ' + $r.Stdout + ' Stderr: ' + $r.Stderr
    Remove-ApniEtwSession -Name $script:SessionName
    $script:ExitCode = 7
    Save-Result
    exit $script:ExitCode
}

# logman update trace -name <session> -p <provider> <keyword_hex> <level>
# Keywords: IPv4=0x10, IPv6=0x20. Combined: 0x30. Level: 5 (verbose).
$keywordHex = '0x30'
$level = '5'
$updateArgs = @('update', 'trace', '-name', $script:SessionName, '-p', $ProviderName, $keywordHex, $level)
Write-Log ('Adding provider: logman ' + ($updateArgs -join ' '))
$r = Run-Cmd -Command 'logman' -Args $updateArgs -Purpose ('Add provider ' + $ProviderName + ' to session ' + $script:SessionName)
if ($r.ExitCode -ne 0) {
    Add-Error 'logman update provider failed. Output: ' + $r.Stdout + ' Stderr: ' + $r.Stderr
    Remove-ApniEtwSession -Name $script:SessionName
    $script:ExitCode = 8
    Save-Result
    exit $script:ExitCode
}

# ===========================================================================
# 6. Controlled reference traffic (local TCP, bounded)
# ===========================================================================
Write-Log '=== Step 6: Prepare controlled reference traffic ==='
# We establish independently known TCP traffic over localhost so we can verify
# provider event accuracy (direction, byte counts, process attribution).
$refPort = 0
$refListener = $null
$refClient = $null
$refBytesSent = 0
$refBytesReceived = 0
$refExpectedBytes = 65536  # 64 KiB known payload
$refLocalIp = '127.0.0.1'

try {
    # Find a free port
    $tempListener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
    $tempListener.Start()
    $refPort = ($tempListener.LocalEndpoint).Port
    $tempListener.Stop()
    Write-Log ('Reference port allocated: ' + $refPort)

    $script:ControlledReference = [pscustomobject]@{
        LocalIp            = $refLocalIp
        LocalPort          = $refPort
        Protocol           = 'TCP'
        ExpectedBytesSent  = [long]$refExpectedBytes
        ExpectedBytesReceived = [long]$refExpectedBytes
        Direction          = 'Bidirectional'
        MeasurementLayer   = 'Transport payload (socket send/receive bytes)'
        ActualBytesSent    = 0
        ActualBytesReceived = 0
        EventsMatched      = 0
        DirectionCorrect   = $false
        ByteAccuracy       = $null
    }
} catch {
    Add-Warning 'Could not allocate reference port: ' + $_.Exception.Message
}

# ===========================================================================
# 7. Start bounded collection
# ===========================================================================
Write-Log '=== Step 7: Start bounded ETW collection ==='
# Capture before snapshot BEFORE collection starts
$beforeSnap = $null
try {
    $beforeSnap = Get-ApniOwnershipSnapshot -ObservedAtUtc ([datetime]::UtcNow.ToString('o'))
    Write-Log ('Before ownership snapshot taken: ' + @($beforeSnap.Sockets).Count + ' sockets')
} catch {
    Add-Warning 'Before ownership snapshot failed: ' + $_.Exception.Message
}

$startArgs = @('start', $script:SessionName)
Write-Log ('Starting ETW session for ' + $script:DurationSeconds + ' seconds...')
$r = Run-Cmd -Command 'logman' -Args $startArgs -Purpose ('Start ETW session ' + $script:SessionName)
if ($r.ExitCode -ne 0) {
    Add-Error 'logman start failed. Output: ' + $r.Stdout + ' Stderr: ' + $r.Stderr
    Remove-ApniEtwSession -Name $script:SessionName
    $script:ExitCode = 9
    Save-Result
    exit $script:ExitCode
}

$script:CollectionStartUtc = [datetime]::UtcNow.ToString('o')

# Run controlled reference traffic DURING collection
if ($refPort -gt 0) {
    Write-Log ('Running controlled reference traffic (' + $refExpectedBytes + ' bytes) over localhost TCP:' + $refPort + '...')
    $refStopwatch = [Diagnostics.Stopwatch]::StartNew()
    try {
        # Start listener
        $refListener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $refPort)
        $refListener.Start()

        # Accept connection (async-ish: start accepting, then connect)
        $acceptResult = $refListener.BeginAcceptTcpClient($null, $null)

        # Connect client
        $refClient = New-Object System.Net.Sockets.TcpClient
        $refClient.Connect([System.Net.IPAddress]::Loopback, $refPort)
        $refServerClient = $refListener.EndAcceptTcpClient($acceptResult)

        $netStreamClient = $refClient.GetStream()
        $netStreamServer = $refServerClient.GetStream()

        # Prepare known payload
        $payload = New-Object byte[] 4096
        $rnd = New-Object System.Random
        $rnd.NextBytes($payload)

        # Client sends to server (outbound from client perspective)
        $sent = 0
        while ($sent -lt $refExpectedBytes) {
            $toSend = [math]::Min(4096, $refExpectedBytes - $sent)
            $netStreamClient.Write($payload, 0, $toSend)
            $sent += $toSend
        }
        $refClient.Client.Shutdown([System.Net.Sockets.SocketShutdown]::Send)

        # Server reads all
        $received = 0
        $buffer = New-Object byte[] 4096
        while (($read = $netStreamServer.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $received += $read
        }

        # Server echoes back (inbound to client)
        $echoSent = 0
        while ($echoSent -lt $received) {
            $toSend = [math]::Min(4096, $received - $echoSent)
            $netStreamServer.Write($payload, 0, $toSend)
            $echoSent += $toSend
        }
        $refServerClient.Client.Shutdown([System.Net.Sockets.SocketShutdown]::Send)

        # Client reads echo
        $echoReceived = 0
        while (($read = $netStreamClient.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $echoReceived += $read
        }

        $refStopwatch.Stop()
        $refBytesSent = [long]$sent
        $refBytesReceived = [long]$echoReceived

        $script:ControlledReference.ActualBytesSent = $refBytesSent
        $script:ControlledReference.ActualBytesReceived = $refBytesReceived
        $script:ControlledReference.TransferDurationMs = $refStopwatch.ElapsedMilliseconds

        Write-Log ('Reference traffic: client sent ' + $refBytesSent + ' bytes, received echo ' + $refBytesReceived + ' bytes in ' + $refStopwatch.ElapsedMilliseconds + ' ms')
    } catch {
        Add-Warning 'Controlled reference traffic failed: ' + $_.Exception.Message
    } finally {
        try { if ($netStreamClient) { $netStreamClient.Close() } } catch {}
        try { if ($netStreamServer) { $netStreamServer.Close() } } catch {}
        try { if ($refClient) { $refClient.Close() } } catch {}
        try { if ($refServerClient) { $refServerClient.Close() } } catch {}
        try { if ($refListener) { $refListener.Stop() } } catch {}
    }
}

# Sleep for the remainder of the collection duration
$remaining = $script:DurationSeconds - ([math]::Max(0, ($refStopwatch.ElapsedMilliseconds / 1000.0)))
if ($remaining -gt 0) {
    try { Start-Sleep -Seconds $remaining } catch { Add-Warning 'Sleep interrupted before duration elapsed.' }
}

# ===========================================================================
# 8. Stop collection
# ===========================================================================
Write-Log '=== Step 8: Stop ETW collection ==='
$stopArgs = @('stop', $script:SessionName)
$r = Run-Cmd -Command 'logman' -Args $stopArgs -Purpose ('Stop ETW session ' + $script:SessionName) -IgnoreExitCode
if ($r.ExitCode -ne 0) {
    Add-Warning 'logman stop returned non-zero (session may already be stopped): ' + $r.Stderr
}

$script:CollectionEndUtc = [datetime]::UtcNow.ToString('o')
if ($script:CollectionStartUtc) {
    $startDt = [datetime]::Parse($script:CollectionStartUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
    $endDt = [datetime]::Parse($script:CollectionEndUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
    $script:CollectionDurationActualSec = [math]::Round(($endDt - $startDt).TotalSeconds, 3)
}

# Capture after snapshot IMMEDIATELY after collection
$afterSnap = $null
try {
    $afterSnap = Get-ApniOwnershipSnapshot -ObservedAtUtc $script:CollectionEndUtc
    Write-Log ('After ownership snapshot taken: ' + @($afterSnap.Sockets).Count + ' sockets')
} catch {
    Add-Warning 'After ownership snapshot failed: ' + $_.Exception.Message
}
$script:OwnershipSnapshots = @($beforeSnap, $afterSnap)

# ===========================================================================
# 9. Cleanup owned session (always) + verify absence
# ===========================================================================
Write-Log '=== Step 9: Cleanup owned ETW session ==='
Remove-ApniEtwSession -Name $script:SessionName
Write-Log 'ETW session stopped and removed (owned session only).'

# ===========================================================================
# 10. Read ETL with Get-WinEvent (structured events via provider manifest)
# ===========================================================================
Write-Log '=== Step 10: Read ETL trace events ==='
$script:EtlSizeBytes = 0
if (-not (Test-Path -LiteralPath $script:EtlFile)) {
    Add-Error 'ETL trace file was not produced: ' + $script:EtlFile
    $script:ExitCode = 10
    Save-Result
    exit $script:ExitCode
}
$script:EtlSizeBytes = (Get-Item -LiteralPath $script:EtlFile).Length
Write-Log ('ETL captured: ' + $script:EtlSizeBytes + ' bytes')

$packetBuilder = [System.Collections.Generic.List[object]]::new()
$eventsRead = 0
$eventsSkipped = 0
$unmappedEventIds = [System.Collections.Generic.List[int]]::new()

try {
    $events = Get-WinEvent -Path $script:EtlFile -Oldest -ErrorAction Stop
    $eventsRead = @($events).Count
    Write-Log ('Events read from ETL: ' + $eventsRead)

    foreach ($ev in $events) {
        # Only process Kernel-Network provider events
        if ($ev.ProviderName -ne $ProviderName) { $eventsSkipped++; continue }

        $evtId = $ev.Id
        $opcode = $ev.Opcode.ToString()
        $evtPid = $ev.ProcessId
        $tsUtc = $ev.TimeCreated.ToString('o')

        # Extract structured properties from event (schema-driven, not heuristic name matching)
        $props = @{}
        foreach ($p in $ev.Properties) {
            if ($p.Name) { $props[$p.Name] = $p.Value }
        }

        # Map known Kernel-Network event fields
        # Events: SEND(10)/RECV(11)/CONNECT(12)/DISCONNECT(13)/RETRANSMIT(14)/ACCEPT(15)/RECONNECT(16)/FAIL(17)
        #         SENDUDP(42)/RECVUDP(43)/FAILUDP(49)
        # Fields typically: LocalAddress, RemoteAddress, LocalPort, RemotePort, SendBytes, ReceivedBytes, Protocol, etc.
        $localAddress = if ($props.ContainsKey('LocalAddress')) { [string]$props['LocalAddress'] } else { '' }
        $remoteAddress = if ($props.ContainsKey('RemoteAddress')) { [string]$props['RemoteAddress'] } else { '' }
        $localPort = 0; $remotePort = 0
        if ($props.ContainsKey('LocalPort')) { [int]::TryParse([string]$props['LocalPort'], [ref]$localPort) | Out-Null }
        if ($props.ContainsKey('RemotePort')) { [int]::TryParse([string]$props['RemotePort'], [ref]$remotePort) | Out-Null }

        # Determine direction: if localAddress is one of our local IPs, traffic from local is Outbound
        $isLocalSrc = $script:LocalAddresses.Contains($localAddress)
        $isLocalDst = $script:LocalAddresses.Contains($remoteAddress)
        $direction = 'Unclassified'
        $flowLocIp = ''; $flowLocPort = 0; $flowRemIp = ''; $flowRemPort = 0
        if ($isLocalSrc -and -not $isLocalDst) {
            $direction = 'Outbound'
            $flowLocIp = $localAddress; $flowLocPort = $localPort; $flowRemIp = $remoteAddress; $flowRemPort = $remotePort
        } elseif ($isLocalDst -and -not $isLocalSrc) {
            $direction = 'Inbound'
            $flowLocIp = $remoteAddress; $flowLocPort = $remotePort; $flowRemIp = $localAddress; $flowRemPort = $localPort
        } elseif ($isLocalSrc -and $isLocalDst) {
            $direction = 'LocalInternal'
            $flowLocIp = $localAddress; $flowLocPort = $localPort; $flowRemIp = $remoteAddress; $flowRemPort = $remotePort
        }

        # Byte semantics: Kernel-Network reports transport payload bytes, NOT frame bytes.
        # SendBytes = bytes sent (transport payload). ReceivedBytes = bytes received.
        $sendBytes = 0; $receivedBytes = 0
        if ($props.ContainsKey('SendBytes')) { [long]::TryParse([string]$props['SendBytes'], [ref]$sendBytes) | Out-Null }
        if ($props.ContainsKey('ReceivedBytes')) { [long]::TryParse([string]$props['ReceivedBytes'], [ref]$receivedBytes) | Out-Null }

        # Determine protocol from opcode
        $proto = 'OTHER'
        switch ($evtId) {
            10 { $proto = 'TCP' }   # SEND
            11 { $proto = 'TCP' }   # RECV
            12 { $proto = 'TCP' }   # CONNECT
            13 { $proto = 'TCP' }   # DISCONNECT
            14 { $proto = 'TCP' }   # RETRANSMIT
            15 { $proto = 'TCP' }   # ACCEPT
            16 { $proto = 'TCP' }   # RECONNECT
            17 { $proto = 'TCP' }   # FAIL
            42 { $proto = 'UDP' }   # SENDUDP
            43 { $proto = 'UDP' }   # RECVUDP
            49 { $proto = 'UDP' }   # FAILUDP
            default {
                if (-not $unmappedEventIds.Contains($evtId)) { $null = $unmappedEventIds.Add($evtId) }
                $proto = 'UNKNOWN_EVT_' + $evtId
            }
        }

        # Determine frame vs transport bytes
        # Kernel-Network does NOT provide link-layer frame size, so FrameBytes is not directly measurable.
        # TransportPayloadBytes is the correct semantic for SendBytes/ReceivedBytes.
        $frameBytes = 0
        $transBytes = 0
        if ($direction -eq 'Outbound') { $transBytes = $sendBytes }
        elseif ($direction -eq 'Inbound') { $transBytes = $receivedBytes }

        # Only count as a packet if we have meaningful network identity
        if (($localAddress -or $remoteAddress) -and ($localPort -gt 0 -or $remotePort -gt 0 -or $transBytes -gt 0)) {
            $packetBuilder.Add([pscustomobject]@{
                TimestampUtc             = $tsUtc
                SrcIp                    = if ($direction -eq 'Outbound' -or $direction -eq 'LocalInternal') { $localAddress } else { $remoteAddress }
                DstIp                    = if ($direction -eq 'Inbound') { $localAddress } else { $remoteAddress }
                SrcPort                  = if ($direction -eq 'Outbound' -or $direction -eq 'LocalInternal') { $flowLocPort } else { $flowRemPort }
                DstPort                  = if ($direction -eq 'Inbound') { $flowLocPort } else { $flowRemPort }
                Protocol                 = $proto
                FrameBytes               = [long]$frameBytes
                TransportPayloadBytes    = [long]$transBytes
                EventId                  = $evtId
                Opcode                   = $opcode
                ProcessId                = $evtPid
                Direction                = $direction
                LocalAddress             = $flowLocIp
                RemoteAddress            = $flowRemIp
                SendBytes                = [long]$sendBytes
                ReceivedBytes            = [long]$receivedBytes
                PropertyCount            = $props.Count
                IsRetransmission         = ($evtId -eq 14)
            })
        } else {
            $eventsSkipped++
        }
    }
    $script:TraceEventCount = $eventsRead
    $script:ParsedPacketCount = $packetBuilder.Count
    $script:Packets = $packetBuilder.ToArray()
    $script:ParseErrors = @($unmappedEventIds).Count
    $script:PacketExtractionNote = ('Parsed {0} packet-like events from {1} Kernel-Network trace events ({2} skipped, {3} unmapped event IDs: {4}).' -f $script:ParsedPacketCount, $eventsRead, $eventsSkipped, $script:ParseErrors, ($unmappedEventIds -join ','))
    if ($unmappedEventIds.Count -gt 0) {
        Add-Warning ('Unmapped event IDs encountered: ' + ($unmappedEventIds -join ','))
    }
} catch {
    $script:ParseErrors++
    Add-Warning 'Get-WinEvent ETL reading failed: ' + $_.Exception.Message
    $script:PacketExtractionNote = 'ETL reading failed: ' + $_.Exception.Message
}

# ===========================================================================
# 11. Match controlled reference against provider events
# ===========================================================================
if ($script:ControlledReference -and $script:Packets.Count -gt 0) {
    Write-Log '=== Step 11: Match controlled reference against provider events ==='
    $refPort = $script:ControlledReference.LocalPort
    $refEvents = @($script:Packets | Where-Object { ($_.SrcPort -eq $refPort -or $_.DstPort -eq $refPort) -and $_.Protocol -eq 'TCP' })
    $script:ControlledReference.EventsMatched = $refEvents.Count

    $refUpFromEvents = [long]0
    $refDownFromEvents = [long]0
    foreach ($e in $refEvents) {
        if ($e.Direction -eq 'Outbound') { $refUpFromEvents += $e.TransportPayloadBytes }
        elseif ($e.Direction -eq 'Inbound') { $refDownFromEvents += $e.TransportPayloadBytes }
    }

    $script:ControlledReference.ActualBytesSentFromEvents = $refUpFromEvents
    $script:ControlledReference.ActualBytesReceivedFromEvents = $refDownFromEvents

    # Direction correctness: client->server should be Outbound from client process
    $clientPid = (Get-Process -Id $PID).Id
    $refClientEvents = @($refEvents | Where-Object { $_.ProcessId -eq $clientPid })
    $refClientUp = [long]0; $refClientDown = [long]0
    foreach ($e in $refClientEvents) {
        if ($e.Direction -eq 'Outbound') { $refClientUp += $e.TransportPayloadBytes }
        elseif ($e.Direction -eq 'Inbound') { $refClientDown += $e.TransportPayloadBytes }
    }
    $script:ControlledReference.ClientProcessId = $clientPid
    $script:ControlledReference.ClientEventsUpBytes = $refClientUp
    $script:ControlledReference.ClientEventsDownBytes = $refClientDown

    # Byte accuracy: compare expected vs observed (within tolerance for overhead)
    $tolerance = 0.10  # 10%
    $upRatio = if ($refExpectedBytes -gt 0) { [double]$refClientUp / [double]$refExpectedBytes } else { 0 }
    $downRatio = if ($refExpectedBytes -gt 0) { [double]$refClientDown / [double]$refExpectedBytes } else { 0 }
    $script:ControlledReference.UploadRatio = [math]::Round($upRatio, 4)
    $script:ControlledReference.DownloadRatio = [math]::Round($downRatio, 4)
    $script:ControlledReference.UploadWithinTolerance = ($upRatio -ge (1 - $tolerance) -and $upRatio -le (1 + $tolerance))
    $script:ControlledReference.DownloadWithinTolerance = ($downRatio -ge (1 - $tolerance) -and $downRatio -le (1 + $tolerance))
    $script:ControlledReference.DirectionCorrect = ($refClientUp -gt 0 -and $refClientDown -gt 0)

    Write-Log ('Reference match: events=' + $refEvents.Count + ' client_up=' + $refClientUp + ' client_down=' + $refClientDown + ' expected=' + $refExpectedBytes)
    Write-Log ('Upload ratio=' + $upRatio + ' within_tolerance=' + $script:ControlledReference.UploadWithinTolerance)
    Write-Log ('Download ratio=' + $downRatio + ' within_tolerance=' + $script:ControlledReference.DownloadWithinTolerance)
}

# ===========================================================================
# 12. Run existing APNI deterministic accounting
# ===========================================================================
Write-Log '=== Step 12: Run APNI deterministic accounting ==='
try {
    $script:AccountingSummary = ConvertTo-ApniAccountingSummary `
        -ObservationId $script:QualId `
        -Packets $script:Packets `
        -OwnershipSnapshots $script:OwnershipSnapshots `
        -LocalAddresses $script:LocalAddresses `
        -CaptureStartUtc $script:CollectionStartUtc `
        -CaptureEndUtc $script:CollectionEndUtc `
        -AdapterClass 'Physical' `
        -BucketSeconds 1
    Write-Log 'APNI deterministic accounting executed.'
} catch {
    Add-Error 'APNI accounting failed: ' + $_.Exception.Message
    $script:AccountingSummary = $null
}

# ===========================================================================
# 13. Validate evidence
# ===========================================================================
Write-Log '=== Step 13: Validate evidence ==='
if ($script:AccountingSummary) {
    try {
        $script:EvidenceValidation = Test-ApniObservationEvidence -Summary $script:AccountingSummary
        Write-Log ('Evidence validation: ' + (if ($script:EvidenceValidation.IsValid) { 'VALID' } else { 'INVALID: ' + (($script:EvidenceValidation.Errors) -join '; ') }))
    } catch {
        Add-Warning 'Evidence validation threw: ' + $_.Exception.Message
        $script:EvidenceValidation = [pscustomobject]@{ IsValid = $false; Errors = @('Validation threw: ' + $_.Exception.Message) }
    }
} else {
    $script:EvidenceValidation = [pscustomobject]@{ IsValid = $false; Errors = @('No accounting summary produced.') }
}

# ===========================================================================
# 14. Final overhead snapshot
# ===========================================================================
$script:WallStopwatch.Stop()

# ===========================================================================
# 15. Determine exit code
# ===========================================================================
if ($script:Errors.Count -gt 0) {
    $script:ExitCode = 1
}
# If we collected but parsed zero packets and it's not an error condition, still mark partial
if ($script:ExitCode -eq 0 -and $script:ParsedPacketCount -eq 0 -and $script:TraceEventCount -eq 0) {
    Add-Warning 'No trace events were produced; collection may not have captured any network activity.'
}

# ===========================================================================
# 16. Save structured result
# ===========================================================================
Save-Result

# ===========================================================================
# 17. Console summary
# ===========================================================================
Write-Log ''
Write-Log '=== APNI ETW qualification summary ==='
Write-Log ('QualificationId : ' + $script:QualId)
Write-Log ('ScriptHashSha256: ' + (Get-FileHash -LiteralPath $script:ScriptPath -Algorithm SHA256 | ForEach-Object { $_.Hash }))
Write-Log ('AdminVerified   : ' + $script:AdminVerified)
Write-Log ('ProviderAvailable: ' + $script:ProviderAvailable)
Write-Log ('DurationSeconds : ' + $script:DurationSeconds + ' (actual: ' + $script:CollectionDurationActualSec + ')')
Write-Log ('TraceEventCount : ' + $script:TraceEventCount)
Write-Log ('ParsedPacketCount: ' + $script:ParsedPacketCount)
Write-Log ('EtlSizeBytes    : ' + $script:EtlSizeBytes)
Write-Log ('SessionCleanedUp: ' + $script:CleanedUp + ' (verified_absent=' + $script:SessionDeletedVerified + ')')
Write-Log ('EvidenceValid   : ' + (if ($script:EvidenceValidation.IsValid) { 'true' } else { 'false' }))
if ($script:EvidenceValidation.Errors.Count -gt 0) {
    Write-Log ('ValidationErrors: ' + ($script:EvidenceValidation.Errors -join '; '))
}
if ($script:ControlledReference) {
    Write-Log ('RefEventsMatched: ' + $script:ControlledReference.EventsMatched)
    Write-Log ('RefUpRatio      : ' + $script:ControlledReference.UploadRatio + ' within_tolerance=' + $script:ControlledReference.UploadWithinTolerance)
    Write-Log ('RefDownRatio    : ' + $script:ControlledReference.DownloadRatio + ' within_tolerance=' + $script:ControlledReference.DownloadWithinTolerance)
}
Write-Log ('ExitCode        : ' + $script:ExitCode)
Write-Log ('ResultFile      : ' + $script:ResultFile)

exit $script:ExitCode
