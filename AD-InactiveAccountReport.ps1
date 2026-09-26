<#
.SYNOPSIS
    Generates a report of inactive Active Directory user accounts and exports to CSV.
.DESCRIPTION
    Identifies AD accounts that haven't logged in within a specified threshold,
    useful for security audits, license reclamation, and offboarding cleanup.
.PARAMETER DaysInactive
    Number of days since last logon to flag an account as inactive. Default: 90.
.PARAMETER OutputPath
    File path for the CSV export. Default: current directory.
#>

param(
    [int]$DaysInactive = 90,
    [string]$OutputPath = ".\InactiveAccounts_$(Get-Date -Format 'yyyyMMdd').csv"
)

Import-Module ActiveDirectory

$cutoffDate = (Get-Date).AddDays(-$DaysInactive)

Write-Host "Scanning for accounts inactive since before $cutoffDate..." -ForegroundColor Cyan

$inactiveUsers = Get-ADUser -Filter {Enabled -eq $true} -Properties LastLogonDate, DistinguishedName, EmailAddress |
    Where-Object { $_.LastLogonDate -lt $cutoffDate -or $null -eq $_.LastLogonDate } |
    Select-Object Name, SamAccountName, EmailAddress, LastLogonDate, DistinguishedName

if ($inactiveUsers.Count -eq 0) {
    Write-Host "No inactive accounts found." -ForegroundColor Green
} else {
    $inactiveUsers | Export-Csv -Path $OutputPath -NoTypeInformation
    Write-Host "$($inactiveUsers.Count) inactive accounts found. Report saved to $OutputPath" -ForegroundColor Yellow
}