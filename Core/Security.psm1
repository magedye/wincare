#requires -Version 5.1
<#
.SYNOPSIS
    LSDR Security - Sensitive data masking, mandatory secret redaction, and path safety.
.DESCRIPTION
    Provides masking functions for user names, machine/host names, IPv4/IPv6 addresses,
    mandatory secret redaction consolidated with InspectorRedaction, and canonical path safety.
#>
Set-StrictMode -Version Latest

# Consolidated mandatory secret/control-character redaction regexes (kept directly in Security.psm1
# to avoid circular module nesting with InspectorCommon.psm1 -> Security.psm1).
$script:ControlStripRegex = [regex]::new('[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]', [System.Text.RegularExpressions.RegexOptions]::Compiled)
$script:AnsiRegex = [regex]::new('\x1B(?:\[[0-?]*[ -/]*[@-~]|\][^\x07]*(?:\x07|$))', [System.Text.RegularExpressions.RegexOptions]::Compiled)
$script:SecretNamesPattern = '(?:password|passwd|pwd|passphrase|secret|client[-_]?secret|api[-_]?key|access[-_]?token|refresh[-_]?token|id[-_]?token|token|connectionstring|connection[-_]?string|credential|sas[-_]?token)'
$script:SecretTriggerRegex = [regex]::new(
    ('(?:-(?:encodedcommand|enc|en|ec|e)\s|://|\bAuthorization\s*:|\bBearer\s+|' + $script:SecretNamesPattern + '\b|[?&](?:sig|signature|key|code|token|x-amz-signature|x-amz-credential|x-goog-signature|access_token)=|\b(?:sk-|gh[pousr]_|github_pat_|AKIA|eyJ)|[A-Za-z0-9+/]{80,})'),
    [System.Text.RegularExpressions.RegexOptions]::Compiled -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
)
$script:EncodedCommandRegex = [regex]::new('(-(?>encodedcommand|enc|en|ec|e)\s+)(?:"[^"]*"|''[^'']*''|\S+)', [System.Text.RegularExpressions.RegexOptions]::Compiled -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$script:UriCredsRegex = [regex]::new('([a-z][a-z0-9+.-]*://)[^\s/@:]+:[^\s/@]+@', [System.Text.RegularExpressions.RegexOptions]::Compiled -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$script:AuthHeaderRegex = [regex]::new('(\bAuthorization\s*:\s*(?:Bearer|Basic)\s+)[^\s,;]+', [System.Text.RegularExpressions.RegexOptions]::Compiled -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$script:BearerRegex = [regex]::new('(\bBearer\s+)[A-Za-z0-9_./+=-]+', [System.Text.RegularExpressions.RegexOptions]::Compiled -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$script:NamedSecretRegex = [regex]::new(('((?<![A-Za-z0-9_])(?:--?|\$env:|\$)?' + $script:SecretNamesPattern + '\b["'']?\s*(?:=|:|\s)\s*)(?:"[^"]*"|''[^'']*''|[^\s;,}&]+)'), [System.Text.RegularExpressions.RegexOptions]::Compiled -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$script:QuerySecretRegex = [regex]::new('([?&](?:sig|signature|key|code|token|x-amz-signature|x-amz-credential|x-goog-signature|access_token)=)[^&\s]+', [System.Text.RegularExpressions.RegexOptions]::Compiled -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$script:TokenPrefixRegex = [regex]::new('\b(?:sk-[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9_]{16,}|github_pat_[A-Za-z0-9_]{16,}|AKIA[A-Z0-9]{16})\b', [System.Text.RegularExpressions.RegexOptions]::Compiled)
$script:JwtRegex = [regex]::new('\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b', [System.Text.RegularExpressions.RegexOptions]::Compiled)
$script:OpaqueBase64Regex = [regex]::new('(?<![A-Za-z0-9+/])[A-Za-z0-9+/]{80,}={0,2}(?![A-Za-z0-9+/])', [System.Text.RegularExpressions.RegexOptions]::Compiled)

$script:LsdrUserFieldRegex = [regex]::new('^(?:.*_)?(?:user|username|userid|owner|account|accountname|sid)(?:_.*)?$|^(?:user|owner|account)(?:name|id)?$', [System.Text.RegularExpressions.RegexOptions]::Compiled -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$script:LsdrHostFieldRegex = [regex]::new('^(?:machinename|computername|hostname|hostid|host_name|host_id|fqdn)$', [System.Text.RegularExpressions.RegexOptions]::Compiled -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$script:LsdrIpFieldRegex = [regex]::new('^(?:ip|ipv4|ipv6|ipaddress|ip_address|localaddress|remoteaddress|localip|remoteip|gateway|defaultgateway|dns|dnsserver|dnsservers|nameserver|address)$', [System.Text.RegularExpressions.RegexOptions]::Compiled -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$script:LsdrIpv4TokenRegex = [regex]::new('\b(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\b', [System.Text.RegularExpressions.RegexOptions]::Compiled)
$script:LsdrIpv6TokenRegex = [regex]::new('(?<![A-Fa-f0-9:])(?:(?:[A-Fa-f0-9]{1,4}:){2,7}[A-Fa-f0-9]{1,4}|(?:[A-Fa-f0-9]{1,4}:){1,6}:[A-Fa-f0-9]{0,4}|:(?::[A-Fa-f0-9]{1,4}){1,6}|::(?:[A-Fa-f0-9]{1,4}:){0,5}[A-Fa-f0-9]{1,4})(?:%[A-Za-z0-9._-]+)?(?![A-Fa-f0-9:])', [System.Text.RegularExpressions.RegexOptions]::Compiled)

function Test-LsdrIpValue {
    param([AllowNull()][string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $false }
    if ($script:LsdrIpv4TokenRegex.IsMatch($Value) -or $script:LsdrIpv6TokenRegex.IsMatch($Value)) { return $true }
    $cand = ($Value.Trim() -split '%')[0]
    $parsed = $null
    return [System.Net.IPAddress]::TryParse($cand, [ref]$parsed)
}

function Protect-LsdrMandatorySecretText {
    param([AllowNull()][AllowEmptyString()][string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { return $Value }
    $out = $Value
    if ($script:ControlStripRegex.IsMatch($out)) {
        $out = $script:AnsiRegex.Replace($out, '')
        $out = $script:ControlStripRegex.Replace($out, '')
    }
    if (-not $script:SecretTriggerRegex.IsMatch($out)) { return $out }
    $out = $script:EncodedCommandRegex.Replace($out, '$1[REDACTED-ENCODED-COMMAND]')
    $out = $script:UriCredsRegex.Replace($out, '$1[REDACTED]@')
    $out = $script:AuthHeaderRegex.Replace($out, '$1[REDACTED]')
    $out = $script:BearerRegex.Replace($out, '$1[REDACTED]')
    $out = $script:NamedSecretRegex.Replace($out, '$1[REDACTED]')
    $out = $script:QuerySecretRegex.Replace($out, '$1[REDACTED]')
    $out = $script:TokenPrefixRegex.Replace($out, '[REDACTED-TOKEN]')
    $out = $script:JwtRegex.Replace($out, '[REDACTED-JWT]')
    $out = $script:OpaqueBase64Regex.Replace($out, '[REDACTED-OPAQUE-PAYLOAD]')
    return $out
}

function Protect-LsdrSensitiveString {
    <#
    .SYNOPSIS
        Masks a sensitive string value, preserving only a hint of the original.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Value,

        [char]$MaskChar = '*',

        [ValidateRange(0, 4)]
        [int]$RevealChars = 2
    )

    if ([string]::IsNullOrEmpty($Value)) {
        return $Value
    }

    $sanitized = Protect-LsdrMandatorySecretText -Value $Value
    if ($sanitized -ne $Value) {
        return $sanitized
    }

    if ($Value.Length -le $RevealChars) {
        return [string]::new($MaskChar, $Value.Length)
    }

    $revealed = $Value.Substring(0, $RevealChars)
    $masked = [string]::new($MaskChar, $Value.Length - $RevealChars)
    return $revealed + $masked
}

function Protect-LsdrIpAddress {
    <#
    .SYNOPSIS
        Masks the last octets of IPv4 addresses or last groups of IPv6 addresses
        while preserving surrounding non-sensitive text.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$IpAddress
    )

    if ([string]::IsNullOrEmpty($IpAddress)) {
        return $IpAddress
    }

    $trimmed = $IpAddress.Trim()

    # Exact IPv4
    if ($trimmed -match '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$') {
        $parts = $trimmed.Split('.')
        return "$($parts[0]).$($parts[1]).*.*"
    }

    # Exact IPv6
    $parsedIp = $null
    $candidateIp = ($trimmed -split '%')[0]
    if ($candidateIp.Contains(':') -and [System.Net.IPAddress]::TryParse($candidateIp, [ref]$parsedIp) -and $parsedIp.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6) {
        $parts = $candidateIp.Split(':')
        if ($parts.Count -gt 4) {
            $visible = $parts[0..($parts.Count - 5)] -join ':'
            return "${visible}:****"
        }
        return '****'
    }

    # Inline IPv4 / IPv6 inside compound values (e.g., comma-separated DNS list)
    $masked = $script:LsdrIpv4TokenRegex.Replace($IpAddress, {
        param($m)
        $octets = $m.Value.Split('.')
        "$($octets[0]).$($octets[1]).*.*"
    })
    $masked = $script:LsdrIpv6TokenRegex.Replace($masked, '****')
    if ($masked -ne $IpAddress) {
        return $masked
    }

    return Protect-LsdrSensitiveString -Value $IpAddress
}

function Protect-LsdrObject {
    <#
    .SYNOPSIS
        Recursively masks sensitive fields and applies mandatory secret redaction
        to an object based on privacy configuration.
    .PARAMETER InputObject
        The object to mask.
    .PARAMETER PrivacyConfig
        Optional privacy configuration section. Mandatory secret redaction always runs.
    .PARAMETER Depth
        Internal recursion depth guard.
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [object]$InputObject,

        [AllowNull()]
        [PSCustomObject]$PrivacyConfig = $null,

        [int]$Depth = 0
    )

    if ($null -eq $InputObject) {
        return $null
    }
    if ($Depth -gt 24) {
        return '[OMITTED: depth limit]'
    }

    $maskUserName = $false
    $maskMachineName = $false
    $maskIps = $false

    if ($null -ne $PrivacyConfig) {
        $pUser = $PrivacyConfig.PSObject.Properties['maskUserName']
        if ($null -ne $pUser) { $maskUserName = [bool]$pUser.Value }
        $pMachine = $PrivacyConfig.PSObject.Properties['maskMachineName']
        if ($null -ne $pMachine) { $maskMachineName = [bool]$pMachine.Value }
        $pIp = $PrivacyConfig.PSObject.Properties['maskIpAddressesInShareSafe']
        if ($null -ne $pIp) { $maskIps = [bool]$pIp.Value }
    }

    if ($InputObject -is [string]) {
        return (Protect-LsdrMandatorySecretText -Value $InputObject)
    }

    if ($InputObject -is [System.DateTime] -or $InputObject -is [System.DateTimeOffset] -or $InputObject -is [System.ValueType]) {
        return $InputObject
    }

    $nextDepth = $Depth + 1

    if ($InputObject -is [System.Collections.IDictionary]) {
        $outDict = [ordered]@{}
        foreach ($key in $InputObject.Keys) {
            $kName = [string]$key
            $val = $InputObject[$key]
            if ($val -is [string]) {
                $val = Protect-LsdrMandatorySecretText -Value $val
                if ($maskUserName -and $script:LsdrUserFieldRegex.IsMatch($kName)) {
                    $val = Protect-LsdrSensitiveString -Value $val
                }
                elseif ($maskMachineName -and $script:LsdrHostFieldRegex.IsMatch($kName)) {
                    $val = Protect-LsdrSensitiveString -Value $val
                }
                elseif ($maskIps -and $script:LsdrIpFieldRegex.IsMatch($kName) -and (Test-LsdrIpValue -Value $val)) {
                    $val = Protect-LsdrIpAddress -IpAddress $val
                }
                $outDict[$kName] = $val
            }
            else {
                $outDict[$kName] = Protect-LsdrObject -InputObject $val -PrivacyConfig $PrivacyConfig -Depth $nextDepth
            }
        }
        return [PSCustomObject]$outDict
    }

    if ($InputObject -is [System.Array] -or $InputObject -is [System.Collections.IList]) {
        $list = [System.Collections.Generic.List[object]]::new()
        foreach ($item in $InputObject) {
            $list.Add((Protect-LsdrObject -InputObject $item -PrivacyConfig $PrivacyConfig -Depth $nextDepth))
        }
        return ,$list.ToArray()
    }

    if ($InputObject -is [PSCustomObject]) {
        $safe = [ordered]@{}
        foreach ($prop in $InputObject.PSObject.Properties) {
            $pName = $prop.Name
            $pVal = $prop.Value

            if ($pVal -is [string]) {
                $pVal = Protect-LsdrMandatorySecretText -Value $pVal
                if ($maskUserName -and $script:LsdrUserFieldRegex.IsMatch($pName)) {
                    $pVal = Protect-LsdrSensitiveString -Value $pVal
                }
                elseif ($maskMachineName -and $script:LsdrHostFieldRegex.IsMatch($pName)) {
                    $pVal = Protect-LsdrSensitiveString -Value $pVal
                }
                elseif ($maskIps -and $script:LsdrIpFieldRegex.IsMatch($pName) -and (Test-LsdrIpValue -Value $pVal)) {
                    $pVal = Protect-LsdrIpAddress -IpAddress $pVal
                }
                $safe[$pName] = $pVal
            }
            elseif ($pVal -is [System.Array] -or $pVal -is [System.Collections.IList]) {
                $itemList = [System.Collections.Generic.List[object]]::new()
                foreach ($el in $pVal) {
                    if ($el -is [string] -and $maskIps -and $script:LsdrIpFieldRegex.IsMatch($pName) -and (Test-LsdrIpValue -Value $el)) {
                        $itemList.Add((Protect-LsdrIpAddress -IpAddress (Protect-LsdrMandatorySecretText -Value $el)))
                    }
                    else {
                        $itemList.Add((Protect-LsdrObject -InputObject $el -PrivacyConfig $PrivacyConfig -Depth $nextDepth))
                    }
                }
                $safe[$pName] = $itemList.ToArray()
            }
            elseif ($pVal -is [PSCustomObject] -or $pVal -is [System.Collections.IDictionary]) {
                $safe[$pName] = Protect-LsdrObject -InputObject $pVal -PrivacyConfig $PrivacyConfig -Depth $nextDepth
            }
            else {
                $safe[$pName] = $pVal
            }
        }
        return [PSCustomObject]$safe
    }

    return $InputObject
}

function Test-LsdrPathSafe {
    <#
    .SYNOPSIS
        Checks an absolute local path and its ancestors before accessing it.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$ApprovedRoot,
        [switch]$MustExist
    )

    try {
        $windows = -not $PSVersionTable.ContainsKey('Platform') -or $PSVersionTable.Platform -eq 'Win32NT'
        if (-not [IO.Path]::IsPathRooted($Path) -or $Path -match '^[\\/]{2}|[\x00-\x1f"]') { return $false }
        if ($windows -and $Path -notmatch '^[A-Za-z]:[\\/][^:]*$') { return $false }
        $fullPath = [IO.Path]::GetFullPath($Path)
        $driveRoot = [IO.Path]::GetPathRoot($fullPath)
        $comparison = if ($windows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
        if ($ApprovedRoot) {
            $root = [IO.Path]::GetFullPath($ApprovedRoot).TrimEnd([char[]]@('\', '/'))
            $prefix = $root + [IO.Path]::DirectorySeparatorChar
            if (-not $fullPath.Equals($root, $comparison) -and -not $fullPath.StartsWith($prefix, $comparison)) { return $false }
        }
        if ($windows -and [IO.DriveInfo]::new($driveRoot).DriveType -eq [IO.DriveType]::Network) { return $false }

        $cursor = $driveRoot
        $item = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
        foreach ($segment in $fullPath.Substring($driveRoot.Length).Split([char[]]@('\', '/'), [StringSplitOptions]::RemoveEmptyEntries)) {
            $cursor = Join-Path $cursor $segment
            try {
                $item = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
            }
            catch {
                return (-not $MustExist -and $_.CategoryInfo.Category -eq [Management.Automation.ErrorCategory]::ObjectNotFound)
            }
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
        }
        return $true
    }
    catch {
        return $false
    }
}

function Test-LsdrProhibitedCommand {
    <#
    .SYNOPSIS
        Checks script content for prohibited commands.
    .PARAMETER Content
        Script content to check.
    .OUTPUTS
        PSCustomObject with IsClean and Violations.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [string]$Content
    )

    $prohibited = @(
        'Invoke-Expression'
        'iex '
        'iex('
        '-EncodedCommand'
        'Set-ExecutionPolicy'
        'Enter-PSSession'
        'Invoke-Command'
        'New-PSSession'
        'Add-Type'
        'DllImport'
        '[ScriptBlock]::Create'
    )

    $violations = [System.Collections.Generic.List[string]]::new()

    foreach ($pattern in $prohibited) {
        if ($Content.IndexOf($pattern, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
            $violations.Add("Prohibited command detected: $pattern")
        }
    }

    return [PSCustomObject]@{
        IsClean    = ($violations.Count -eq 0)
        Violations = $violations.ToArray()
    }
}

Export-ModuleMember -Function @(
    'Protect-LsdrSensitiveString'
    'Protect-LsdrIpAddress'
    'Protect-LsdrObject'
    'Test-LsdrPathSafe'
    'Test-LsdrProhibitedCommand'
)
