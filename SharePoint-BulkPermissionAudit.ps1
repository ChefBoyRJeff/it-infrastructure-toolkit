#Requires -Version 7.2
<#
.SYNOPSIS
    Lists who has access to a set of SharePoint Online sites, with permission levels, and flags risky grants.
.DESCRIPTION
    For each site the script reads the site's SharePoint groups (with their permission levels and members) and the
    site's users, and writes one row per person or group per way they get access:
      SiteCollectionAdmin   the account is a site collection administrator
      Group: <title>        the account is a member of that SharePoint group; Access is the group's permission levels
      NotInAnyGroup         the account is on the site's user list but in no SharePoint group and not an admin. That
                            is either a permission granted directly (not visible through this module) or someone who
                            only visited once; check it on the site's Advanced permissions page.

    Each row is flagged when it matters in an access review:
      Broad          the "Everyone" or "Everyone except external users" claim, which opens the site to the whole
                     organization
      External       a guest account (#ext# in the login) or a SharePoint-only external user (urn:spo:guest)
      HighPrivilege  site collection administrator, or a group with Full Control

    A site that fails (no access, wrong URL) is logged and skipped, and the other sites are still audited; if every
    site fails, the script stops without writing a report.

    Limits: the SharePoint Online module shows SharePoint groups and site admins. Permissions granted directly to a
    person, and item-level sharing on files and folders, are not listed (they would need PnP PowerShell or the
    SharePoint REST API).
.PARAMETER SiteUrls
    One or more site collection URLs (https).
.PARAMETER AdminUrl
    The tenant admin URL, for example https://contoso-admin.sharepoint.com. When given, the script signs in with
    Connect-SPOService first. Leave it out if you already ran Connect-SPOService in this session.
.PARAMETER OutputPath
    CSV file. Its folder must exist. Default: .\SPO_PermissionAudit_<yyyyMMdd>.csv
.PARAMETER LogPath
    JSON-lines log file. Default: <temp>\it-toolkit-logs\SharePoint-BulkPermissionAudit_<yyyyMMdd>.log
.EXAMPLE
    .\SharePoint-BulkPermissionAudit.ps1 -AdminUrl https://contoso-admin.sharepoint.com -SiteUrls https://contoso.sharepoint.com/sites/HR
.NOTES
    Needs the Microsoft.Online.SharePoint.PowerShell module. On PowerShell 7 Microsoft requires it to be loaded with
    -UseWindowsPowerShell, which this script does. The account must be a SharePoint administrator and a site
    collection administrator of each site.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ $u = $null; [uri]::TryCreate($_, 'Absolute', [ref]$u) -and $u.Scheme -eq 'https' }, ErrorMessage = 'Each site URL must be an absolute https URL: {0}')]
    [string[]]$SiteUrls,
    [ValidatePattern('^https://[^/]+-admin\.sharepoint\.', ErrorMessage = 'The admin URL looks like https://<tenant>-admin.sharepoint.com: {0}')]
    [string]$AdminUrl,
    [ValidateNotNullOrEmpty()][string]$OutputPath = ".\SPO_PermissionAudit_$(Get-Date -Format 'yyyyMMdd').csv",
    [string]$LogPath
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'modules/ToolkitCommon/ToolkitCommon.psd1') -Force
$scriptName = 'SharePoint-BulkPermissionAudit'
if (-not $LogPath) { $LogPath = Get-ToolkitLogPath -Script $scriptName }
if (-not $PSBoundParameters.ContainsKey('InformationAction')) { $InformationPreference = 'Continue' }
function Log([string]$Message, [string]$Level = 'Info') {
    Write-ToolkitLog -Message $Message -Level $Level -Script $scriptName -Path $LogPath -InformationAction $InformationPreference -WarningAction $WarningPreference
}

$outDir = Split-Path -Path $OutputPath -Parent
if ($outDir -and -not (Test-Path -LiteralPath $outDir -PathType Container)) {
    throw "The folder for -OutputPath does not exist: $outDir"
}

$spoModule = 'Microsoft.Online.SharePoint.PowerShell'
if (-not (Get-Module -ListAvailable -Name $spoModule)) {
    throw "The $spoModule module is not installed. Install-Module $spoModule -Scope CurrentUser"
}
# Microsoft: on PowerShell 7 this module must be loaded with -UseWindowsPowerShell. It then runs in a Windows
# PowerShell 5.1 session behind the scenes, and its results come back as serialized copies (plain values and lists).
Import-Module -Name $spoModule -UseWindowsPowerShell -WarningAction SilentlyContinue

if ($AdminUrl) {
    try {
        Connect-SPOService -Url $AdminUrl
    } catch {
        Log "Connect-SPOService failed: $($_.Exception.Message)" 'Error'
        throw "Connect-SPOService failed, no report written: $($_.Exception.Message)"
    }
}
$sites = @($SiteUrls | ForEach-Object { $_.TrimEnd('/') } | Select-Object -Unique)
Log "Start: $($sites.Count) site(s), $(if ($AdminUrl) { 'signed in with -AdminUrl' } else { 'using the existing Connect-SPOService session' })"

function Get-PrincipalKind([string]$Login, [string]$Name, $IsGroup) {
    if ($Login -eq 'c:0(.s|true' -or $Name -eq 'Everyone') { return 'Everyone' }
    if ($Login -like 'c:0-.f|rolemanager|spo-grid-all-users*' -or $Name -eq 'Everyone except external users') { return 'EveryoneExceptExternal' }
    if ($Login -like '*#ext#*' -or $Login -like '*urn:spo:guest*') { return 'External' }
    if ($IsGroup -eq $true) { return 'SecurityGroup' }
    'User'
}

$rows = [Collections.Generic.List[object]]::new()
$failed = [Collections.Generic.List[string]]::new()
foreach ($site in $sites) {
    try {
        $users = @(Get-SPOUser -Site $site -Limit All)
        $groups = @(Get-SPOSiteGroup -Site $site)
    } catch {
        $failed.Add($site)
        Log "Skipped $site : $($_.Exception.Message)" 'Error'
        continue
    }
    $byLogin = @{}
    foreach ($u in $users) { if ($u.LoginName) { $byLogin["$($u.LoginName)".ToLowerInvariant()] = $u } }
    $inGroup = [Collections.Generic.HashSet[string]]::new()

    $add = {
        param($login, $via, $access)
        $u = $byLogin["$login".ToLowerInvariant()]
        $name = if ($u) { "$($u.DisplayName)" } else { '' }
        $kind = Get-PrincipalKind -Login $login -Name $name -IsGroup $(if ($u) { $u.IsGroup } else { $null })
        $rows.Add([pscustomobject]@{
                SiteUrl       = $site
                Principal     = $login
                DisplayName   = $name
                Kind          = $kind
                Via           = $via
                Access        = $access
                Broad         = ($kind -in 'Everyone', 'EveryoneExceptExternal')
                External      = ($kind -eq 'External')
                HighPrivilege = ($via -eq 'SiteCollectionAdmin' -or ($access -split ';') -contains 'Full Control')
            })
    }

    foreach ($u in $users | Where-Object { $_.IsSiteAdmin -eq $true }) {
        & $add "$($u.LoginName)" 'SiteCollectionAdmin' 'Site collection administrator'
        [void]$inGroup.Add("$($u.LoginName)".ToLowerInvariant())
    }
    foreach ($g in $groups) {
        $roles = @($g.Roles | Where-Object { $_ }) -join ';'
        if (-not $roles) { $roles = '(no permission level on the site)' }
        foreach ($login in @($g.Users | Where-Object { $_ })) {
            & $add "$login" "Group: $($g.Title)" $roles
            [void]$inGroup.Add("$login".ToLowerInvariant())
        }
    }
    foreach ($u in $users) {
        if (-not $u.LoginName -or $inGroup.Contains("$($u.LoginName)".ToLowerInvariant())) { continue }
        & $add "$($u.LoginName)" 'NotInAnyGroup' '(check Advanced permissions)'
    }

    $siteRows = @($rows | Where-Object SiteUrl -EQ $site)
    Log ("Audited {0}: {1} group(s), {2} row(s), {3} broad, {4} external, {5} high privilege" -f $site, $groups.Count, $siteRows.Count,
        @($siteRows | Where-Object Broad).Count, @($siteRows | Where-Object External).Count, @($siteRows | Where-Object HighPrivilege).Count)
}

if ($failed.Count -eq $sites.Count) {
    throw "No site could be audited ($($failed.Count) failed), no report written. If every error says there is no connection, run Connect-SPOService or pass -AdminUrl."
}
if ($failed.Count) {
    Log "$($failed.Count) of $($sites.Count) site(s) failed and are not in the report: $($failed -join ', ')" 'Warning'
}
if ($rows.Count) {
    $rows | Export-Csv -LiteralPath $OutputPath -Encoding utf8
    Log "Report saved to $OutputPath ($($rows.Count) row(s))"
} else {
    Log 'The audited sites returned no users or groups; no report written' 'Warning'
}
$rows | Where-Object { $_.Broad -or $_.External -or $_.HighPrivilege }
