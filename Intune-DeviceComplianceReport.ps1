#Requires -Version 7.2
<#
.SYNOPSIS
    Reports Intune-managed devices by compliance state and flags devices that stopped checking in.
.DESCRIPTION
    Reads every managed device from Microsoft Graph and gives each one a status from its complianceState:
      Compliant           compliant
      NonCompliant        noncompliant
      InGracePeriod       inGracePeriod: failing a policy but still inside the grace period, not blocked yet
      ConfigMgr           configManager: compliance is evaluated by Configuration Manager (co-management)
      NeedsReview         conflict or error: two policies disagree, or the evaluation failed
      Unknown             unknown, or a value this script does not know (counted, never dropped)

    Separately, a device is Stale when its last successful sync with Intune is older than -StaleDays, or it never
    synced. A stale device keeps the compliance state it had when it last checked in, so "Compliant" on a device that
    has been offline for three months says nothing about it today.

    One row per device is written to a CSV, and the devices that need attention (NonCompliant, NeedsReview or Stale)
    are returned to the pipeline. Any Graph error stops the script before a report is written.
.PARAMETER StaleDays
    Days since the last sync to flag a device as stale. 1 to 365. Default 30.
.PARAMETER OutputPath
    CSV file. Its folder must exist. Default: .\Intune_ComplianceReport_<yyyyMMdd>.csv
.PARAMETER LogPath
    JSON-lines log file. Default: <temp>\it-toolkit-logs\Intune-DeviceComplianceReport_<yyyyMMdd>.log
.EXAMPLE
    .\Intune-DeviceComplianceReport.ps1 -StaleDays 30
.NOTES
    Needs the Microsoft.Graph.DeviceManagement module and the DeviceManagementManagedDevices.Read.All scope, and an
    Intune license in the tenant.
#>
[CmdletBinding()]
param(
    [ValidateRange(1, 365)][int]$StaleDays = 30,
    [ValidateNotNullOrEmpty()][string]$OutputPath = ".\Intune_ComplianceReport_$(Get-Date -Format 'yyyyMMdd').csv",
    [string]$LogPath
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'modules/ToolkitCommon/ToolkitCommon.psd1') -Force
$scriptName = 'Intune-DeviceComplianceReport'
if (-not $LogPath) { $LogPath = Get-ToolkitLogPath -Script $scriptName }
if (-not $PSBoundParameters.ContainsKey('InformationAction')) { $InformationPreference = 'Continue' }
function Log([string]$Message, [string]$Level = 'Info') {
    Write-ToolkitLog -Message $Message -Level $Level -Script $scriptName -Path $LogPath -InformationAction $InformationPreference -WarningAction $WarningPreference
}

$outDir = Split-Path -Path $OutputPath -Parent
if ($outDir -and -not (Test-Path -LiteralPath $outDir -PathType Container)) {
    throw "The folder for -OutputPath does not exist: $outDir"
}

Assert-ToolkitModule -Name Microsoft.Graph.DeviceManagement -InstallHint 'Install-Module Microsoft.Graph.DeviceManagement -Scope CurrentUser'
try {
    $how = Connect-ToolkitGraph -Scopes 'DeviceManagementManagedDevices.Read.All'
} catch {
    Log "Graph sign-in failed: $($_.Exception.Message)" 'Error'
    throw "Graph sign-in failed, no report written: $($_.Exception.Message)"
}

$nowUtc = (Get-Date).ToUniversalTime()
$cutoff = $nowUtc.AddDays(-$StaleDays)
Log "Start ($how): StaleDays=$StaleDays cutoff=$($cutoff.ToString('yyyy-MM-dd')) UTC"

$properties = 'id', 'deviceName', 'userPrincipalName', 'complianceState', 'operatingSystem', 'osVersion', 'lastSyncDateTime', 'managementAgent'
try {
    $devices = @(Get-MgDeviceManagementManagedDevice -All -Property $properties)
} catch {
    Log "Reading managed devices failed: $($_.Exception.Message)" 'Error'
    throw "Reading managed devices failed, no report written: $($_.Exception.Message)"
}

$statusMap = @{
    'compliant'     = 'Compliant'
    'noncompliant'  = 'NonCompliant'
    'ingraceperiod' = 'InGracePeriod'
    'configmanager' = 'ConfigMgr'
    'conflict'      = 'NeedsReview'
    'error'         = 'NeedsReview'
    'unknown'       = 'Unknown'
}
$unexpected = [Collections.Generic.HashSet[string]]::new()
$results = foreach ($d in $devices) {
    $state = "$($d.ComplianceState)"
    $key = $state.ToLowerInvariant()
    if ($statusMap.ContainsKey($key)) {
        $status = $statusMap[$key]
    } else {
        $status = 'Unknown'
        [void]$unexpected.Add($state)
    }
    $sync = ConvertTo-ToolkitUtcDate $d.LastSyncDateTime
    $stale = (-not $sync) -or ($sync -lt $cutoff)
    [pscustomobject]@{
        Status            = $status
        Stale             = $stale
        NeedsAttention    = ($stale -or ($status -in 'NonCompliant', 'NeedsReview'))
        DeviceName        = $d.DeviceName
        UserPrincipalName = $d.UserPrincipalName
        ComplianceState   = $state
        OperatingSystem   = $d.OperatingSystem
        OsVersion         = $d.OsVersion
        LastSyncUtc       = $sync
        DaysSinceSync     = if ($sync) { [int][math]::Floor(($nowUtc - $sync).TotalDays) } else { $null }
        ManagementAgent   = "$($d.ManagementAgent)"
    }
}
$results = @($results)

if ($unexpected.Count) {
    Log "Compliance state(s) this script does not know, counted as Unknown: $(($unexpected | Sort-Object) -join ', ')" 'Warning'
}
$byStatus = ($results | Group-Object Status | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ' '
$attention = @($results | Where-Object NeedsAttention)
Log "Read $($results.Count) device(s): $(if ($byStatus) { $byStatus } else { 'none' }); $(@($results | Where-Object Stale).Count) stale; $($attention.Count) need attention"

if ($results.Count) {
    $results | Sort-Object @{ Expression = 'NeedsAttention'; Descending = $true }, Status, DeviceName |
        Export-Csv -LiteralPath $OutputPath -Encoding utf8
    Log "Report saved to $OutputPath"
} else {
    Log 'Intune returned no managed devices; no report written' 'Warning'
}
$attention
