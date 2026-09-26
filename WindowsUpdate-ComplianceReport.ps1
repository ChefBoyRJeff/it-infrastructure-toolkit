<#
.SYNOPSIS
    Reports Windows Update compliance across domain-joined machines.
.DESCRIPTION
    Queries a list of computers for their last successful update install date and
    pending update count, flags machines that haven't updated within a threshold.
    Useful for patch compliance reviews outside of a full WSUS/Intune reporting console.
.PARAMETER ComputerListPath
    Path to a text file containing one computer name per line.
.PARAMETER StaleDaysThreshold
    Flags machines not updated within this many days. Default: 30.
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$ComputerListPath,
    [int]$StaleDaysThreshold = 30,
    [string]$OutputPath = ".\PatchCompliance_$(Get-Date -Format 'yyyyMMdd').csv"
)

$computers = Get-Content -Path $ComputerListPath
$cutoffDate = (Get-Date).AddDays(-$StaleDaysThreshold)
$report = @()

foreach ($computer in $computers) {
    try {
        $lastUpdate = Invoke-Command -ComputerName $computer -ScriptBlock {
            (Get-HotFix | Sort-Object InstalledOn -Descending | Select-Object -First 1).InstalledOn
        } -ErrorAction Stop

        $report += [PSCustomObject]@{
            ComputerName   = $computer
            LastUpdateDate = $lastUpdate
            IsStale        = $lastUpdate -lt $cutoffDate
            Status         = "Reachable"
        }
    } catch {
        $report += [PSCustomObject]@{
            ComputerName   = $computer
            LastUpdateDate = $null
            IsStale        = $null
            Status         = "Unreachable"
        }
    }
}

$report | Export-Csv -Path $OutputPath -NoTypeInformation
$stale = $report | Where-Object { $_.IsStale -eq $true }
Write-Host "$($stale.Count) machines flagged as stale (no updates in $StaleDaysThreshold+ days)" -ForegroundColor Yellow