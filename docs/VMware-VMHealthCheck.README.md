# VMware-VMHealthCheck.ps1

Connects to vCenter and reports VMs with aging or orphaned snapshots, useful
for catching datastore bloat before it becomes a capacity problem.

## Why this exists
Forgotten snapshots are a common, quietly expensive issue in VMware
environments. This gives a scheduled or on-demand way to catch them early.

## Usage
```powershell
.\VMware-VMHealthCheck.ps1 -VCenterServer "vcenter.contoso.com" -SnapshotAgeThresholdDays 7
```

## Parameters
- `-VCenterServer` (string, required): vCenter FQDN or IP
- `-SnapshotAgeThresholdDays` (int, default 7): age threshold for flagging
- `-OutputPath` (string): CSV export location

## Requirements
- VMware PowerCLI module
- Read access to the target vCenter
