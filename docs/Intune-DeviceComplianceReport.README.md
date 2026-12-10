# Intune-DeviceComplianceReport.ps1

Pulls every Intune-managed device from Microsoft Graph with its compliance state, OS version and last check-in, exports them to a CSV, and lists the non-compliant ones on screen. It's a fast way to spot problem devices before they turn into tickets or security findings.

Status: the original version, not rebuilt or tested.

## Usage
```powershell
.\Intune-DeviceComplianceReport.ps1 -OutputPath .\output\compliance.csv
```
It signs in to Microsoft Graph interactively.

## Parameters
| Parameter | Default | Notes |
|---|---|---|
| `-OutputPath` | `.\Intune_ComplianceReport_<yyyyMMdd>.csv` | Holds device names and UPNs, so don't commit it |

## Output
One row per device: device name, user, compliance state, operating system, OS version and last sync time.

## Problems I found reading the code
I haven't run it, so these come from reading it:
- Anything that isn't exactly `compliant` counts as non-compliant, including devices that are `unknown` or still in their grace period. That makes the non-compliant number look worse than it is.
- It exports the last sync time but doesn't flag devices that stopped checking in, even though a stale device is often the real problem.

## Requirements
The Microsoft.Graph.DeviceManagement module and the `DeviceManagementManagedDevices.Read.All` scope.
