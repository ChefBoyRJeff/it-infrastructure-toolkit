#Requires -Version 7.2
<#
.SYNOPSIS
    Reports enabled Active Directory user accounts that have not signed in within a threshold.
.DESCRIPTION
    Identifies stale accounts for security reviews, license reclamation and offboarding cleanup.

    Each enabled user in scope gets one of three results; only the first two are reported:
      Inactive       LastLogonDate is older than the cutoff.
      NeverLoggedOn  No sign-in recorded, and the account is older than the cutoff.
      (not reported) No sign-in recorded, but the account was created after the cutoff: a new hire who has not
                     started yet is not a stale account. The count is logged.

    LastLogonDate comes from lastLogonTimestamp, which domain controllers only update when the stored value is
    9 to 14 days old. A user can therefore look up to 14 days less active than they are, so -DaysInactive must be
    at least 15 to avoid flagging active users.

    The query runs on the domain controller (an LDAP filter for enabled users), not by downloading every account
    and filtering on this computer. Any AD error stops the script: an empty report must mean "no stale accounts",
    never "the query failed".

    Results are written to the pipeline and, when there are any, to a CSV file.
.PARAMETER DaysInactive
    Days since last sign-in to flag an account. 15 to 3650. Default 90.
.PARAMETER SearchBase
    Distinguished name of the OU to search. Default: the whole domain.
.PARAMETER Server
    Domain controller or domain to query. Needed when this computer is not joined to the domain.
.PARAMETER Credential
    Account to query AD as. Needed when the signed-in user has no rights in the domain.
.PARAMETER OutputPath
    CSV file. Its folder must exist. Default: .\InactiveAccounts_<yyyyMMdd>.csv
.PARAMETER LogPath
    JSON-lines log file. Default: <temp>\it-toolkit-logs\AD-InactiveAccountReport_<yyyyMMdd>.log
.EXAMPLE
    .\AD-InactiveAccountReport.ps1 -DaysInactive 90 -Server lark-dc01.ad.larkspur.home.arpa -Credential (Get-Credential)
.NOTES
    Needs the ActiveDirectory module (RSAT) and read access to user objects.
#>
[CmdletBinding()]
param(
    [ValidateRange(15, 3650)][int]$DaysInactive = 90,
    [ValidateNotNullOrEmpty()][string]$SearchBase,
    [ValidateNotNullOrEmpty()][string]$Server,
    [pscredential]$Credential,
    [ValidateNotNullOrEmpty()][string]$OutputPath = ".\InactiveAccounts_$(Get-Date -Format 'yyyyMMdd').csv",
    [string]$LogPath
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'modules/ToolkitCommon/ToolkitCommon.psd1') -Force
$scriptName = 'AD-InactiveAccountReport'
if (-not $LogPath) { $LogPath = Get-ToolkitLogPath -Script $scriptName }
# Progress is shown by default; -InformationAction Ignore hides it.
if (-not $PSBoundParameters.ContainsKey('InformationAction')) { $InformationPreference = 'Continue' }
function Log([string]$Message, [string]$Level = 'Info') {
    Write-ToolkitLog -Message $Message -Level $Level -Script $scriptName -Path $LogPath -InformationAction $InformationPreference -WarningAction $WarningPreference
}

$outDir = Split-Path -Path $OutputPath -Parent
if ($outDir -and -not (Test-Path -LiteralPath $outDir -PathType Container)) {
    throw "The folder for -OutputPath does not exist: $outDir"
}

Assert-ToolkitModule -Name ActiveDirectory -InstallHint 'Install RSAT: Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0'

$now = Get-Date
$cutoff = $now.AddDays(-$DaysInactive)
Log "Start: DaysInactive=$DaysInactive cutoff=$($cutoff.ToString('yyyy-MM-dd')) SearchBase=$(if ($SearchBase) { $SearchBase } else { '(domain)' }) Server=$(if ($Server) { $Server } else { '(default)' })"

# Enabled users only: bit 2 of userAccountControl (ACCOUNTDISABLE) not set. Evaluated by the domain controller.
$query = @{
    LDAPFilter = '(&(objectCategory=person)(objectClass=user)(!(userAccountControl:1.2.840.113556.1.4.803:=2)))'
    Properties = @('LastLogonDate', 'whenCreated', 'PasswordLastSet', 'mail')
}
if ($SearchBase) { $query.SearchBase = $SearchBase }
if ($Server) { $query.Server = $Server }
if ($Credential) { $query.Credential = $Credential }

try {
    $users = @(Get-ADUser @query)
} catch {
    Log "AD query failed: $($_.Exception.Message)" 'Error'
    throw "AD query failed, no report written: $($_.Exception.Message)"
}

$results = [Collections.Generic.List[object]]::new()
$newNeverLoggedOn = 0
foreach ($u in $users) {
    if ($null -ne $u.LastLogonDate) {
        if ($u.LastLogonDate -ge $cutoff) { continue }
        $status = 'Inactive'
        $days = [int][math]::Floor(($now - $u.LastLogonDate).TotalDays)
    } elseif ($u.whenCreated -ge $cutoff) {
        $newNeverLoggedOn++
        continue
    } else {
        $status = 'NeverLoggedOn'
        $days = $null
    }
    $results.Add([pscustomobject]@{
            Status            = $status
            Name              = $u.Name
            SamAccountName    = $u.SamAccountName
            Mail              = $u.mail
            LastLogonDate     = $u.LastLogonDate
            DaysSinceLogon    = $days
            WhenCreated       = $u.whenCreated
            PasswordLastSet   = $u.PasswordLastSet
            DistinguishedName = $u.DistinguishedName
        })
}

$inactive = @($results | Where-Object Status -EQ 'Inactive').Count
$never = @($results | Where-Object Status -EQ 'NeverLoggedOn').Count
Log "Scanned $($users.Count) enabled user(s): $inactive inactive, $never never logged on, $newNeverLoggedOn created after the cutoff and not reported"

if ($results.Count) {
    $results | Export-Csv -LiteralPath $OutputPath -Encoding utf8
    Log "Report saved to $OutputPath"
} else {
    Log 'No stale accounts found; no CSV written'
}
$results
