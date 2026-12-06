#Requires -Version 7.2
<#
.SYNOPSIS
    Collects a diagnostic snapshot from one or more Windows endpoints for first-response triage.
.DESCRIPTION
    Gathers uptime, disk space, memory, automatic services that are not running and recent System log errors,
    before a ticket is escalated or someone remotes in.

    Local computer: collected directly. Remote computers: one WinRM (PowerShell remoting, port 5985) call per
    computer runs the same collection there, so only WinRM has to be open (the old version needed RPC and the
    remote event log service as well, and used Get-Service -ComputerName, which does not exist in PowerShell 7).
    The collection code runs in whatever PowerShell the remote end has, so it is kept compatible with 5.1.

    Every section is collected independently: one failure (for example, access denied to the event log) is
    recorded in that computer's Errors list and the other sections still come back. A computer that cannot be
    reached returns Reachable = False with the reason, instead of being skipped silently.

    Results go to the pipeline and to one JSON file per computer.
.PARAMETER ComputerName
    One or more computers. Default: this computer.
.PARAMETER Credential
    Account for remote computers. Not used for this computer.
.PARAMETER EventHours
    How far back to read System log errors. 1 to 168. Default 24.
.PARAMETER MaxEvents
    Most recent errors to keep per computer. 1 to 100. Default 10.
.PARAMETER OutputDirectory
    Folder for the JSON files. Must exist. Default: the current folder.
.PARAMETER LogPath
    JSON-lines log file. Default: <temp>\it-toolkit-logs\Get-EndpointDiagnosticSnapshot_<yyyyMMdd>.log
.EXAMPLE
    .\Get-EndpointDiagnosticSnapshot.ps1
.EXAMPLE
    .\Get-EndpointDiagnosticSnapshot.ps1 -ComputerName lark-hv01.ad.larkspur.home.arpa -Credential (Get-Credential)
#>
[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()][string[]]$ComputerName = @($env:COMPUTERNAME),
    [pscredential]$Credential,
    [ValidateRange(1, 168)][int]$EventHours = 24,
    [ValidateRange(1, 100)][int]$MaxEvents = 10,
    [ValidateNotNullOrEmpty()][string]$OutputDirectory = '.',
    [string]$LogPath
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'modules/ToolkitCommon/ToolkitCommon.psd1') -Force
$scriptName = 'Get-EndpointDiagnosticSnapshot'
if (-not $LogPath) { $LogPath = Get-ToolkitLogPath -Script $scriptName }
# Progress is shown by default; -InformationAction Ignore hides it.
if (-not $PSBoundParameters.ContainsKey('InformationAction')) { $InformationPreference = 'Continue' }
function Log([string]$Message, [string]$Level = 'Info') {
    Write-ToolkitLog -Message $Message -Level $Level -Script $scriptName -Path $LogPath -InformationAction $InformationPreference -WarningAction $WarningPreference
}

if (-not (Test-Path -LiteralPath $OutputDirectory -PathType Container)) {
    throw "-OutputDirectory does not exist: $OutputDirectory"
}

# Runs on the target. Must work in Windows PowerShell 5.1: no ternary, no ??, no PowerShell 7-only cmdlets.
$collect = {
    param([int]$EventHours, [int]$MaxEvents)
    $ErrorActionPreference = 'Stop'
    $errors = New-Object System.Collections.Generic.List[string]
    $r = [ordered]@{
        ComputerName        = $env:COMPUTERNAME
        Reachable           = $true
        CollectedAt         = (Get-Date).ToString('o')
        LastBoot            = $null
        UptimeHours         = $null
        Disks               = @()
        Memory              = $null
        StoppedAutoServices = @()
        SystemErrors        = @()
        Errors              = $null
    }

    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem
        $r.LastBoot = $os.LastBootUpTime.ToString('o')
        $r.UptimeHours = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalHours, 1)
        $r.Memory = [pscustomobject]@{
            TotalGB     = [math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
            FreeGB      = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
            FreePercent = [math]::Round(100 * $os.FreePhysicalMemory / $os.TotalVisibleMemorySize, 1)
        }
    } catch { $errors.Add("os/memory: $($_.Exception.Message)") }

    try {
        $r.Disks = @(Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object {
                $free = $null
                if ($_.Size) { $free = [math]::Round(100 * $_.FreeSpace / $_.Size, 1) }
                [pscustomobject]@{
                    Drive       = $_.DeviceID
                    SizeGB      = [math]::Round($_.Size / 1GB, 2)
                    FreeGB      = [math]::Round($_.FreeSpace / 1GB, 2)
                    FreePercent = $free
                }
            })
    } catch { $errors.Add("disks: $($_.Exception.Message)") }

    try {
        # Trigger-start services (TriggerInfo key) are often stopped by design; flag them so they are not chased.
        $r.StoppedAutoServices = @(Get-CimInstance -ClassName Win32_Service -Filter "StartMode='Auto' AND State<>'Running'" | ForEach-Object {
                [pscustomobject]@{
                    Name         = $_.Name
                    DisplayName  = $_.DisplayName
                    State        = $_.State
                    ExitCode     = $_.ExitCode
                    TriggerStart = [bool](Test-Path -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$($_.Name)\TriggerInfo")
                }
            })
    } catch { $errors.Add("services: $($_.Exception.Message)") }

    try {
        $filter = @{ LogName = 'System'; Level = 1, 2; StartTime = (Get-Date).AddHours(-$EventHours) }
        $r.SystemErrors = @(Get-WinEvent -FilterHashtable $filter -MaxEvents $MaxEvents | ForEach-Object {
                $msg = $_.Message
                if ($msg) { $msg = ($msg -split "`r?`n")[0] }
                [pscustomobject]@{
                    Time     = $_.TimeCreated.ToString('o')
                    Id       = $_.Id
                    Provider = $_.ProviderName
                    Level    = $_.LevelDisplayName
                    Message  = $msg
                }
            })
    } catch {
        # "No events were found" is a good result, not an error.
        if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { $errors.Add("events: $($_.Exception.Message)") }
    }

    $r.Errors = @($errors)
    [pscustomobject]$r
}

$localNames = @('localhost', '.', '127.0.0.1', $env:COMPUTERNAME)
foreach ($computer in $ComputerName) {
    $isLocal = $localNames -contains $computer -or $computer -like "$env:COMPUTERNAME.*"
    Log "Collecting from $computer ($(if ($isLocal) { 'local' } else { 'WinRM' }))"
    try {
        if ($isLocal) {
            $snap = & $collect $EventHours $MaxEvents
        } else {
            $remote = @{
                ComputerName = $computer
                ScriptBlock  = $collect
                ArgumentList = @($EventHours, $MaxEvents)
                ErrorAction  = 'Stop'
            }
            if ($Credential) { $remote.Credential = $Credential }
            $snap = Invoke-Command @remote | Select-Object -Property * -ExcludeProperty PSComputerName, RunspaceId, PSShowComputerName
        }
    } catch {
        Log "$computer unreachable: $($_.Exception.Message)" 'Error'
        $snap = [pscustomobject][ordered]@{
            ComputerName        = $computer
            Reachable           = $false
            CollectedAt         = (Get-Date).ToString('o')
            LastBoot            = $null
            UptimeHours         = $null
            Disks               = @()
            Memory              = $null
            StoppedAutoServices = @()
            SystemErrors        = @()
            Errors              = @("connect: $($_.Exception.Message)")
        }
    }

    foreach ($e in @($snap.Errors)) { Log "$($computer): $e" 'Warning' }
    $file = Join-Path $OutputDirectory ('DiagnosticSnapshot_{0}_{1}.json' -f ($computer -replace '[^A-Za-z0-9.-]', '_'), (Get-Date -Format 'yyyyMMdd_HHmm'))
    $snap | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $file -Encoding utf8
    Log "$($computer): reachable=$($snap.Reachable) disks=$(@($snap.Disks).Count) stoppedAuto=$(@($snap.StoppedAutoServices).Count) systemErrors=$(@($snap.SystemErrors).Count) sectionErrors=$(@($snap.Errors).Count) -> $file"
    $snap
}
