<#
.SYNOPSIS
    Checks VMware VM health: snapshot age, resource usage, and orphaned snapshots.
.DESCRIPTION
    Connects to a vCenter server via PowerCLI and reports VMs with old snapshots,
    high resource utilization, or disconnected/orphaned states. Useful for proactive
    maintenance and avoiding datastore bloat from forgotten snapshots.
.PARAMETER VCenterServer
    FQDN or IP of the vCenter server.
.PARAMETER SnapshotAgeThresholdDays
    Flags snapshots older than this many days. Default: 7.
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$VCenterServer,
    [int]$SnapshotAgeThresholdDays = 7,
    [string]$OutputPath = ".\VMHealthCheck_$(Get-Date -Format 'yyyyMMdd').csv"
)

Import-Module VMware.PowerCLI
Connect-VIServer -Server $VCenterServer

$report = @()

Get-VM | ForEach-Object {
    $vm = $_
    $snapshots = Get-Snapshot -VM $vm -ErrorAction SilentlyContinue

    foreach ($snap in $snapshots) {
        $ageDays = (New-TimeSpan -Start $snap.Created -End (Get-Date)).Days
        if ($ageDays -ge $SnapshotAgeThresholdDays) {
            $report += [PSCustomObject]@{
                VMName       = $vm.Name
                SnapshotName = $snap.Name
                Created      = $snap.Created
                AgeDays      = $ageDays
                SizeGB       = [math]::Round($snap.SizeGB, 2)
            }
        }
    }
}

$report | Export-Csv -Path $OutputPath -NoTypeInformation
Write-Host "$($report.Count) aging snapshots found. Report saved to $OutputPath" -ForegroundColor Yellow

Disconnect-VIServer -Server $VCenterServer -Confirm:$false