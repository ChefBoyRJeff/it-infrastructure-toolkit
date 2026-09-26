# Intune-DeviceComplianceReport.ps1

Pulls managed device compliance status from Intune via Microsoft Graph and
exports a summary, with non-compliant devices highlighted in the console output.

## Why this exists
Gives a fast way to spot non-compliant or stale endpoints before they turn
into support tickets or security findings.

## Usage
```powershell
.\Intune-DeviceComplianceReport.ps1 -OutputPath ".\compliance.csv"
```

## Parameters
- `-OutputPath` (string): CSV export location

## Requirements
- Microsoft.Graph.DeviceManagement module
- `DeviceManagementManagedDevices.Read.All` Graph scope
