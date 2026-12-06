# Shared helpers for the hardened toolkit scripts (M9): a JSON-lines log, a module check and a random password.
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

Export-ModuleMember -Function Write-ToolkitLog, Get-ToolkitLogPath, Assert-ToolkitModule, New-ToolkitPassword
