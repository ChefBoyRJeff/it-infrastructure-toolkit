# VMware-VMHealthCheck.ps1

Connects to vCenter and lists VM snapshots older than a threshold, with their size. Forgotten snapshots keep growing until a datastore fills up, so it's meant to run on a schedule.

Status: the original version, kept as a reference script for an environment that has vCenter. Not rebuilt or tested: I don't have a vCenter at home.

## Usage
```powershell
.\VMware-VMHealthCheck.ps1 -VCenterServer vcenter.contoso.com -SnapshotAgeThresholdDays 7
```
`Connect-VIServer` prompts for credentials.

## Parameters
| Parameter | Default | Notes |
|---|---|---|
| `-VCenterServer` | required | vCenter name or IP address |
| `-SnapshotAgeThresholdDays` | 7 | Snapshots this old or older are listed |
| `-OutputPath` | `.\VMHealthCheck_<yyyyMMdd>.csv` | |

## Output
One row per old snapshot: VM name, snapshot name, created date, age in days and size in GB.

## Problems I found reading the code
- It only checks snapshot age. The original description also promised resource usage and orphaned snapshots, and neither is in the code.
- There's no error handling. If anything fails after connecting, the script stops without disconnecting from vCenter.

## Requirements
VMware PowerCLI and read access to vCenter.
