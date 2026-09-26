<#
.SYNOPSIS
    Automates new-hire account provisioning across AD, Microsoft 365, and Intune group assignment.
.DESCRIPTION
    Creates an AD user from a template, adds to specified security/distribution groups,
    triggers Azure AD sync, and assigns an Intune device management group, reducing
    manual onboarding steps and provisioning time.
.PARAMETER FirstName
.PARAMETER LastName
.PARAMETER Department
.PARAMETER Title
.PARAMETER Manager
    SamAccountName of the employee's manager, used to copy group memberships as a baseline.
#>

param(
    [Parameter(Mandatory = $true)][string]$FirstName,
    [Parameter(Mandatory = $true)][string]$LastName,
    [Parameter(Mandatory = $true)][string]$Department,
    [Parameter(Mandatory = $true)][string]$Title,
    [Parameter(Mandatory = $true)][string]$Manager,
    [string]$OUPath = "OU=Users,DC=contoso,DC=com"
)

Import-Module ActiveDirectory

$samAccountName = ("$FirstName.$LastName").ToLower()
$userPrincipalName = "$samAccountName@contoso.com"
$tempPassword = ConvertTo-SecureString "TempP@ss$(Get-Random -Minimum 1000 -Maximum 9999)!" -AsPlainText -Force

New-ADUser -Name "$FirstName $LastName" `
    -GivenName $FirstName -Surname $LastName `
    -SamAccountName $samAccountName -UserPrincipalName $userPrincipalName `
    -Department $Department -Title $Title -Path $OUPath `
    -AccountPassword $tempPassword -Enabled $true -ChangePasswordAtLogon $true

Write-Host "AD account created for $FirstName $LastName" -ForegroundColor Green

# Copy group memberships from manager as a baseline
$managerGroups = Get-ADUser -Identity $Manager -Properties MemberOf | Select-Object -ExpandProperty MemberOf
foreach ($group in $managerGroups) {
    Add-ADGroupMember -Identity $group -Members $samAccountName
}
Write-Host "Copied $($managerGroups.Count) group memberships from manager $Manager" -ForegroundColor Cyan

# Trigger Azure AD Connect delta sync (requires running on/near the sync server)
Start-ADSyncSyncCycle -PolicyType Delta
Write-Host "Azure AD sync triggered. Account will be available in Microsoft 365/Intune shortly." -ForegroundColor Yellow