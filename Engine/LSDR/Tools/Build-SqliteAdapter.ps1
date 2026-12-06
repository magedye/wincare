#requires -Version 5.1
<#
.SYNOPSIS
    Compiles or verifies Engine/LSDR/Core/Bin/Lsdr.Sqlite.dll from
    Core/Native/LsdrSqlite.cs using the built-in Windows .NET Framework 4.x C# compiler.
.DESCRIPTION
    Without -Verify, compiles Core/Native/LsdrSqlite.cs to Core/Bin/Lsdr.Sqlite.dll.
    With -Verify, compiles Core/Native/LsdrSqlite.cs into a temporary assembly and
    verifies in isolated Windows PowerShell 5.1 ReflectionOnly AppDomains (via inline
    stdin -Command -, never writing/executing an unsigned temporary .ps1 under AllSigned)
    that the committed Core/Bin/Lsdr.Sqlite.dll matches:
      - PE kind (ILOnly), single module, zero manifest resources, no EntryPoint, no <Module> members
      - ImageRuntimeVersion, referenced assemblies, assembly/module/type/member/parameter attributes
      - Full CIL disassembly with resolved metadata tokens (strings in #US heap, MemberRef/MethodDef,
        TypeRef/TypeDef, FieldRef, signatures, switch targets, locals, exception clauses)
      - No HasFieldRVA static data blobs
      - All P/Invoke bindings exclusively target winsqlite3.dll with DllImportSearchPath.System32
#>
[CmdletBinding()]
param(
    [switch]$Verify
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
$sourcePath = Join-Path $repoRoot 'Core\Native\LsdrSqlite.cs'
$binDir = Join-Path $repoRoot 'Core\Bin'
$outDll = Join-Path $binDir 'Lsdr.Sqlite.dll'

if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
    throw "Source file not found: $sourcePath"
}

$cscCandidates = @(
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
)
$csc = $cscCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
if (-not $csc) {
    throw 'Built-in .NET Framework 4.x csc.exe was not found.'
}
$compilerVersion = (Get-Item -LiteralPath $csc).VersionInfo.ProductVersion

if (-not $Verify) {
    $null = [System.IO.Directory]::CreateDirectory($binDir)
    $argsList = @(
        '/nologo',
        '/target:library',
        '/platform:anycpu',
        '/optimize+',
        '/debug-',
        "/out:$outDll",
        $sourcePath
    )

    & $csc @argsList
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $outDll -PathType Leaf)) {
        throw "Failed to compile Lsdr.Sqlite.dll (exit code $LASTEXITCODE)."
    }

    $hash = (Get-FileHash -LiteralPath $outDll -Algorithm SHA256).Hash.ToLowerInvariant()
    return [PSCustomObject]@{
        AssemblyPath    = $outDll
        SizeBytes       = (Get-Item -LiteralPath $outDll).Length
        Sha256          = $hash
        Compiler        = $csc
        CompilerVersion = $compilerVersion
    }
}

if (-not (Test-Path -LiteralPath $outDll -PathType Leaf)) {
    throw "Committed SQLite adapter assembly not found: $outDll"
}

$powershell51 = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path -LiteralPath $powershell51 -PathType Leaf)) {
    throw 'Windows PowerShell 5.1 is required to verify Lsdr.Sqlite.dll provenance.'
}

function Get-IsolatedAssemblyFingerprint {
    param([Parameter(Mandatory)][string]$AssemblyPath)
    $scriptBody = @'
& {
    Set-StrictMode -Version Latest
    $ErrorActionPreference = 'Stop'
    $singleOp = New-Object 'System.Reflection.Emit.OpCode[]' 256
    $multiOp = New-Object 'System.Reflection.Emit.OpCode[]' 256
    foreach ($fi in [System.Reflection.Emit.OpCodes].GetFields([System.Reflection.BindingFlags]'Public,Static')) {
        if ($fi.FieldType -eq [System.Reflection.Emit.OpCode]) {
            $op = [System.Reflection.Emit.OpCode]$fi.GetValue($null)
            $val = ([int]$op.Value) -band 0xFFFF
            if ($val -lt 256) { $singleOp[$val] = $op }
            elseif (($val -band 0xFF00) -eq 0xFE00) { $multiOp[$val -band 0xFF] = $op }
        }
    }
    function Format-CustomAttributes {
        param([System.Collections.Generic.IList[System.Reflection.CustomAttributeData]]$Attributes)
        if ($null -eq $Attributes) { return '' }
        $items = @(
            foreach ($ca in $Attributes) {
                $ctorArgs = @($ca.ConstructorArguments | ForEach-Object { "$($_.ArgumentType.FullName)=$($_.Value)" }) -join ','
                $namedArgs = @($ca.NamedArguments | Sort-Object MemberName | ForEach-Object { "$($_.MemberName)=$($_.TypedValue.Value)" }) -join ','
                "$($ca.AttributeType.FullName)($ctorArgs|$namedArgs)"
            }
        ) | Sort-Object
        return ($items -join ';')
    }
    function Format-ResolvedIL {
        param([System.Reflection.Module]$Module,[byte[]]$IL)
        if ($null -eq $IL -or $IL.Length -eq 0) { return '' }
        $sb = New-Object System.Text.StringBuilder
        $i = 0
        while ($i -lt $IL.Length) {
            $offset = $i
            $code = $IL[$i]; $i++
            if ($code -eq 0xFE) {
                $op = $multiOp[$IL[$i]]; $i++
            } else {
                $op = $singleOp[$code]
            }
            $operandText = ''
            switch ($op.OperandType) {
                ([System.Reflection.Emit.OperandType]::InlineNone) { }
                ([System.Reflection.Emit.OperandType]::ShortInlineBrTarget) {
                    $rawByte = [int]$IL[$i]; $i += 1
                    $delta = if ($rawByte -ge 128) { $rawByte - 256 } else { $rawByte }
                    $operandText = "IL_$(($i + $delta).ToString('X4'))"
                }
                ([System.Reflection.Emit.OperandType]::InlineBrTarget) {
                    $delta = [BitConverter]::ToInt32($IL, $i); $i += 4
                    $operandText = "IL_$(($i + $delta).ToString('X4'))"
                }
                ([System.Reflection.Emit.OperandType]::ShortInlineI) {
                    $rawByte = [int]$IL[$i]; $i += 1
                    $valI = if ($rawByte -ge 128) { $rawByte - 256 } else { $rawByte }
                    $operandText = $valI.ToString()
                }
                ([System.Reflection.Emit.OperandType]::InlineI) {
                    $operandText = ([BitConverter]::ToInt32($IL, $i)).ToString(); $i += 4
                }
                ([System.Reflection.Emit.OperandType]::InlineI8) {
                    $operandText = ([BitConverter]::ToInt64($IL, $i)).ToString(); $i += 8
                }
                ([System.Reflection.Emit.OperandType]::ShortInlineR) {
                    $operandText = ([BitConverter]::ToSingle($IL, $i)).ToString('R'); $i += 4
                }
                ([System.Reflection.Emit.OperandType]::InlineR) {
                    $operandText = ([BitConverter]::ToDouble($IL, $i)).ToString('R'); $i += 8
                }
                ([System.Reflection.Emit.OperandType]::ShortInlineVar) {
                    $operandText = "V$($IL[$i])"; $i += 1
                }
                ([System.Reflection.Emit.OperandType]::InlineVar) {
                    $operandText = "V$([BitConverter]::ToUInt16($IL, $i))"; $i += 2
                }
                ([System.Reflection.Emit.OperandType]::InlineString) {
                    $tok = [BitConverter]::ToInt32($IL, $i); $i += 4
                    $s = $Module.ResolveString($tok)
                    $operandText = 'STR:' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s))
                }
                ([System.Reflection.Emit.OperandType]::InlineSig) {
                    $tok = [BitConverter]::ToInt32($IL, $i); $i += 4
                    $sig = $Module.ResolveSignature($tok)
                    $operandText = 'SIG:' + [BitConverter]::ToString($sig).Replace('-', '')
                }
                ([System.Reflection.Emit.OperandType]::InlineMethod) {
                    $tok = [BitConverter]::ToInt32($IL, $i); $i += 4
                    $mem = $Module.ResolveMember($tok)
                    $decl = if ($null -ne $mem.DeclaringType) { $mem.DeclaringType.FullName } else { '<global>' }
                    $operandText = "M:$decl::$($mem.ToString())"
                }
                ([System.Reflection.Emit.OperandType]::InlineField) {
                    $tok = [BitConverter]::ToInt32($IL, $i); $i += 4
                    $mem = $Module.ResolveMember($tok)
                    $decl = if ($null -ne $mem.DeclaringType) { $mem.DeclaringType.FullName } else { '<global>' }
                    $operandText = "F:$decl::$($mem.ToString())"
                }
                ([System.Reflection.Emit.OperandType]::InlineType) {
                    $tok = [BitConverter]::ToInt32($IL, $i); $i += 4
                    $typ = $Module.ResolveType($tok)
                    $operandText = "T:$($typ.FullName)"
                }
                ([System.Reflection.Emit.OperandType]::InlineTok) {
                    $tok = [BitConverter]::ToInt32($IL, $i); $i += 4
                    $mem = $Module.ResolveMember($tok)
                    $decl = if ($null -ne $mem.DeclaringType) { $mem.DeclaringType.FullName } else { '' }
                    $operandText = "TOK:$decl::$($mem.ToString())"
                }
                ([System.Reflection.Emit.OperandType]::InlineSwitch) {
                    $cnt = [BitConverter]::ToInt32($IL, $i); $i += 4
                    $base = $i + (4 * $cnt)
                    $targets = @()
                    for ($k = 0; $k -lt $cnt; $k++) {
                        $delta = [BitConverter]::ToInt32($IL, $i); $i += 4
                        $targets += "IL_$(($base + $delta).ToString('X4'))"
                    }
                    $operandText = "SW:[$($targets -join ',')]"
                }
                default { throw "Unsupported CIL operand type: $($op.OperandType)" }
            }
            $null = $sb.AppendFormat('{0:X4}:{1}({2});', $offset, $op.Name, $operandText)
        }
        return $sb.ToString()
    }
    $asmPath = $env:LSDR_VERIFY_ASM
    $asm = [System.Reflection.Assembly]::ReflectionOnlyLoad([System.IO.File]::ReadAllBytes($asmPath))
    $modules = @($asm.GetModules($true))
    if ($modules.Count -ne 1) { throw "Expected exactly 1 module in $asmPath, found $($modules.Count)." }
    $mod = $modules[0]
    $peKind = [System.Reflection.PortableExecutableKinds]::NotAPortableExecutableImage
    $machine = [System.Reflection.ImageFileMachine]::I386
    $mod.GetPEKind([ref]$peKind, [ref]$machine)
    if ($peKind -ne [System.Reflection.PortableExecutableKinds]::ILOnly) {
        throw "Expected ILOnly PEKind in $asmPath, got $peKind."
    }
    if ($null -ne $asm.EntryPoint) { throw 'Library assembly must not declare an EntryPoint.' }
    $resources = @($asm.GetManifestResourceNames())
    if ($resources.Count -ne 0) { throw "Unexpected manifest resources in $asmPath`: $($resources -join ', ')" }
    $flags = [System.Reflection.BindingFlags]'Public,NonPublic,Instance,Static,DeclaredOnly'
    if (@($mod.GetMethods($flags)).Count -ne 0 -or @($mod.GetFields($flags)).Count -ne 0) {
        throw "Unexpected global <Module> methods or fields in $asmPath."
    }
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("RUNTIME|$($asm.ImageRuntimeVersion)|PE=$peKind|$machine")
    $refs = @($asm.GetReferencedAssemblies() | Sort-Object FullName | ForEach-Object { $_.FullName })
    $lines.Add("REFS|$($refs -join ';')")
    $lines.Add("ASM_CA|$(Format-CustomAttributes -Attributes $asm.GetCustomAttributesData())")
    $lines.Add("MOD_CA|$(Format-CustomAttributes -Attributes $mod.GetCustomAttributesData())")
    $types = @($asm.GetTypes() | Sort-Object FullName)
    foreach ($t in $types) {
        $ifaces = @($t.GetInterfaces() | Sort-Object FullName | ForEach-Object { $_.FullName }) -join ','
        $baseName = if ($null -ne $t.BaseType) { $t.BaseType.FullName } else { '' }
        $lines.Add("TYPE|$($t.FullName)|$($t.Attributes)|$baseName|$ifaces|$(Format-CustomAttributes -Attributes $t.GetCustomAttributesData())")
        foreach ($f in @($t.GetFields($flags) | Sort-Object Name)) {
            if (($f.Attributes -band [System.Reflection.FieldAttributes]::HasFieldRVA) -ne 0) {
                throw "Unexpected HasFieldRVA static data blob on $($t.FullName).$($f.Name)."
            }
            $lit = if ($f.IsLiteral) { [string]$f.GetRawConstantValue() } else { '' }
            $lines.Add("  FIELD|$($f.Name)|$($f.FieldType.FullName)|$($f.Attributes)|$lit|$(Format-CustomAttributes -Attributes $f.GetCustomAttributesData())")
        }
        foreach ($p in @($t.GetProperties($flags) | Sort-Object Name)) {
            $lines.Add("  PROP|$($p.Name)|$($p.PropertyType.FullName)|$($p.Attributes)|$(Format-CustomAttributes -Attributes $p.GetCustomAttributesData())")
        }
        foreach ($e in @($t.GetEvents($flags) | Sort-Object Name)) {
            $lines.Add("  EVENT|$($e.Name)|$($e.EventHandlerType.FullName)|$($e.Attributes)|$(Format-CustomAttributes -Attributes $e.GetCustomAttributesData())")
        }
        $methods = @($t.GetConstructors($flags)) + @($t.GetMethods($flags))
        foreach ($m in ($methods | Sort-Object { $_.ToString() })) {
            $caStr = Format-CustomAttributes -Attributes $m.GetCustomAttributesData()
            $paramStr = @($m.GetParameters() | ForEach-Object {
                "$($_.Position):$($_.ParameterType.FullName):$($_.Attributes):$(Format-CustomAttributes -Attributes $_.GetCustomAttributesData())"
            }) -join ','
            $retStr = if ($m -is [System.Reflection.MethodInfo] -and $null -ne $m.ReturnParameter) {
                "$($m.ReturnType.FullName):$(Format-CustomAttributes -Attributes $m.ReturnParameter.GetCustomAttributesData())"
            } else { '' }
            $isPInvoke = ($m.Attributes -band [System.Reflection.MethodAttributes]::PinvokeImpl) -ne 0
            if ($isPInvoke) {
                if ($caStr -notmatch 'System\.Runtime\.InteropServices\.DllImportAttribute\(System\.String=winsqlite3\.dll\|') {
                    throw "Unexpected P/Invoke target in $($t.FullName).$($m.Name): $caStr"
                }
                if ($caStr -notmatch 'DefaultDllImportSearchPathsAttribute\(System\.Runtime\.InteropServices\.DllImportSearchPath=2048\|') {
                    throw "Missing System32 DllImportSearchPath on $($t.FullName).$($m.Name): $caStr"
                }
            }
            $body = $m.GetMethodBody()
            $ilResolved = ''
            $locals = ''
            $ehStr = ''
            if ($null -ne $body) {
                $ilBytes = $body.GetILAsByteArray()
                $ilResolved = Format-ResolvedIL -Module $mod -IL $ilBytes
                $locals = @($body.LocalVariables | ForEach-Object { "$($_.LocalIndex):$($_.LocalType.FullName):$($_.IsPinned)" }) -join ','
                $ehStr = @($body.ExceptionHandlingClauses | ForEach-Object {
                    $ct = if ($null -ne $_.CatchType) { $_.CatchType.FullName } else { '' }
                    "$($_.Flags):$($_.TryOffset)+$($_.TryLength)->$($_.HandlerOffset)+$($_.HandlerLength):$ct"
                }) -join ','
            }
            $lines.Add("  METHOD|$($m.ToString())|$($m.Attributes)|$($m.GetMethodImplementationFlags())|CA=$caStr|P=$paramStr|R=$retStr|LOCALS=$locals|EH=$ehStr|IL=$ilResolved")
        }
    }
    $lines.ToArray() | ConvertTo-Json -Depth 3
}
'@
    $prevAsm = $env:LSDR_VERIFY_ASM
    try {
        $env:LSDR_VERIFY_ASM = $AssemblyPath
        $raw = ($scriptBody + "`n`n") | & $powershell51 -NoProfile -NonInteractive -Command -
        if ($LASTEXITCODE -ne 0) {
            throw "Isolated assembly inspection failed for $AssemblyPath (exit code $LASTEXITCODE)."
        }
        $parsed = @((($raw -join "`n") | ConvertFrom-Json))
        if ($parsed.Count -eq 0) {
            throw "Isolated assembly inspection produced no fingerprint lines for $AssemblyPath."
        }
        return $parsed
    }
    finally {
        $env:LSDR_VERIFY_ASM = $prevAsm
    }
}

$tempDir = Join-Path ([IO.Path]::GetTempPath()) ('lsdr-sqlite-verify-' + [guid]::NewGuid().ToString('N'))
$null = [System.IO.Directory]::CreateDirectory($tempDir)
try {
    $rebuiltDll = Join-Path $tempDir 'Lsdr.Sqlite.dll'
    $argsList = @(
        '/nologo',
        '/target:library',
        '/platform:anycpu',
        '/optimize+',
        '/debug-',
        "/out:$rebuiltDll",
        $sourcePath
    )
    $compileOutput = & $csc @argsList 2>&1
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $rebuiltDll -PathType Leaf)) {
        throw "Reference compilation of LsdrSqlite.cs failed (exit code $LASTEXITCODE): $($compileOutput -join ' ')"
    }

    $committedLines = @(Get-IsolatedAssemblyFingerprint -AssemblyPath $outDll)
    $rebuiltLines = @(Get-IsolatedAssemblyFingerprint -AssemblyPath $rebuiltDll)
    $diffs = @(Compare-Object -ReferenceObject $rebuiltLines -DifferenceObject $committedLines)
    if ($diffs.Count -gt 0) {
        $first = "$($diffs[0].SideIndicator) $($diffs[0].InputObject)"
        throw "Committed Lsdr.Sqlite.dll does not match LsdrSqlite.cs ($($diffs.Count) structural/IL/token difference(s); first: $first)."
    }

    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $fpBytes = [System.Text.Encoding]::UTF8.GetBytes(($committedLines -join "`n"))
        $fpHash = [BitConverter]::ToString($sha.ComputeHash($fpBytes)).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }

    return [PSCustomObject]@{
        Verified          = $true
        AssemblyPath      = $outDll
        SourcePath        = $sourcePath
        SourceSha256      = (Get-FileHash -LiteralPath $sourcePath -Algorithm SHA256).Hash.ToLowerInvariant()
        AssemblySha256    = (Get-FileHash -LiteralPath $outDll -Algorithm SHA256).Hash.ToLowerInvariant()
        AssemblySizeBytes = (Get-Item -LiteralPath $outDll).Length
        FingerprintSha256 = $fpHash
        FingerprintLines  = $committedLines.Count
        Compiler          = $csc
        CompilerVersion   = $compilerVersion
    }
}
finally {
    if (Test-Path -LiteralPath $tempDir) {
        Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
