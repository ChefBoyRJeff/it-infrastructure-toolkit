<#
.SYNOPSIS
    Pulls Intune-managed device compliance status via Microsoft Graph and exports a summary report.
.DESCRIPTION
    Connects to Microsoft Graph, retrieves all managed devices, and reports compliance state,
    OS version, and last check-in time. Useful for spotting stale or non-compliant endpoints
    before they become support tickets.
.PARAMETER OutputPath
    File path for the CSV export.
#>

param(
    [string]$OutputPath = ".\Intune_ComplianceReport_$(Get-Date -Format 'yyyyMMdd').csv"
)

Import-Module Microsoft.Graph.DeviceManagement

Connect-MgGraph -Scopes "DeviceManagementManagedDevices.Read.All"

Write-Host "Retrieving managed devices from Intune..." -ForegroundColor Cyan

$devices = Get-MgDeviceManagementManagedDevice -All |
    Select-Object DeviceName, UserPrincipalName, ComplianceState, OperatingSystem, OsVersion, LastSyncDateTime

$nonCompliant = $devices | Where-Object { $_.ComplianceState -ne "compliant" }

$devices | Export-Csv -Path $OutputPath -NoTypeInformation

Write-Host "Report exported to $OutputPath" -ForegroundColor Green
Write-Host "$($devices.Count) total devices | $($nonCompliant.Count) non-compliant" -ForegroundColor Yellow

if ($nonCompliant.Count -gt 0) {
    Write-Host "`nNon-compliant devices:" -ForegroundColor Red
    $nonCompliant | Format-Table DeviceName, UserPrincipalName, ComplianceState -AutoSize
}