<#
.SYNOPSIS
    Reports Microsoft 365 license assignment and identifies unused/underutilized licenses.
.DESCRIPTION
    Connects to Microsoft Graph, pulls license SKUs and assignment counts, and flags
    licenses assigned to disabled or inactive accounts, useful for cost optimization
    and license reclamation during audits.
.PARAMETER InactiveDaysThreshold
    Flags licensed users inactive longer than this many days. Default: 60.
#>

param(
    [int]$InactiveDaysThreshold = 60,
    [string]$OutputPath = ".\M365_LicenseReport_$(Get-Date -Format 'yyyyMMdd').csv"
)

Import-Module Microsoft.Graph.Users
Connect-MgGraph -Scopes "User.Read.All", "Organization.Read.All"

$cutoffDate = (Get-Date).AddDays(-$InactiveDaysThreshold)

$licensedUsers = Get-MgUser -All -Property DisplayName, UserPrincipalName, AccountEnabled, SignInActivity, AssignedLicenses |
    Where-Object { $_.AssignedLicenses.Count -gt 0 }

$report = $licensedUsers | ForEach-Object {
    $lastSignIn = $_.SignInActivity.LastSignInDateTime
    [PSCustomObject]@{
        DisplayName     = $_.DisplayName
        UPN             = $_.UserPrincipalName
        AccountEnabled  = $_.AccountEnabled
        LicenseCount    = $_.AssignedLicenses.Count
        LastSignIn      = $lastSignIn
        FlaggedInactive = (-not $_.AccountEnabled) -or ($lastSignIn -and [datetime]$lastSignIn -lt $cutoffDate)
    }
}

$report | Export-Csv -Path $OutputPath -NoTypeInformation
$flagged = $report | Where-Object { $_.FlaggedInactive }
Write-Host "$($flagged.Count) licensed accounts flagged as inactive/disabled out of $($report.Count) total." -ForegroundColor Yellow