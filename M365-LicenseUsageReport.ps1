#Requires -Version 7.2
<#
.SYNOPSIS
    Reports Microsoft 365 licenses that sit on disabled, inactive or never-used accounts.
.DESCRIPTION
    Reads every user that holds at least one license from Microsoft Graph and gives each one a status:
      Disabled       The account is blocked from signing in but still holds licenses.
      Inactive       The last sign-in is older than the cutoff.
      NeverSignedIn  No sign-in on record, and the account is older than the cutoff.
      New            No sign-in on record, but the account was created after the cutoff (not flagged).
      Active         Signed in after the cutoff (not flagged).
      NotChecked     -NoSignInActivity was used, so only disabled accounts can be found.

    Sign-in time: lastSuccessfulSignInDateTime is used when Graph has it, because it is the last time the account
    was really used. Microsoft only started recording it on 12-01-2023 and did not backfill it, so for older activity
    the script falls back to the later of the last interactive and non-interactive sign-in attempts. Those include
    failed attempts, and the LastSignInSource column says which one was used.

    Sign-in data needs a Microsoft Entra ID P1 or P2 license in the tenant and the AuditLog.Read.All permission.
    Without P1, use -NoSignInActivity.

    Two CSV files are written: one row per licensed user, and one row per license SKU with purchased, assigned,
    unassigned and flagged counts. Any Graph error stops the script before a report is written: an empty report
    must mean "nothing to reclaim", never "the query failed".
.PARAMETER InactiveDays
    Days since the last sign-in to flag an account. 7 to 3650. Default 60.
.PARAMETER NoSignInActivity
    Skip sign-in data (tenants without Entra ID P1). Only disabled accounts are flagged.
.PARAMETER OutputPath
    Per-user CSV. Its folder must exist. Default: .\M365_LicenseReport_<yyyyMMdd>.csv
.PARAMETER SummaryPath
    Per-SKU CSV. Its folder must exist. Default: .\M365_LicenseSummary_<yyyyMMdd>.csv
.PARAMETER LogPath
    JSON-lines log file. Default: <temp>\it-toolkit-logs\M365-LicenseUsageReport_<yyyyMMdd>.log
.EXAMPLE
    .\M365-LicenseUsageReport.ps1 -InactiveDays 60
.NOTES
    Needs the Microsoft.Graph.Users and Microsoft.Graph.Identity.DirectoryManagement modules. Delegated scopes:
    User.Read.All, LicenseAssignment.Read.All and (unless -NoSignInActivity) AuditLog.Read.All.
#>
[CmdletBinding()]
param(
    [ValidateRange(7, 3650)][int]$InactiveDays = 60,
    [switch]$NoSignInActivity,
    [ValidateNotNullOrEmpty()][string]$OutputPath = ".\M365_LicenseReport_$(Get-Date -Format 'yyyyMMdd').csv",
    [ValidateNotNullOrEmpty()][string]$SummaryPath = ".\M365_LicenseSummary_$(Get-Date -Format 'yyyyMMdd').csv",
    [string]$LogPath
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'modules/ToolkitCommon/ToolkitCommon.psd1') -Force
$scriptName = 'M365-LicenseUsageReport'
if (-not $LogPath) { $LogPath = Get-ToolkitLogPath -Script $scriptName }
if (-not $PSBoundParameters.ContainsKey('InformationAction')) { $InformationPreference = 'Continue' }
function Log([string]$Message, [string]$Level = 'Info') {
    Write-ToolkitLog -Message $Message -Level $Level -Script $scriptName -Path $LogPath -InformationAction $InformationPreference -WarningAction $WarningPreference
}

foreach ($p in $OutputPath, $SummaryPath) {
    $dir = Split-Path -Path $p -Parent
    if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) {
        throw "The folder for the report does not exist: $dir"
    }
}

Assert-ToolkitModule -Name Microsoft.Graph.Users -InstallHint 'Install-Module Microsoft.Graph.Users -Scope CurrentUser'
Assert-ToolkitModule -Name Microsoft.Graph.Identity.DirectoryManagement -InstallHint 'Install-Module Microsoft.Graph.Identity.DirectoryManagement -Scope CurrentUser'

$scopes = @('User.Read.All', 'LicenseAssignment.Read.All')
if (-not $NoSignInActivity) { $scopes += 'AuditLog.Read.All' }
try {
    $how = Connect-ToolkitGraph -Scopes $scopes
} catch {
    Log "Graph sign-in failed: $($_.Exception.Message)" 'Error'
    throw "Graph sign-in failed, no report written: $($_.Exception.Message)"
}

$nowUtc = (Get-Date).ToUniversalTime()
$cutoff = $nowUtc.AddDays(-$InactiveDays)
Log "Start ($how): InactiveDays=$InactiveDays cutoff=$($cutoff.ToString('yyyy-MM-dd')) UTC SignInActivity=$(-not $NoSignInActivity)"

try {
    $skus = @(Get-MgSubscribedSku -All)
} catch {
    Log "Reading license SKUs failed: $($_.Exception.Message)" 'Error'
    throw "Reading license SKUs failed, no report written: $($_.Exception.Message)"
}
$skuName = @{}
foreach ($s in $skus) { $skuName["$($s.SkuId)"] = "$($s.SkuPartNumber)" }

$properties = @('id', 'displayName', 'userPrincipalName', 'accountEnabled', 'userType', 'createdDateTime', 'assignedLicenses')
if (-not $NoSignInActivity) { $properties += 'signInActivity' }
try {
    $users = @(Get-MgUser -All -Property $properties)
} catch {
    $hint = if ($NoSignInActivity) { '' } else { ' If the error is about a premium license, the tenant has no Entra ID P1: rerun with -NoSignInActivity.' }
    Log "Reading users failed: $($_.Exception.Message)" 'Error'
    throw "Reading users failed, no report written: $($_.Exception.Message)$hint"
}

$results = [Collections.Generic.List[object]]::new()
foreach ($u in $users) {
    $licenses = @($u.AssignedLicenses | Where-Object { $_ -and $_.SkuId })
    if (-not $licenses.Count) { continue }
    $names = @($licenses | ForEach-Object { $id = "$($_.SkuId)"; if ($skuName.ContainsKey($id)) { $skuName[$id] } else { $id } })
    $created = ConvertTo-ToolkitUtcDate $u.CreatedDateTime

    $last = $null
    $source = $null
    if (-not $NoSignInActivity -and $u.SignInActivity) {
        $last = ConvertTo-ToolkitUtcDate $u.SignInActivity.LastSuccessfulSignInDateTime
        if ($last) {
            $source = 'LastSuccessful'
        } else {
            $attempts = @(
                ConvertTo-ToolkitUtcDate $u.SignInActivity.LastSignInDateTime
                ConvertTo-ToolkitUtcDate $u.SignInActivity.LastNonInteractiveSignInDateTime
            ) | Where-Object { $_ }
            if ($attempts) {
                $last = ($attempts | Sort-Object -Descending)[0]
                $source = 'LastAttempt'
            }
        }
    }

    $status = if ($u.AccountEnabled -eq $false) {
        'Disabled'
    } elseif ($NoSignInActivity) {
        'NotChecked'
    } elseif ($last) {
        if ($last -lt $cutoff) { 'Inactive' } else { 'Active' }
    } elseif ($created -and $created -ge $cutoff) {
        'New'
    } else {
        'NeverSignedIn'
    }

    $results.Add([pscustomobject]@{
            Status            = $status
            Flagged           = ($status -in 'Disabled', 'Inactive', 'NeverSignedIn')
            DisplayName       = $u.DisplayName
            UserPrincipalName = $u.UserPrincipalName
            UserType          = $u.UserType
            AccountEnabled    = $u.AccountEnabled
            Licenses          = ($names | Sort-Object) -join ';'
            LastSignInUtc     = $last
            LastSignInSource  = $source
            DaysSinceSignIn   = if ($last) { [int][math]::Floor(($nowUtc - $last).TotalDays) } else { $null }
            CreatedUtc        = $created
        })
}

$flagged = @($results | Where-Object Flagged)
$summary = foreach ($s in ($skus | Sort-Object SkuPartNumber)) {
    $name = "$($s.SkuPartNumber)"
    $enabled = [int]$s.PrepaidUnits.Enabled
    $consumed = [int]$s.ConsumedUnits
    [pscustomobject]@{
        Sku               = $name
        Purchased         = $enabled
        Assigned          = $consumed
        Unassigned        = [math]::Max($enabled - $consumed, 0)
        OnFlaggedAccounts = @($flagged | Where-Object { ($_.Licenses -split ';') -contains $name }).Count
        CapabilityStatus  = "$($s.CapabilityStatus)"
    }
}

$byStatus = ($results | Group-Object Status | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ' '
Log "Read $($users.Count) user(s), $($results.Count) licensed: $(if ($byStatus) { $byStatus } else { 'none' }); $($flagged.Count) flagged"
foreach ($row in $summary) {
    Log "SKU $($row.Sku): purchased $($row.Purchased), assigned $($row.Assigned), unassigned $($row.Unassigned), on flagged accounts $($row.OnFlaggedAccounts)"
}

if ($results.Count) {
    $results | Export-Csv -LiteralPath $OutputPath -Encoding utf8
    Log "User report saved to $OutputPath"
} else {
    Log 'No licensed users found; no user report written' 'Warning'
}
if ($summary) {
    $summary | Export-Csv -LiteralPath $SummaryPath -Encoding utf8
    Log "SKU summary saved to $SummaryPath"
}
$results
