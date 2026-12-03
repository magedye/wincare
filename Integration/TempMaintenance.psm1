#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'CustodyFile.psm1') -DisableNameChecking -ErrorAction Stop

function Get-WinCareUserTempRoot {
    $local=[Environment]::GetFolderPath('LocalApplicationData')
    return (Resolve-WinCareLocalPath -Path (Join-Path $local 'Temp') -Directory)
}

function Get-WinCareUserTempCandidates {
    $root=Get-WinCareUserTempRoot
    $cutoff=[datetime]::UtcNow.AddDays(-2)
    $files=@(Get-ChildItem -LiteralPath $root -File -Filter '*.tmp' -Force -ErrorAction Stop | Where-Object {
        $_.Name -match '^[\w.-]{1,155}\.tmp$' -and $_.LastWriteTimeUtc -lt $cutoff -and $_.Length -le 32MB
    } | Select-Object -First 81)
    foreach($file in $files | Select-Object -First 80) {
        [pscustomobject]@{Kind='Temporary file';Name=$file.Name;State='Review';Detail="$($file.Length) logical bytes";
            Path=$file.FullName;LastWriteUtc=$file.LastWriteTimeUtc.ToString('o');Bytes=$file.Length;
            ActionId='WinCare.Temp.Clean';ActionTarget=$file.FullName}
    }
    if ($files.Count -gt 80) {
        [pscustomobject]@{Kind='Coverage';Name='Temporary files';State='Partial';Detail='The view lists at most 80 direct candidates.'}
    }
}

function Get-WinCareTempFingerprint {
    param([string]$Path,[switch]$AllowMove)
    $handle=Open-WinCareCustodyFile -Path $Path -AllowMove:$AllowMove
    try {
        $info=[WinCare.CustodyFile]::GetStandardInfo($handle)
        if ($info.EndOfFile -gt 32MB) { throw 'Select a temporary file no larger than 32 MiB.' }
        $stream=[IO.FileStream]::new($handle,[IO.FileAccess]::Read)
        try {
            $sha=[Security.Cryptography.SHA256]::Create()
            try { $hash=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') } finally { $sha.Dispose() }
            $observed=[pscustomobject]@{Path=$Path;Hash=$hash;Identity=[WinCare.CustodyFile]::GetIdentity($handle);
                Bytes=$info.EndOfFile;AllocatedBytes=$info.AllocationSize;LastWriteUtc=[IO.File]::GetLastWriteTimeUtc($Path).ToString('o')}
            if ($AllowMove) {
                $observed | Add-Member -NotePropertyName Stream -NotePropertyValue $stream
                $stream=$null
                $handle=$null
            }
            return $observed
        } finally { if($stream){$stream.Dispose()} }
    } finally { if($handle){$handle.Dispose()} }
}

function Get-WinCareUserTempTarget {
    param([string]$Path)
    $safe=Resolve-WinCareLocalPath -Path $Path
    if ((Split-Path -LiteralPath $safe) -ine (Get-WinCareUserTempRoot) -or
        [IO.Path]::GetFileName($safe) -notmatch '^[\w.-]{1,155}\.tmp$') {
        throw 'Select one direct temporary file from the current-user Temporary files view.'
    }
    $observed=Get-WinCareTempFingerprint -Path $safe
    if ([datetimeoffset]::Parse($observed.LastWriteUtc).UtcDateTime -ge [datetime]::UtcNow.AddDays(-2)) {
        throw 'Select a temporary file that has been unchanged for at least 48 hours.'
    }
    return $observed
}

function Invoke-WinCareTempCleanup {
    param([object]$Snapshot,[string]$OperationId,[object]$Proof,[string]$Store)
    $null=Get-WinCareUserTempTarget -Path $Snapshot.Path
    $workspace=Join-Path $Store "$OperationId.tempwork"
    $stage=Join-Path $workspace 'payload'
    $work=Join-Path $workspace 'engine'
    $staged=Join-Path $stage 'artifact.tmp'
    $null=New-Item -ItemType Directory -Path $workspace -ErrorAction Stop
    $null=New-Item -ItemType Directory -Path $stage,$work -ErrorAction Stop
    $verified=$false
    $detail='The scoped LSDR cleanup could not be verified.'
    try {
        $source=Get-WinCareTempFingerprint -Path $Snapshot.Path -AllowMove
        try {
            if ($source.Hash -cne $Snapshot.Hash -or $source.Identity -cne $Snapshot.Identity -or
                $source.LastWriteUtc -cne $Snapshot.LastWriteUtc -or $source.AllocatedBytes -ne $Snapshot.AllocatedBytes) {
                throw 'The preview is stale. The temporary file changed.'
            }
            [IO.File]::Move($source.Path,$staged)
        } finally { $source.Stream.Dispose() }
        $check=Get-WinCareTempFingerprint -Path $staged
        if ($check.Hash -cne $Snapshot.Hash -or $check.Identity -cne $Snapshot.Identity) {
            throw 'The preview is stale. The staged temporary file did not match.'
        }
        $runner=Resolve-WinCareLocalPath -Path (Join-Path $PSScriptRoot 'Invoke-WinCareScopedTemp.ps1')
        $psi=[Diagnostics.ProcessStartInfo]::new()
        $psi.FileName=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell/v1.0/powershell.exe'
        $psi.Arguments='-NoProfile -NonInteractive -File "{0}" -EngineRoot "{1}" -OperationId {2}' -f $runner,$Proof.Root,$OperationId
        $psi.UseShellExecute=$false
        $psi.CreateNoWindow=$true
        $psi.RedirectStandardOutput=$true
        $psi.RedirectStandardError=$true
        $psi.EnvironmentVariables['TMP']=$stage
        $psi.EnvironmentVariables['TEMP']=$stage
        $process=[Diagnostics.Process]::Start($psi)
        try {
            $output=$process.StandardOutput.ReadToEndAsync()
            $null=$process.StandardError.ReadToEndAsync()
            if (-not $process.WaitForExit(45000)) { $process.Kill(); $null=$process.WaitForExit(1000); throw 'The scoped LSDR worker timed out.' }
            if ($process.ExitCode -eq 0) {
                $receipt=$output.GetAwaiter().GetResult() | ConvertFrom-Json -ErrorAction Stop
                $verified=$receipt.Status -ceq 'Completed' -and $receipt.Verification -ceq 'Verified' -and
                    $receipt.FilesDeleted -eq 1 -and -not (Test-Path -LiteralPath $staged)
            }
        } finally { $process.Dispose() }
        if ($verified) { $detail='LSDR removed the exact staged file and verified the isolated temporary folder.' }
    } catch {
        if ($_.Exception.Message -match '^The preview is stale|^The scoped LSDR worker timed out') {
            $detail=$_.Exception.Message
        }
    } finally {
        if (Test-Path -LiteralPath $staged -PathType Leaf) {
            $detail='The staged file requires manual recovery. Inspect its exact path.'
            try {
                $remaining=Get-WinCareTempFingerprint -Path $staged
                if ($remaining.Hash -ceq $Snapshot.Hash -and $remaining.Identity -ceq $Snapshot.Identity -and
                    -not (Test-Path -LiteralPath $Snapshot.Path)) {
                    [IO.File]::Move($staged,$Snapshot.Path)
                    $detail='The LSDR operation was unverified. The staged file was returned to its original path.'
                }
            } catch { $detail='The staged file requires manual recovery. Inspect its exact path.' }
        }
        foreach($file in Get-ChildItem -LiteralPath $work -File -Force -ErrorAction Stop) {
            if ($file.Name -match '^[a-f0-9-]{36}-(?:rem-input|rem-output|verify-output)\.json$') {
                $safe=Resolve-WinCareLocalPath -Path $file.FullName
                [IO.File]::Delete($safe)
            }
        }
        foreach($directory in @($work,$stage,$workspace)) {
            if (@(Get-ChildItem -LiteralPath $directory -Force).Count -eq 0) { [IO.Directory]::Delete($directory) }
        }
    }
    return [pscustomobject]@{Verified=$verified;Detail=$detail;Bytes=$Snapshot.Bytes;
        RemovedAllocationBytes=if($verified){$Snapshot.AllocatedBytes};
        StagedPath=if(Test-Path -LiteralPath $staged){$staged}}
}

Export-ModuleMember -Function Get-WinCareUserTempCandidates,Get-WinCareUserTempTarget,Invoke-WinCareTempCleanup
