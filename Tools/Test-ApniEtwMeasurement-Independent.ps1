#requires -Version 5.1
<#
.SYNOPSIS
    Independent, bounded WinCare APNI ETW provider qualification candidate.
.DESCRIPTION
    No persistent collectors, external destinations, drivers, policy changes,
    or APNI module modifications. Native ETW APIs via Windows PowerShell Add-Type.
    A TCP IPv4 loopback test uses two separate processes with asymmetric payloads.
    The provider's size field is reported as ProviderBytes, not assumed to be
    frame bytes or application payload. This script never activates APNI.
    -SelfTest checks the installed provider schema, compiles the native helper,
    and performs local reference and parser tests without starting ETW.
    Run from Windows PowerShell 5.1 under the existing execution policy.
    Live mode requires elevation. Do not interrupt by forcibly killing PowerShell:
    finally cannot guarantee cleanup after forced termination or power failure.
    Output is local metadata in a unique subdirectory of the user's TEMP.
    Exit 0 = self-test or bounded reference check passed, NOT production qualification.
    Exit 1 = execution/prerequisite failure; exit 2 = inconclusive measurement.
#>
[CmdletBinding(DefaultParameterSetName='Live')]
param(
    [Parameter(ParameterSetName='Live')][ValidateRange(20,120)][int]$DurationSeconds = 60,
    [Parameter(ParameterSetName='Live')][Parameter(ParameterSetName='Test')][string]$OutputRoot = $env:TEMP,
    [Parameter(ParameterSetName='Test',Mandatory=$true)][switch]$SelfTest,
    [Parameter(ParameterSetName='Worker',Mandatory=$true)][switch]$ReferenceWorker,
    [Parameter(ParameterSetName='Worker',Mandatory=$true)][ValidateRange(1,65535)][int]$ReferencePort,
    [Parameter(ParameterSetName='Worker',Mandatory=$true)][string]$WorkerResult,
    [Parameter(ParameterSetName='Worker',Mandatory=$true)][ValidateRange(1000,30000)][int]$WorkerTimeoutMs
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:ProviderName = 'Microsoft-Windows-Kernel-Network'
$script:ProviderGuid = [guid]'7dd42a49-5329-4832-8dfd-43d979153a88'
$script:ClientBytes = 131072
$script:ServerBytes = 65536
$script:MaxTraceMb = 64
$script:MaxEvents = 250000
$script:MaxAnalysisSeconds = 120
$script:ScriptFile = $PSCommandPath

function Write-Log([string]$Message) {
    Write-Host ('[{0}] {1}' -f [datetime]::UtcNow.ToString('o'),$Message)
}
function Save-Json([object]$Object,[string]$Path) {
    $json = ConvertTo-Json -InputObject $Object -Depth 20
    [IO.File]::WriteAllText($Path,$json,(New-Object Text.UTF8Encoding($false)))
}
function Get-RemainingMs([Diagnostics.Stopwatch]$Watch,[int]$Budget) {
    $left = $Budget - $Watch.ElapsedMilliseconds
    if ($left -le 0) { throw 'Reference operation exceeded its deadline.' }
    return [int]$left
}
function Write-Pattern($Stream,[int]$Count,[byte]$Value,[Diagnostics.Stopwatch]$Watch,[int]$Budget) {
    $buffer = New-Object byte[] 4096
    for ($i=0; $i -lt $buffer.Length; $i++) { $buffer[$i]=$Value }
    $done=0
    while ($done -lt $Count) {
        $Stream.WriteTimeout = Get-RemainingMs $Watch $Budget
        $n=[Math]::Min($buffer.Length,$Count-$done)
        $Stream.Write($buffer,0,$n)
        $done += $n
    }
    return $done
}
function Read-Pattern($Stream,[int]$Count,[byte]$Value,[Diagnostics.Stopwatch]$Watch,[int]$Budget) {
    $buffer=New-Object byte[] 4096
    $done=0
    while ($done -lt $Count) {
        $Stream.ReadTimeout=Get-RemainingMs $Watch $Budget
        $n=$Stream.Read($buffer,0,[Math]::Min($buffer.Length,$Count-$done))
        if ($n -le 0) { throw "Premature EOF at $done of $Count bytes." }
        for ($i=0;$i -lt $n;$i++) { if ($buffer[$i] -ne $Value) { throw 'Reference payload mismatch.' } }
        $done += $n
    }
    return $done
}
function Invoke-ReferenceWorker {
    $client=$null
    $stream=$null
    $code=1
    $r=[ordered]@{ Success=$false; ProcessId=$PID; LocalPort=$null; RemotePort=$ReferencePort; Sent=0; Received=0; Error=$null }
    $watch=[Diagnostics.Stopwatch]::StartNew()
    try {
        $client=New-Object Net.Sockets.TcpClient
        $pending=$client.BeginConnect([Net.IPAddress]::Loopback,$ReferencePort,$null,$null)
        try {
            if (-not $pending.AsyncWaitHandle.WaitOne((Get-RemainingMs $watch $WorkerTimeoutMs))) { throw 'Client connect timeout.' }
            $client.EndConnect($pending)
        } finally { $pending.AsyncWaitHandle.Close() }
        $r.LocalPort=([Net.IPEndPoint]$client.Client.LocalEndPoint).Port
        $stream=$client.GetStream()
        $r.Sent=Write-Pattern $stream $script:ClientBytes 0x5A $watch $WorkerTimeoutMs
        $r.Received=Read-Pattern $stream $script:ServerBytes 0xA5 $watch $WorkerTimeoutMs
        $r.Success=$true
        $code=0
    } catch { $r.Error=$_.Exception.Message }
    finally {
        if ($null -ne $stream) { $stream.Dispose() }
        if ($null -ne $client) { $client.Close() }
        try { Save-Json $r $WorkerResult } catch { [Console]::Error.WriteLine($_.Exception.Message); $code=1 }
    }
    exit $code
}
if ($ReferenceWorker) { Invoke-ReferenceWorker }

# Only the parent launches/terminates its own reference child. No external traffic.
function Invoke-Reference([string]$Directory,[int]$BudgetMs) {
    $listener=$null; $peer=$null; $stream=$null; $child=$null
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $r=[ordered]@{ Success=$false; ServerPid=$PID; ClientPid=$null; ServerPort=$null; ClientPort=$null;
        StartedUtc=[datetime]::UtcNow.ToString('o'); EndedUtc=$null; ServerSent=0; ServerReceived=0;
        ClientSent=0; ClientReceived=0; PayloadVerified=$false; ChildExitCode=$null;
        ChildCpuSeconds=$null; ChildPeakWorkingSetBytes=$null; Error=$null }
    try {
        $listener=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,0)
        $listener.Start(1)
        $r.ServerPort=([Net.IPEndPoint]$listener.LocalEndpoint).Port
        $workerFile=Join-Path $Directory 'reference-worker.json'
        # File paths are Windows filesystem paths; double quotes cannot occur in them.
        $arguments='-NoProfile -NonInteractive -File "{0}" -ReferenceWorker -ReferencePort {1} -WorkerResult "{2}" -WorkerTimeoutMs {3}' -f $script:ScriptFile,$r.ServerPort,$workerFile,$BudgetMs
        $psi=New-Object Diagnostics.ProcessStartInfo
        $psi.FileName=Join-Path $PSHOME 'powershell.exe'
        $psi.Arguments=$arguments
        $psi.UseShellExecute=$false
        $psi.CreateNoWindow=$true
        $child=[Diagnostics.Process]::Start($psi)
        $r.ClientPid=$child.Id
        if ($r.ClientPid -eq $r.ServerPid) { throw 'Reference requires two distinct processes.' }
        $pending=$listener.BeginAcceptTcpClient($null,$null)
        try {
            if (-not $pending.AsyncWaitHandle.WaitOne((Get-RemainingMs $watch $BudgetMs))) { throw 'Server accept timeout.' }
            $peer=$listener.EndAcceptTcpClient($pending)
        } finally { $pending.AsyncWaitHandle.Close() }
        $r.ClientPort=([Net.IPEndPoint]$peer.Client.RemoteEndPoint).Port
        $stream=$peer.GetStream()
        $r.ServerReceived=Read-Pattern $stream $script:ClientBytes 0x5A $watch $BudgetMs
        $r.ServerSent=Write-Pattern $stream $script:ServerBytes 0xA5 $watch $BudgetMs
        if (-not $child.WaitForExit((Get-RemainingMs $watch $BudgetMs))) { throw 'Reference worker exit timeout.' }
        $r.ChildExitCode=$child.ExitCode
        try { $r.ChildCpuSeconds=$child.TotalProcessorTime.TotalSeconds; $r.ChildPeakWorkingSetBytes=$child.PeakWorkingSet64 } catch {}
        if ($r.ChildExitCode -ne 0) { throw ('Reference worker failed; see reference-worker.json if present. Exit='+$r.ChildExitCode) }
        $wr=Get-Content -LiteralPath $workerFile -Raw | ConvertFrom-Json
        if (-not $wr.Success -or $wr.ProcessId -ne $r.ClientPid -or $wr.LocalPort -ne $r.ClientPort -or $wr.RemotePort -ne $r.ServerPort) { throw 'Reference worker identity or endpoints did not match.' }
        $r.ClientSent=[long]$wr.Sent; $r.ClientReceived=[long]$wr.Received
        $r.PayloadVerified=($r.ClientSent -eq $script:ClientBytes -and $r.ServerReceived -eq $script:ClientBytes -and $r.ServerSent -eq $script:ServerBytes -and $r.ClientReceived -eq $script:ServerBytes)
        if (-not $r.PayloadVerified) { throw 'Reference byte counts did not reconcile.' }
        $r.Success=$true
    } catch { $r.Error=$_.Exception.Message }
    finally {
        if ($null -ne $stream) { $stream.Dispose() }
        if ($null -ne $peer) { $peer.Close() }
        if ($null -ne $listener) { $listener.Stop() }
        if ($null -ne $child) {
            try { if (-not $child.HasExited) { $child.Kill(); if (-not $child.WaitForExit(3000)) { throw 'Child did not exit.' } } }
            catch { $r.Success=$false; $r.Error=('Reference worker cleanup failed: '+$_.Exception.Message) }
            finally { $child.Dispose() }
        }
        $r.EndedUtc=[datetime]::UtcNow.ToString('o')
    }
    return $r
}

# Native, transient ETW control. Stop uses only the handle returned by our StartTrace.
# ControlTrace query by name is read-only and distinguishes missing from access denied.
function Initialize-NativeEtw {
    if ('WinCareQual.NativeEtw' -as [type]) { return }
    Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace WinCareQual {
  public static class NativeEtw {
    [StructLayout(LayoutKind.Sequential)]
    public struct Wnode {
      public UInt32 BufferSize, ProviderId;
      public UInt64 HistoricalContext;
      public Int64 TimeStamp;
      public Guid Guid;
      public UInt32 ClientContext, Flags;
    }
    [StructLayout(LayoutKind.Sequential)]
    public struct Properties {
      public Wnode Wnode;
      public UInt32 BufferSize, MinimumBuffers, MaximumBuffers, MaximumFileSize,
        LogFileMode, FlushTimer, EnableFlags, AgeLimit, NumberOfBuffers, FreeBuffers,
        EventsLost, BuffersWritten, LogBuffersLost, RealTimeBuffersLost;
      public IntPtr LoggerThreadId;
      public UInt32 LogFileNameOffset, LoggerNameOffset;
    }
    public class Result {
      public UInt32 Code;
      public UInt64 Handle;
      public UInt32 EventsLost, LogBuffersLost, RealTimeBuffersLost, BuffersWritten, NumberOfBuffers, BufferSize;
    }
    [DllImport("advapi32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    static extern UInt32 StartTraceW(out UInt64 handle,string name,IntPtr properties);
    [DllImport("advapi32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    static extern UInt32 ControlTraceW(UInt64 handle,string name,IntPtr properties,UInt32 control);
    [DllImport("advapi32.dll", ExactSpelling=true)]
    static extern UInt32 EnableTraceEx2(UInt64 handle,ref Guid provider,UInt32 control,byte level,UInt64 anyKeyword,UInt64 allKeyword,UInt32 timeout,IntPtr parameters);
    static IntPtr Allocate(string name,string file,UInt32 maxMB,bool start) {
      int size=Marshal.SizeOf(typeof(Properties)), chars=1024;
      int total=size+chars*4;
      IntPtr ptr=Marshal.AllocHGlobal(total);
      try {
        byte[] zero=new byte[total]; Marshal.Copy(zero,0,ptr,total);
        Properties p=new Properties();
        p.Wnode.BufferSize=(UInt32)total;
        p.Wnode.Flags=0x00020000; // WNODE_FLAG_TRACED_GUID
        p.LoggerNameOffset=(UInt32)size;
        p.LogFileNameOffset=(UInt32)(size+chars*2);
        if(start) {
          if(name.Length>=chars || file.Length>=chars) throw new ArgumentException("ETW path/name too long");
          p.Wnode.ClientContext=1; // QPC
          p.BufferSize=64; p.MinimumBuffers=32; p.MaximumBuffers=128;
          p.MaximumFileSize=maxMB; p.LogFileMode=1; // sequential, non-circular
        }
        Marshal.StructureToPtr(p,ptr,false);
        if(start) {
          byte[] n=System.Text.Encoding.Unicode.GetBytes(name+"\0");
          byte[] f=System.Text.Encoding.Unicode.GetBytes(file+"\0");
          Marshal.Copy(n,0,IntPtr.Add(ptr,size),n.Length);
          Marshal.Copy(f,0,IntPtr.Add(ptr,size+chars*2),f.Length);
        }
        return ptr;
      } catch { Marshal.FreeHGlobal(ptr); throw; }
    }
    static Result Read(UInt32 code,UInt64 handle,IntPtr ptr) {
      Properties p=(Properties)Marshal.PtrToStructure(ptr,typeof(Properties));
      return new Result { Code=code, Handle=handle, EventsLost=p.EventsLost,
        LogBuffersLost=p.LogBuffersLost, RealTimeBuffersLost=p.RealTimeBuffersLost,
        BuffersWritten=p.BuffersWritten, NumberOfBuffers=p.NumberOfBuffers, BufferSize=p.BufferSize };
    }
    public static Result Start(string name,string file,UInt32 maxMB) {
      IntPtr ptr=Allocate(name,file,maxMB,true);
      try { UInt64 h; UInt32 c=StartTraceW(out h,name,ptr); return Read(c,h,ptr); }
      finally { Marshal.FreeHGlobal(ptr); }
    }
    public static UInt32 Enable(UInt64 h,Guid provider,bool enabled,UInt64 mask) {
      return EnableTraceEx2(h,ref provider,enabled?1u:0u,5,mask,0,5000,IntPtr.Zero);
    }
    public static Result Control(UInt64 h,string name,UInt32 control) {
      IntPtr ptr=Allocate("","",0,false);
      try { UInt32 c=ControlTraceW(h,h==0?name:null,ptr,control); return Read(c,h,ptr); }
      finally { Marshal.FreeHGlobal(ptr); }
    }
  }
}
'@
}

# Known manifest event IDs; only directional data events are counted. No connect,
# retransmit, copy, disconnect or unknown events contribute to byte totals.
$script:Directions=@{10='Send';11='Receive';26='Send';27='Receive';42='Send';43='Receive';58='Send';59='Receive'}
$script:TcpIds=@(10,11,26,27)
$script:V6Ids=@(26,27,58,59)
function Get-EventSchema($Metadata) {
    $map=@{}
    foreach ($m in $Metadata.Events) {
        $id=[int]$m.Id
        if (-not $script:Directions.ContainsKey($id)) { continue }
        $key='{0}:{1}' -f $id,$m.Version
        try {
            [xml]$template=$m.Template
            $fields=@($template.SelectNodes('//*[local-name()="data"]'))
            $index=@{}; $types=@{}; $names=New-Object 'System.Collections.Generic.List[string]'
            for ($i=0;$i -lt $fields.Count;$i++) {
                $name=$fields[$i].GetAttribute('name')
                if ([string]::IsNullOrWhiteSpace($name) -or $index.ContainsKey($name)) { throw 'Invalid or duplicate field name.' }
                $index[$name]=$i
                $types[$name]=$fields[$i].GetAttribute('inType')
                $names.Add($name)
            }
            foreach ($name in @('PID','size','saddr','daddr','sport','dport')) {
                if (-not $index.ContainsKey($name)) { throw ('Missing field '+$name) }
            }
            if ($types['PID'] -notmatch '(^|:)UInt32$' -or $types['size'] -notmatch '(^|:)UInt32$' -or $types['sport'] -notmatch '(^|:)UInt16$' -or $types['dport'] -notmatch '(^|:)UInt16$') { throw 'Unexpected PID, size or port type.' }
            $addressType='UInt32'
            if ($id -in $script:V6Ids) { $addressType='Binary' }
            if ($types['saddr'] -notmatch ('(^|:)'+$addressType+'$') -or $types['daddr'] -notmatch ('(^|:)'+$addressType+'$')) { throw 'Unexpected address type.' }
            $expectedOpcode=$id
            if ($id -in @(26,27,58,59)) { $expectedOpcode=$id-16 }
            if ($null -eq $m.Opcode -or [int]$m.Opcode.Value -ne $expectedOpcode) { throw 'Unexpected opcode.' }
            $map[$key]=[pscustomobject]@{ Supported=$true; EventId=$id; Version=[int]$m.Version; Opcode=$expectedOpcode; Index=$index; Fields=$names.ToArray(); Types=$types; Error=$null }
        } catch {
            $map[$key]=[pscustomobject]@{ Supported=$false; EventId=$id; Version=[int]$m.Version; Error=$_.Exception.Message }
        }
    }
    return $map
}
function Convert-Address($Value,[bool]$V6) {
    if ($V6) {
        if ($Value -isnot [byte[]] -or $Value.Length -ne 16) { throw 'Invalid IPv6 field representation.' }
        return ([Net.IPAddress]::new([byte[]]$Value)).ToString()
    }
    # Manifest UInt32 holds the address in network-byte representation.
    if ($Value -isnot [uint32]) { throw 'Invalid IPv4 field representation.' }
    return ([Net.IPAddress]::new([BitConverter]::GetBytes([uint32]$Value))).ToString()
}
function Convert-Port($Value) {
    if ($Value -isnot [uint16]) { throw 'Invalid port field representation.' }
    $b=[BitConverter]::GetBytes([uint16]$Value)
    return ([int]$b[0]*256+[int]$b[1])
}
function Convert-DataEvent([int]$Id,[int]$Version,[int]$Opcode,[object[]]$Values,[hashtable]$Schemas,[datetime]$TimeUtc) {
    $key='{0}:{1}' -f $Id,$Version
    if (-not $Schemas.ContainsKey($key) -or -not $Schemas[$key].Supported) { throw ('Unsupported data schema '+$key) }
    $s=$Schemas[$key]
    if ($Opcode -ne $s.Opcode -or $Values.Count -ne $s.Fields.Count) { throw ('Event schema mismatch '+$key) }
    $i=$s.Index
    if ($Values[$i['PID']] -isnot [uint32] -or $Values[$i['size']] -isnot [uint32]) { throw ('Unexpected PID or size value type '+$key) }
    $v6=($Id -in $script:V6Ids)
    $protocol='UDP'; if ($Id -in $script:TcpIds) { $protocol='TCP' }
    return [pscustomobject]@{ EventId=$Id; Version=$Version; Utc=$TimeUtc.ToUniversalTime().ToString('o');
        PayloadPid=[long]$Values[$i['PID']]; ProviderBytes=[long]$Values[$i['size']];
        SrcIp=(Convert-Address $Values[$i['saddr']] $v6); DstIp=(Convert-Address $Values[$i['daddr']] $v6);
        SrcPort=(Convert-Port $Values[$i['sport']]); DstPort=(Convert-Port $Values[$i['dport']]);
        Protocol=$protocol; Direction=$script:Directions[$Id] }
}
function Get-ReferenceBucket($NetworkEvent,$Reference) {
    # Require exact 4-tuple + event direction + provider payload PID.
    if ($NetworkEvent.Protocol -ne 'TCP' -or $NetworkEvent.SrcIp -ne '127.0.0.1' -or $NetworkEvent.DstIp -ne '127.0.0.1') { return $null }
    $cs=($NetworkEvent.SrcPort -eq $Reference.ClientPort -and $NetworkEvent.DstPort -eq $Reference.ServerPort)
    $sc=($NetworkEvent.SrcPort -eq $Reference.ServerPort -and $NetworkEvent.DstPort -eq $Reference.ClientPort)
    if (-not ($cs -or $sc)) { return $null }
    if ($cs -and $NetworkEvent.Direction -eq 'Send' -and $NetworkEvent.PayloadPid -eq $Reference.ClientPid) { return 'ClientSend' }
    if ($cs -and $NetworkEvent.Direction -eq 'Receive' -and $NetworkEvent.PayloadPid -eq $Reference.ServerPid) { return 'ServerReceive' }
    if ($sc -and $NetworkEvent.Direction -eq 'Send' -and $NetworkEvent.PayloadPid -eq $Reference.ServerPid) { return 'ServerSend' }
    if ($sc -and $NetworkEvent.Direction -eq 'Receive' -and $NetworkEvent.PayloadPid -eq $Reference.ClientPid) { return 'ClientReceive' }
    return 'UnexpectedAttributionOrDirection'
}
function Test-ParserFixture {
    # Explicit synthetic schema and typed data; never presented as native evidence.
    $meta=[pscustomobject]@{ Events=@([pscustomobject]@{ Id=10; Version=0; Opcode=[pscustomobject]@{Value=10}; Template='<template><data name="PID" inType="win:UInt32"/><data name="size" inType="win:UInt32"/><data name="daddr" inType="win:UInt32"/><data name="saddr" inType="win:UInt32"/><data name="dport" inType="win:UInt16"/><data name="sport" inType="win:UInt16"/></template>' }) }
    $map=Get-EventSchema $meta
    $values=@([uint32]1234,[uint32]100,[uint32]16777343,[uint32]16777343,[uint16]0x901f,[uint16]0x3930)
    $e=Convert-DataEvent 10 0 10 $values $map ([datetime]::UtcNow)
    if ($e.PayloadPid -ne 1234 -or $e.ProviderBytes -ne 100 -or $e.SrcIp -ne '127.0.0.1' -or $e.DstIp -ne '127.0.0.1' -or $e.SrcPort -ne 12345 -or $e.DstPort -ne 8080 -or $e.Direction -ne 'Send') { throw 'Parser fixture failed.' }
    $ref=@{ClientPid=1234;ServerPid=4321;ClientPort=12345;ServerPort=8080}
    if ((Get-ReferenceBucket $e $ref) -ne 'ClientSend') { throw 'Reference fixture failed.' }
    $e.PayloadPid=99
    if ((Get-ReferenceBucket $e $ref) -ne 'UnexpectedAttributionOrDirection') { throw 'Wrong-PID fixture failed.' }
    $rejected=$false
    try { $null=Convert-DataEvent 10 1 10 $values $map ([datetime]::UtcNow) } catch { $rejected=$true }
    if (-not $rejected) { throw 'Unknown-version fixture was incorrectly accepted.' }
    $rejected=$false
    try { $null=Convert-DataEvent 10 0 11 $values $map ([datetime]::UtcNow) } catch { $rejected=$true }
    if (-not $rejected) { throw 'Wrong-opcode fixture was incorrectly accepted.' }
    $rejected=$false
    try { $null=Convert-DataEvent 10 0 10 @([uint32]1234) $map ([datetime]::UtcNow) } catch { $rejected=$true }
    if (-not $rejected) { throw 'Truncated event fixture was incorrectly accepted.' }
    $ip6=[byte[]](0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1)
    if ((Convert-Address $ip6 $true) -ne '::1') { throw 'IPv6 address fixture failed.' }
    return $true
}

# Local module provenance only. APNI frame/adapter accounting is intentionally not
# invoked with unproven provider-byte semantics. This is a fail-closed contract gate.
function Get-ApniModuleEvidence {
    $root=Split-Path -Parent (Split-Path -Parent $script:ScriptFile)
    $results=@()
    foreach ($relative in @('Engine\LSDR\Core\ApniAccounting.psm1','Engine\LSDR\Core\ApniObservation.psm1')) {
        $p=Join-Path $root $relative
        $present=Test-Path -LiteralPath $p -PathType Leaf
        $hash=$null
        if ($present) { $hash=(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
        $results+= [pscustomobject]@{Path=$p; Present=$present; SHA256=$hash}
    }
    return $results
}

# Main state initialized before any native operation. Always attempt final JSON.
$session='WinCareApniEtwQual_'+[guid]::NewGuid().ToString('N')
$outDir=Join-Path $OutputRoot ('ApniEtwQual_'+$session.Substring($session.Length-32))
$etl=Join-Path $outDir 'network.etl'
$resultPath=Join-Path $outDir 'apni-etw-qualification-result.json'
$handle=[uint64]0; $owned=$false; $enabled=$false; $traceWatch=$null
$wall=[Diagnostics.Stopwatch]::StartNew(); $analysisWatch=$null
$proc=[Diagnostics.Process]::GetCurrentProcess(); $cpu0=$proc.TotalProcessorTime.TotalSeconds
$r=[ordered]@{
    FormatVersion='Independent-1.0'; Mode=$PSCmdlet.ParameterSetName; Status='INCONCLUSIVE'; ExitCode=2; Stage='Initialization';
    ScriptHashSha256=$null; ScriptPath=$script:ScriptFile; Runtime=$PSVersionTable.PSVersion.ToString(); AdminVerified=$false; ProviderAvailable=$false; ProviderGuid=$script:ProviderGuid.ToString();
    SessionName=$session; SessionOwned=$false; SessionAbsenceVerified=$null; NativeStart=$null; NativeEnableCode=$null; NativeDisableCode=$null; NativeStop=$null; NativeQuery=$null;
    OutputDirectory=$outDir; EtlFile=$etl; EtlSizeBytes=$null; TraceRequestedSeconds=$DurationSeconds; CollectionStartUtc=$null; CollectionEndUtc=$null; CollectionElapsedSeconds=$null;
    ProviderSchemas=@(); ProviderKeywords=@(); ParserFixturePassed=$false; Reference=$null; ReferenceComparison=$null;
    EventsRead=0; ProviderEvents=0; DataEvents=0; ExcludedEvents=0; SchemaErrors=0; InvalidPidEvents=0; EventIdCounts=@{}; ParseErrorExamples=@();
    ReferenceMatchedEvents=@(); ReferencePidSamples=@(); ReferenceEventEvidenceTruncated=$false; CandidatePerPidTotals=@(); AnalysisComplete=$false;
    LossCountersVerified=$false; LossFree=$false; FileLimitNotReached=$false; AccountingSummary=$null; ApniModules=@(); ApniIntegration='NOT_VERIFIED: provider byte semantics and APNI contract must be reconciled before calling accounting.';
    Limits=@('Only TCP IPv4 loopback reference is tested. IPv6, UDP, LAN, Internet, VPN, physical adapters, retransmissions and real-workload ranking remain unqualified.','ProviderBytes are the native size field, not asserted to be frame or transport payload bytes.','PID totals are diagnostic only; PID reuse and cross-process identity over time are not independently qualified.','Peak working set/CPU cover the harness and available child statistics, not system-wide ETW overhead.','Forced process termination can prevent cleanup; a sequential file limit caps trace growth.');
    Overhead=$null; Errors=@(); Warnings=@(); ResultFile=$resultPath
}
try {
    if (-not [IO.Path]::IsPathRooted($OutputRoot) -or $OutputRoot.StartsWith('\\')) { throw 'OutputRoot must be an absolute local filesystem path.' }
    $drive=[IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($OutputRoot)))
    if ($drive.DriveType -ne [IO.DriveType]::Fixed) { throw 'OutputRoot must be on a local fixed drive.' }
    $null=New-Item -ItemType Directory -Path $outDir -ErrorAction Stop
    $r.ScriptHashSha256=(Get-FileHash -LiteralPath $script:ScriptFile -Algorithm SHA256).Hash
    Write-Log ('Evidence directory: '+$outDir)
    $r.Stage='Preflight'
    if ($PSVersionTable.PSEdition -ne 'Desktop' -or $PSVersionTable.PSVersion.Major -ne 5 -or $PSVersionTable.PSVersion.Minor -ne 1) { throw 'Run with Windows PowerShell 5.1 (Desktop edition).' }
    if (-not [BitConverter]::IsLittleEndian) { throw 'This parser requires little-endian Windows.' }
    $r.ApniModules=@(Get-ApniModuleEvidence)
    $r.ParserFixturePassed=Test-ParserFixture
    Initialize-NativeEtw
    $r.Stage='ProviderPreflight'
    $metadata=Get-WinEvent -ListProvider $script:ProviderName -ErrorAction Stop
    try {
        if ($metadata.Id -ne $script:ProviderGuid) { throw 'Provider GUID mismatch.' }
        $r.ProviderAvailable=$true
        $schemas=Get-EventSchema $metadata
        $r.ProviderSchemas=@($schemas.Values)
        foreach ($required in @(10,11)) {
            if (@($schemas.Values | Where-Object { $_.Supported -and $_.EventId -eq $required }).Count -eq 0) { throw ('No compatible local manifest for event ID '+$required) }
        }
        $r.ProviderKeywords=@($metadata.Keywords | ForEach-Object { [pscustomobject]@{Name=$_.Name;Value=$_.Value} })
    } finally { $metadata.Dispose() }
    if ($SelfTest) {
        $r.Stage='SelfTestReference'
        $r.Reference=Invoke-Reference $outDir 15000
        if (-not $r.Reference.Success) { throw ('Reference self-test failed: '+$r.Reference.Error) }
        $r.Status='SELF_TEST_PASSED_NO_ETW'; $r.ExitCode=0; $r.Stage='Complete'
    } else {
        $r.Stage='Elevation'
        $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
        try { $r.AdminVerified=([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } finally { $identity.Dispose() }
        if (-not $r.AdminVerified) { throw 'Administrator elevation required for live qualification.' }
        $r.Stage='StartTrace'
        # Save initial evidence including the exact session name BEFORE starting.
        Save-Json $r $resultPath
        $r.NativeStart=[WinCareQual.NativeEtw]::Start($session,$etl,[uint32]$script:MaxTraceMb)
        if ($r.NativeStart.Code -ne 0) { throw ('StartTrace failed: '+$r.NativeStart.Code) }
        $handle=$r.NativeStart.Handle; $owned=$true; $r.SessionOwned=$true
        $r.NativeEnableCode=[WinCareQual.NativeEtw]::Enable($handle,$script:ProviderGuid,$true,[uint64]0x30)
        if ($r.NativeEnableCode -ne 0) { throw ('EnableTraceEx2 failed: '+$r.NativeEnableCode) }
        $enabled=$true
        $r.CollectionStartUtc=[datetime]::UtcNow.ToString('o')
        $traceWatch=[Diagnostics.Stopwatch]::StartNew()
        $r.Stage='Collection'
        Write-Log ('Collecting native ETW for '+$DurationSeconds+' seconds; local reference only.')
        $r.Reference=Invoke-Reference $outDir ([Math]::Min(15000,($DurationSeconds-3)*1000))
        if (-not $r.Reference.Success) { throw ('Controlled reference failed: '+$r.Reference.Error) }
        $remaining=($DurationSeconds*1000)-$traceWatch.ElapsedMilliseconds
        if ($remaining -gt 0) { Start-Sleep -Milliseconds ([int]$remaining) }
        else { throw 'Reference consumed the collection window; duration bound not satisfied.' }
    }
} catch {
    $r.Errors+= ('['+$r.Stage+'] '+$_.Exception.Message)
    $r.ExitCode=1; $r.Status='FAILED'
    Write-Log $r.Errors[-1]
} finally {
    if ($owned) {
        if ($null -ne $traceWatch) { $traceWatch.Stop(); $r.CollectionElapsedSeconds=$traceWatch.Elapsed.TotalSeconds }
        $r.CollectionEndUtc=[datetime]::UtcNow.ToString('o')
        try {
            if ($enabled) { $r.NativeDisableCode=[WinCareQual.NativeEtw]::Enable($handle,$script:ProviderGuid,$false,[uint64]0) }
        } catch { $r.Warnings+= ('Disable failed: '+$_.Exception.Message) }
        try { $r.NativeStop=[WinCareQual.NativeEtw]::Control($handle,$null,1) }
        catch { $r.Errors+= ('Stop failed: '+$_.Exception.Message) }
        try {
            $r.NativeQuery=[WinCareQual.NativeEtw]::Control([uint64]0,$session,0)
            $r.SessionAbsenceVerified=($r.NativeQuery.Code -eq 4201)
        } catch { $r.SessionAbsenceVerified=$false; $r.Errors+= ('Cleanup verification failed: '+$_.Exception.Message) }
        if (-not $r.SessionAbsenceVerified) { $r.Errors+= ('Session absence NOT verified. Inspect exact session: '+$session); $r.Status='FAILED'; $r.ExitCode=1 }
        if ($enabled -and $r.NativeDisableCode -ne 0) { $r.Warnings+= ('Provider disable did not return success: '+$r.NativeDisableCode) }
        if ($null -ne $r.NativeStop -and $r.NativeStop.Code -eq 0) {
            $r.LossCountersVerified=$true
            $r.LossFree=($r.NativeStop.EventsLost -eq 0 -and $r.NativeStop.LogBuffersLost -eq 0 -and $r.NativeStop.RealTimeBuffersLost -eq 0)
        }
    }
}

# Analyze only after the owned trace has stopped and cleanup is verified.
if (-not $SelfTest -and $r.Errors.Count -eq 0 -and $owned -and $r.SessionAbsenceVerified) {
    $reader=$null
    try {
        $r.Stage='Analyze'
        $analysisWatch=[Diagnostics.Stopwatch]::StartNew()
        if (-not (Test-Path -LiteralPath $etl -PathType Leaf)) { throw 'ETL file missing.' }
        $r.EtlSizeBytes=(Get-Item -LiteralPath $etl).Length
        $r.FileLimitNotReached=($r.EtlSizeBytes -gt 0 -and $r.EtlSizeBytes -lt ($script:MaxTraceMb*1MB))
        $totals=@{}; $refCounts=@{ClientSend=[long]0;ServerReceive=[long]0;ServerSend=[long]0;ClientReceive=[long]0;UnexpectedAttributionOrDirection=[long]0}
        $refRows=New-Object 'System.Collections.Generic.List[object]'
        $pidSamples=New-Object 'System.Collections.Generic.List[object]'
        $refFrom=[datetime]::Parse($r.Reference.StartedUtc).ToUniversalTime(); $refTo=[datetime]::Parse($r.Reference.EndedUtc).ToUniversalTime()
        $from=[datetime]::Parse($r.CollectionStartUtc).ToUniversalTime(); $to=[datetime]::Parse($r.CollectionEndUtc).ToUniversalTime()
        $query=[Diagnostics.Eventing.Reader.EventLogQuery]::new($etl,[Diagnostics.Eventing.Reader.PathType]::FilePath)
        $reader=[Diagnostics.Eventing.Reader.EventLogReader]::new($query)
        while ($true) {
            if ($analysisWatch.Elapsed.TotalSeconds -gt $script:MaxAnalysisSeconds -or $r.EventsRead -ge $script:MaxEvents) { throw 'Analysis limit reached; results incomplete.' }
            $ev=$reader.ReadEvent()
            if ($null -eq $ev) { break }
            try {
                $r.EventsRead++
                if ($ev.ProviderId -ne $script:ProviderGuid) { continue }
                $r.ProviderEvents++
                $id=[int]$ev.Id; $eventKey='{0}:{1}' -f $id,$ev.Version
                if (-not $r.EventIdCounts.ContainsKey($eventKey)) { $r.EventIdCounts[$eventKey]=0 }
                $r.EventIdCounts[$eventKey]++
                if (-not $script:Directions.ContainsKey($id)) { $r.ExcludedEvents++; continue }
                try {
                    if ($null -eq $ev.TimeCreated) { throw 'Event timestamp missing.' }
                    $utc=$ev.TimeCreated.ToUniversalTime()
                    if ($utc -lt $from -or $utc -gt $to) { $r.ExcludedEvents++; continue }
                    $properties=$ev.Properties
                    $values=New-Object object[] $properties.Count
                    for ($j=0; $j -lt $properties.Count; $j++) { $values[$j]=$properties[$j].Value }
                    $e=Convert-DataEvent $id ([int]$ev.Version) ([int]$ev.Opcode) $values $schemas $utc
                    $r.DataEvents++
                    if ($e.PayloadPid -le 0) { $r.InvalidPidEvents++ }
                    $pk=[string]$e.PayloadPid
                    if (-not $totals.ContainsKey($pk)) { $totals[$pk]=[ordered]@{PayloadPid=$e.PayloadPid;SendProviderBytes=[long]0;ReceiveProviderBytes=[long]0;Events=0} }
                    $totals[$pk].Events++
                    if ($e.Direction -eq 'Send') { $totals[$pk].SendProviderBytes+=$e.ProviderBytes } else { $totals[$pk].ReceiveProviderBytes+=$e.ProviderBytes }
                    if ($utc -ge $refFrom -and $utc -le $refTo) {
                        if ($pidSamples.Count -lt 100 -and $e.PayloadPid -in @($r.Reference.ClientPid,$r.Reference.ServerPid)) {
                            $pidSamples.Add([pscustomobject]@{Event=$e;HeaderPid=$ev.ProcessId})
                        }
                        $bucket=Get-ReferenceBucket $e $r.Reference
                        if ($null -ne $bucket) {
                            if ($bucket -eq 'UnexpectedAttributionOrDirection') { $refCounts[$bucket]++ }
                            else { $refCounts[$bucket]+=$e.ProviderBytes }
                            if ($refRows.Count -lt 2000) { $refRows.Add([pscustomobject]@{Bucket=$bucket;Event=$e;HeaderPid=$ev.ProcessId}) }
                            else { $r.ReferenceEventEvidenceTruncated=$true }
                        }
                    }
                } catch {
                    $r.SchemaErrors++
                    if ($r.ParseErrorExamples.Count -lt 20) { $r.ParseErrorExamples+= ($eventKey+': '+$_.Exception.Message) }
                }
            } finally { $ev.Dispose() }
        }
        $r.AnalysisComplete=$true
        $r.ReferenceMatchedEvents=$refRows.ToArray()
        $r.ReferencePidSamples=$pidSamples.ToArray()
        $r.CandidatePerPidTotals=@($totals.Values | Sort-Object -Property { $_.PayloadPid })
        # Exact comparison of four independent directions. No invented tolerance.
        $exact=($refCounts.ClientSend -eq $r.Reference.ClientSent -and $refCounts.ServerReceive -eq $r.Reference.ServerReceived -and $refCounts.ServerSend -eq $r.Reference.ServerSent -and $refCounts.ClientReceive -eq $r.Reference.ClientReceived -and $refCounts.UnexpectedAttributionOrDirection -eq 0)
        $r.ReferenceComparison=[ordered]@{ ProviderSizeTotals=$refCounts; ExpectedApplicationBytes=@{ClientSend=$r.Reference.ClientSent;ServerReceive=$r.Reference.ServerReceived;ServerSend=$r.Reference.ServerSent;ClientReceive=$r.Reference.ClientReceived}; ExactEquality=$exact; Interpretation='Equality, if achieved, applies only to this controlled IPv4 TCP loopback workload.' }
        if ($r.AnalysisComplete -and $r.DataEvents -gt 0 -and $r.SchemaErrors -eq 0 -and $r.LossCountersVerified -and $r.LossFree -and $r.FileLimitNotReached -and $exact -and -not $r.ReferenceEventEvidenceTruncated -and $r.NativeDisableCode -eq 0) {
            $r.Status='LOOPBACK_REFERENCE_PASSED_ONLY'; $r.ExitCode=0
        } else { $r.Status='INCONCLUSIVE_OR_REFERENCE_MISMATCH'; $r.ExitCode=2 }
        $r.Stage='Complete'
    } catch { $r.Errors+= ('[Analyze] '+$_.Exception.Message); $r.Status='FAILED'; $r.ExitCode=1 }
    finally { if ($null -ne $reader) { $reader.Dispose() } }
}
try {
    $proc.Refresh(); $wall.Stop()
    $analysisSeconds=$null
    if ($null -ne $analysisWatch) { $analysisSeconds=$analysisWatch.Elapsed.TotalSeconds }
    $r.Overhead=[ordered]@{WallSeconds=$wall.Elapsed.TotalSeconds; AnalysisSeconds=$analysisSeconds; HarnessCpuSeconds=$proc.TotalProcessorTime.TotalSeconds-$cpu0; HarnessPeakWorkingSetBytes=$proc.PeakWorkingSet64; EtwSystemOverhead='Not independently measured'}
} catch { $r.Warnings+= ('Overhead unavailable: '+$_.Exception.Message) }
finally { $proc.Dispose() }
if ($r.Errors.Count -gt 0) { $r.Status='FAILED'; $r.ExitCode=1 }
try { Save-Json $r $resultPath }
catch { [Console]::Error.WriteLine('Could not save JSON: '+$_.Exception.Message); [Console]::Error.WriteLine(($r | ConvertTo-Json -Depth 12)); exit 1 }
Write-Log ('Status: '+$r.Status+' | ExitCode: '+$r.ExitCode)
Write-Log ('Result: '+$resultPath)
if ($owned -and -not $r.SessionAbsenceVerified) { Write-Log ('WARNING: cleanup unresolved; inspect only '+$session+' using logman query "'+$session+'" -ets') }
exit $r.ExitCode
