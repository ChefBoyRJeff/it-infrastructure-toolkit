#Requires -Version 7.2
<#
.SYNOPSIS
    Creates a new hire's Active Directory account with the groups defined for their role.
.DESCRIPTION
    1. Loads the role file (config/newhire-roles.psd1) and checks the role exists.
    2. Pre-flight, before anything is created: the manager exists, every group for the role exists, the target OU
       exists, and no account already uses the sAMAccountName or UPN. Any failure stops here with nothing changed.
    3. Creates the user with a random password that is never shown, logged or returned, and "must change password
       at next logon". The account stays disabled unless -Enable is given: on day one the service desk sets a
       first password with the person present and enables it.
    4. Sets "must change password at next logon" again and reads it back (pwdLastSet must be 0), then adds the
       role's groups. If any of this fails, the new account is deleted (rollback) so no half-provisioned account
       is left behind, and the script throws.
    5. Optional: -SyncServer starts an Entra Connect delta sync on that server over WinRM.

    Supports -WhatIf (shows what would be created, changes nothing) and -Confirm.

    Groups come from the role, not from the manager: the old version copied every group the manager belonged to,
    which gives a new hire the manager's privileged access as well.
.PARAMETER FirstName
    Letters, spaces, hyphens and apostrophes. 1 to 32 characters.
.PARAMETER LastName
    Letters, spaces, hyphens and apostrophes. 1 to 32 characters.
.PARAMETER Role
    A role defined in the role file, for example Dispatcher.
.PARAMETER Manager
    sAMAccountName of the manager. Must exist.
.PARAMETER SamAccountName
    Overrides the generated first.last name, for example when that name is already taken.
.PARAMETER Enable
    Create the account enabled. Default: disabled.
.PARAMETER RoleConfigPath
    Role file. Default: config/newhire-roles.psd1 next to this script.
.PARAMETER Server
    Domain controller to use for every read and write, so the pre-flight and the changes see the same data.
.PARAMETER Credential
    Account with rights to create users in the OU and change membership of the groups.
.PARAMETER SyncServer
    Entra Connect server to start a delta sync on. Optional.
.PARAMETER LogPath
    JSON-lines log file. Default: <temp>\it-toolkit-logs\NewHire-ProvisioningAutomation_<yyyyMMdd>.log
.EXAMPLE
    .\NewHire-ProvisioningAutomation.ps1 -FirstName Ana -LastName Reyes -Role Dispatcher -Manager toolkit.manager -Server lark-dc01.ad.larkspur.home.arpa -Credential $cred -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [Parameter(Mandatory)][ValidatePattern("^[\p{L}][\p{L} '\-]{0,31}$")][string]$FirstName,
    [Parameter(Mandatory)][ValidatePattern("^[\p{L}][\p{L} '\-]{0,31}$")][string]$LastName,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Role,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9._-]{1,20}$')][string]$Manager,
    [ValidatePattern('^[A-Za-z0-9._-]{1,20}$')][string]$SamAccountName,
    [switch]$Enable,
    [ValidateNotNullOrEmpty()][string]$RoleConfigPath = (Join-Path $PSScriptRoot 'config/newhire-roles.psd1'),
    [ValidateNotNullOrEmpty()][string]$Server,
    [pscredential]$Credential,
    [ValidateNotNullOrEmpty()][string]$SyncServer,
    [string]$LogPath
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'modules/ToolkitCommon/ToolkitCommon.psd1') -Force
$scriptName = 'NewHire-ProvisioningAutomation'
if (-not $LogPath) { $LogPath = Get-ToolkitLogPath -Script $scriptName }
# Progress is shown by default; -InformationAction Ignore hides it.
if (-not $PSBoundParameters.ContainsKey('InformationAction')) { $InformationPreference = 'Continue' }
function Log([string]$Message, [string]$Level = 'Info') {
    Write-ToolkitLog -Message $Message -Level $Level -Script $scriptName -Path $LogPath -InformationAction $InformationPreference -WarningAction $WarningPreference
}

# --- 1. Role file ---
if (-not (Test-Path -LiteralPath $RoleConfigPath -PathType Leaf)) { throw "Role file not found: $RoleConfigPath" }
$config = Import-PowerShellDataFile -LiteralPath $RoleConfigPath
foreach ($key in 'UpnSuffix', 'UserOU', 'Roles') {
    if (-not $config.ContainsKey($key) -or -not $config[$key]) { throw "Role file $RoleConfigPath has no $key" }
}
if (-not $config.Roles.ContainsKey($Role)) {
    throw "Unknown role '$Role'. Roles in ${RoleConfigPath}: $(($config.Roles.Keys | Sort-Object) -join ', ')"
}
$roleDef = $config.Roles[$Role]
$groups = @($roleDef.Groups)
if (-not $groups.Count) { throw "Role '$Role' has no groups in $RoleConfigPath" }

# --- Names ---
# A validated parameter cannot be reassigned to a value that fails its validation, so the name is built in $sam.
if ($SamAccountName) {
    $sam = $SamAccountName.ToLowerInvariant()
} else {
    # first.last, lower case, letters only (accents removed, so an accented e becomes e), at most 20 characters (AD limit).
    $plain = { param($s) (-join ($s.Normalize([Text.NormalizationForm]::FormD).ToCharArray() |
                    Where-Object { [Globalization.CharUnicodeInfo]::GetUnicodeCategory($_) -ne 'NonSpacingMark' })) -replace '[^A-Za-z]', '' }
    $sam = ('{0}.{1}' -f (& $plain $FirstName), (& $plain $LastName)).ToLowerInvariant()
    if ($sam.Length -gt 20) { $sam = $sam.Substring(0, 20).TrimEnd('.') }
    if ($sam -notmatch '^[a-z]+\.[a-z]+') { throw "Could not build a sAMAccountName from '$FirstName $LastName'; pass -SamAccountName" }
}
$upn = "$sam@$($config.UpnSuffix)"
$displayName = "$FirstName $LastName"

Assert-ToolkitModule -Name ActiveDirectory -InstallHint 'Install RSAT: Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0'
$ad = @{}
if ($Server) { $ad.Server = $Server }
if ($Credential) { $ad.Credential = $Credential }

Log "Start: $displayName ($sam) role=$Role manager=$Manager OU=$($config.UserOU)"

# --- 2. Pre-flight: read only ---
$problems = [Collections.Generic.List[string]]::new()
$escape = { param($v) $v -replace '([\\*()\x00])', { '\{0:x2}' -f [int][char]$_.Groups[1].Value } }

$mgr = Get-ADUser @ad -LDAPFilter "(sAMAccountName=$(& $escape $Manager))"
if (-not $mgr) { $problems.Add("manager '$Manager' not found") }

foreach ($g in $groups) {
    if (-not (Get-ADGroup @ad -LDAPFilter "(sAMAccountName=$(& $escape $g))")) { $problems.Add("group '$g' not found") }
}

try {
    Get-ADOrganizationalUnit @ad -Identity $config.UserOU | Out-Null
} catch {
    $problems.Add("OU '$($config.UserOU)' not found or not readable: $($_.Exception.Message)")
}

if (Get-ADUser @ad -LDAPFilter "(sAMAccountName=$(& $escape $sam))") {
    $problems.Add("an account with sAMAccountName '$sam' already exists; pass -SamAccountName to choose another")
}
if (Get-ADUser @ad -LDAPFilter "(userPrincipalName=$(& $escape $upn))") {
    $problems.Add("an account with UPN '$upn' already exists")
}
# The object name (CN) must be unique within the OU, separately from sAMAccountName.
if (-not ($problems -like "OU *") -and
    (Get-ADObject @ad -SearchBase $config.UserOU -SearchScope OneLevel -LDAPFilter "(cn=$(& $escape $displayName))")) {
    $problems.Add("an object named '$displayName' already exists in the OU; two people with the same name need a different -FirstName or -LastName form")
}

if ($problems.Count) {
    foreach ($p in $problems) { Log "Pre-flight: $p" 'Error' }
    throw "Pre-flight failed, nothing was created: $($problems -join '; ')"
}
Log "Pre-flight passed: manager, $($groups.Count) group(s), OU and names all OK"

# --- 3. Create ---
$target = "user $sam ($displayName) in $($config.UserOU), groups: $($groups -join ', '), enabled: $([bool]$Enable)"
if (-not $PSCmdlet.ShouldProcess($target, 'Create AD user')) {
    Log "WhatIf/declined: would create $target"
    return
}

$newUser = @{
    Name                  = $displayName
    DisplayName           = $displayName
    GivenName             = $FirstName
    Surname               = $LastName
    SamAccountName        = $sam
    UserPrincipalName     = $upn
    Department            = $roleDef.Department
    Title                 = $roleDef.Title
    Manager               = $mgr.DistinguishedName
    Path                  = $config.UserOU
    AccountPassword       = (New-ToolkitPassword -Length 24)
    Enabled               = [bool]$Enable
    ChangePasswordAtLogon = $true
    PassThru              = $true
}
$user = New-ADUser @ad @newUser
Log "Created $($user.DistinguishedName) (enabled: $([bool]$Enable))"

# --- 4. Must-change-password check and groups, with rollback ---
$added = [Collections.Generic.List[string]]::new()
try {
    # In the M9 live test New-ADUser -ChangePasswordAtLogon $true left pwdLastSet at the creation time instead of 0
    # (docs/incidents/m9-01), so the flag is set again on its own and read back. If it still is not 0, the account
    # is rolled back: an account whose first password is never forced to change must not be left behind.
    Set-ADUser @ad -Identity $user.DistinguishedName -ChangePasswordAtLogon $true
    $pwdLastSet = (Get-ADUser @ad -Identity $user.DistinguishedName -Properties pwdLastSet).pwdLastSet
    if ($pwdLastSet -ne 0) { throw "'must change password at next logon' did not stick (pwdLastSet is $pwdLastSet, expected 0)" }
    Log 'Must change password at next logon: set and verified (pwdLastSet 0)'

    foreach ($g in $groups) {
        Add-ADGroupMember @ad -Identity $g -Members $user.DistinguishedName
        $added.Add($g)
        Log "Added to $g"
    }
} catch {
    $reason = $_.Exception.Message
    Log "Provisioning failed after $($added.Count) of $($groups.Count) group(s): $reason. Rolling back." 'Error'
    try {
        # Deleting the user also removes it from the groups it was already added to.
        Remove-ADUser @ad -Identity $user.DistinguishedName -Confirm:$false
        Log "Rollback: deleted $($user.DistinguishedName)" 'Warning'
    } catch {
        Log "ROLLBACK FAILED, delete $($user.DistinguishedName) by hand: $($_.Exception.Message)" 'Error'
        throw "Provisioning failed ($reason) and the rollback also failed: delete $($user.DistinguishedName) by hand"
    }
    throw "Provisioning failed, account rolled back: $reason"
}

# --- 5. Optional sync ---
$synced = $false
if ($SyncServer) {
    $sync = @{ ComputerName = $SyncServer; ScriptBlock = { Start-ADSyncSyncCycle -PolicyType Delta }; ErrorAction = 'Stop' }
    if ($Credential) { $sync.Credential = $Credential }
    try {
        Invoke-Command @sync | Out-Null
        $synced = $true
        Log "Delta sync started on $SyncServer"
    } catch {
        # The account is complete in AD; the scheduled sync (every 30 minutes by default) will pick it up.
        Log "Delta sync on $SyncServer failed, the scheduled sync will pick the account up: $($_.Exception.Message)" 'Warning'
    }
}

[pscustomobject]@{
    SamAccountName    = $sam
    UserPrincipalName = $upn
    DistinguishedName = $user.DistinguishedName
    Role              = $Role
    Department        = $roleDef.Department
    Title             = $roleDef.Title
    Manager           = $Manager
    Groups            = @($added)
    Enabled           = [bool]$Enable
    SyncStarted       = $synced
    PasswordShown     = $false
}
