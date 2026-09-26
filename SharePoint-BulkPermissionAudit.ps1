<#
.SYNOPSIS
    Audits SharePoint Online site permissions and flags external or broad-access grants.
.DESCRIPTION
    Connects to SharePoint Online Management Shell, iterates through specified sites,
    and reports users/groups with direct permissions, useful for periodic access reviews
    and reducing over-provisioned sharing.
.PARAMETER SiteUrls
    Array of SharePoint site URLs to audit.
.PARAMETER OutputPath
    File path for the CSV export.
#>

param(
    [Parameter(Mandatory = $true)]
    [string[]]$SiteUrls,
    [string]$OutputPath = ".\SPO_PermissionAudit_$(Get-Date -Format 'yyyyMMdd').csv"
)

Import-Module Microsoft.Online.SharePoint.PowerShell

$results = @()

foreach ($site in $SiteUrls) {
    Write-Host "Auditing $site..." -ForegroundColor Cyan
    try {
        $siteUsers = Get-SPOUser -Site $site -Limit All
        foreach ($user in $siteUsers) {
            $results += [PSCustomObject]@{
                SiteUrl     = $site
                DisplayName = $user.DisplayName
                LoginName   = $user.LoginName
                IsGroup     = $user.IsGroup
                IsExternal  = $user.LoginName -like "*#ext#*"
            }
        }
    } catch {
        Write-Warning "Failed to audit $site : $_"
    }
}

$results | Export-Csv -Path $OutputPath -NoTypeInformation
Write-Host "Audit complete. $($results.Count) permission entries exported to $OutputPath" -ForegroundColor Green