# Intune-DeviceComplianceReport.ps1

Lists every Intune-managed device with its compliance state and when it last checked in, and calls out the ones that need attention: non-compliant, in conflict or error, or not checked in for a while. It's meant to spot problem devices before they turn into tickets or audit findings. Rebuilt in December 2026 and tested with mocked Graph calls only (see [Tested](#tested)).

## Usage
```powershell
.\Intune-DeviceComplianceReport.ps1 -StaleDays 30
```
If a Microsoft Graph session with `DeviceManagementManagedDevices.Read.All` is already open, the script uses it. Otherwise it opens the normal Graph sign-in. Every device goes to the CSV; the ones that need attention go to the pipeline.

## How it decides
Graph's `complianceState` has seven documented values. The script keeps them apart instead of calling everything that isn't "compliant" a failure:

| complianceState | Status | Needs attention |
|---|---|---|
| `compliant` | `Compliant` | Only if stale |
| `noncompliant` | `NonCompliant` | Yes |
| `inGracePeriod` | `InGracePeriod` | Only if stale. It's failing a policy but hasn't hit the deadline yet |
| `configManager` | `ConfigMgr` | Only if stale. Configuration Manager decides compliance (co-management) |
| `conflict`, `error` | `NeedsReview` | Yes. Two policies disagree, or the evaluation failed |
| `unknown` | `Unknown` | Only if stale. Often a device that just enrolled |
| anything else | `Unknown` | Counted and logged as a warning, never dropped |

`Stale` is separate: the last successful sync is older than `-StaleDays`, or the device never synced (Intune reports that as 0001-01-01). A stale device keeps the state it had when it last checked in, so "compliant" on a laptop that's been offline for two months says nothing about it today.

## Parameters
| Parameter | Default | Notes |
|---|---|---|
| `-StaleDays` | 30 | 1 to 365 |
| `-OutputPath` | `.\Intune_ComplianceReport_<yyyyMMdd>.csv` | Devices needing attention first. Holds device names and UPNs, so don't commit it |
| `-LogPath` | `<temp>\it-toolkit-logs\Intune-DeviceComplianceReport_<yyyyMMdd>.log` | JSON lines |

## What changed from the original
| Original | Now | Why |
|---|---|---|
| Anything not exactly `compliant` counted as non-compliant | Each state reported separately | The original counted 4 of 7 devices as non-compliant, including one in its grace period and one that had just enrolled |
| Exported the last sync time but never used it | `Stale` flag and `DaysSinceSync` | The original showed a device that hadn't checked in for 60 days, and one that never had, as compliant |
| Downloaded the full record of every device | Asks Graph for 8 properties only | Less data over the wire and in memory on a large tenant |
| Wrote the report whatever happened | Stops with an error and writes nothing if Graph refuses | An empty report reads as "no problem devices" |

## Tested
- 7 mocked Pester tests (`tests/Intune-DeviceComplianceReport.Tests.ps1`), covering every documented compliance state, an undocumented one, stale and never-synced devices, and a refused request. No tenant is touched.
- On my Windows PC on 12-10-2026 ([m12-01](evidence/m12-01-cloud-scripts.txt), section 2b): the original and the rebuilt script on the same 7 synthetic devices. The original reported "4 non-compliant": the real one, the conflict, the grace-period device and the new one. The rebuilt one reported 4 that need attention, but they were the right 4: the non-compliant device, the conflict, and the two "compliant" devices that had stopped checking in.
- With Graph refusing the request (section 3), both stopped without a file. My stand-in throws; I haven't tested how the real cmdlet reports a missing Intune license.
- Not tested: a real Intune tenant. Mine has no Intune license.

## Requirements
PowerShell 7.2 or later, the `Microsoft.Graph.DeviceManagement` module, the `DeviceManagementManagedDevices.Read.All` permission and an Intune license in the tenant.
