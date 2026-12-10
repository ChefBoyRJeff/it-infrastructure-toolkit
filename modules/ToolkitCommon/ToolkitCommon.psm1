# Shared helpers for the hardened toolkit scripts (M9): a JSON-lines log, a module check and a random password.
# M12 added a UTC date converter and a Microsoft Graph sign-in helper for the Graph scripts.
# Kept small on purpose: each script still reads top to bottom on its own; this module only removes repetition.
Set-StrictMode -Version Latest

function Write-ToolkitLog {
    <#
    .SYNOPSIS
    Writes one log entry to the information stream and, if a log file is set, appends it as one JSON line.
    .DESCRIPTION
    JSON lines (one object per line) can be read back with Get-Content | ConvertFrom-Json, filtered by level
    or script, and loaded into Log Analytics or Excel without parsing free text.
    .PARAMETER Path
    Log file. Its folder is created if missing. Leave empty to log to the information stream only.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('Info', 'Warning', 'Error')][string]$Level = 'Info',
        [string]$Script = 'toolkit',
        [string]$Path
    )
    $entry = [ordered]@{
        time    = (Get-Date).ToString('o')
        level   = $Level
        script  = $Script
        message = $Message
    }
    switch ($Level) {
        'Warning' { Write-Warning $Message }
        default { Write-Information "[$Level] $Message" }
    }
    if ($Path) {
        $dir = Split-Path -Path $Path -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        Add-Content -LiteralPath $Path -Value ($entry | ConvertTo-Json -Compress) -Encoding utf8
    }
}

function Get-ToolkitLogPath {
    <#
    .SYNOPSIS
    Returns the default log file for a script: <temp>\it-toolkit-logs\<script>_<yyyyMMdd>.log
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Script)
    $dir = Join-Path ([IO.Path]::GetTempPath()) 'it-toolkit-logs'
    Join-Path $dir ('{0}_{1}.log' -f $Script, (Get-Date -Format 'yyyyMMdd'))
}

function Assert-ToolkitModule {
    <#
    .SYNOPSIS
    Imports a module, or throws one clear message that says how to install it.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$InstallHint
    )
    if (-not (Get-Module -ListAvailable -Name $Name)) {
        throw "The $Name module is not installed. $InstallHint"
    }
    Import-Module -Name $Name -ErrorAction Stop
}

function New-ToolkitPassword {
    <#
    .SYNOPSIS
    Returns a random password as a SecureString. The plain text is never returned or written anywhere.
    .DESCRIPTION
    Uses the operating system's cryptographic random number generator (not Get-Random, which is predictable).
    Every password has at least one upper-case letter, lower-case letter, digit and symbol, which meets the
    default Active Directory complexity rule. Look-alike characters (0/O, 1/l/I) are left out.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only returns a value; changes nothing on the system')]
    [CmdletBinding()]
    [OutputType([securestring])]
    param([ValidateRange(14, 128)][int]$Length = 20)

    $sets = @(
        'ABCDEFGHJKLMNPQRSTUVWXYZ'
        'abcdefghijkmnopqrstuvwxyz'
        '23456789'
        '!#$%&*+-=?@^_'
    )
    $all = -join $sets
    $chars = [Collections.Generic.List[char]]::new()
    foreach ($set in $sets) { $chars.Add($set[[Security.Cryptography.RandomNumberGenerator]::GetInt32($set.Length)]) }
    while ($chars.Count -lt $Length) { $chars.Add($all[[Security.Cryptography.RandomNumberGenerator]::GetInt32($all.Length)]) }
    # Fisher-Yates shuffle so the guaranteed characters are not always the first four.
    for ($i = $chars.Count - 1; $i -gt 0; $i--) {
        $j = [Security.Cryptography.RandomNumberGenerator]::GetInt32($i + 1)
        $tmp = $chars[$i]; $chars[$i] = $chars[$j]; $chars[$j] = $tmp
    }
    $secure = [securestring]::new()
    foreach ($c in $chars) { $secure.AppendChar($c) }
    $chars.Clear()
    $secure.MakeReadOnly()
    $secure
}

function ConvertTo-ToolkitUtcDate {
    <#
    .SYNOPSIS
    Returns a date as a UTC DateTime, or $null when there is no date.
    .DESCRIPTION
    Microsoft Graph sends timestamps in UTC, but depending on the module version and on whether the value came
    through a cmdlet, a REST call or implicit remoting, it can arrive as a DateTimeOffset, a DateTime or an ISO 8601
    string. A DateTime with no time zone (Kind Unspecified) is treated as UTC, because that is what Graph sends.
    Intune reports a device that never synced as 0001-01-01, which is returned as $null too.
    #>
    [CmdletBinding()]
    [OutputType([datetime])]
    param([AllowNull()][object]$Value)
    if ($null -eq $Value -or ($Value -is [string] -and -not $Value.Trim())) { return $null }
    $utc = switch ($Value) {
        { $_ -is [datetimeoffset] } { $_.UtcDateTime; break }
        { $_ -is [datetime] } {
            if ($_.Kind -eq [DateTimeKind]::Local) { $_.ToUniversalTime() } else { [datetime]::SpecifyKind($_, [DateTimeKind]::Utc) }
            break
        }
        default {
            [datetimeoffset]::Parse([string]$_, [Globalization.CultureInfo]::InvariantCulture,
                [Globalization.DateTimeStyles]::AssumeUniversal).UtcDateTime
        }
    }
    if ($utc.Year -le 1) { return $null }
    $utc
}

function Connect-ToolkitGraph {
    <#
    .SYNOPSIS
    Reuses the current Microsoft Graph session when it already has the scopes a script needs; otherwise signs in.
    .DESCRIPTION
    An app-only session (certificate or managed identity) has no delegated scopes to compare, so it is reused as is
    and Graph itself refuses any call the app has no permission for.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string[]]$Scopes)
    $ctx = Get-MgContext
    if ($ctx) {
        if ("$($ctx.AuthType)" -eq 'AppOnly') { return 'app-only session reused' }
        $have = @($ctx.Scopes)
        $missing = @($Scopes | Where-Object { $have -notcontains $_ })
        if (-not $missing.Count) { return 'existing session reused' }
    }
    Connect-MgGraph -Scopes $Scopes -NoWelcome
    'signed in'
}

Export-ModuleMember -Function Write-ToolkitLog, Get-ToolkitLogPath, Assert-ToolkitModule, New-ToolkitPassword, ConvertTo-ToolkitUtcDate, Connect-ToolkitGraph
