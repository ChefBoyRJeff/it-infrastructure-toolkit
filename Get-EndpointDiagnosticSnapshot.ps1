<#
.SYNOPSIS
    Collects a quick diagnostic snapshot from a Windows endpoint for troubleshooting.
.DESCRIPTION
    Gathers disk space, memory usage, running services status, recent event log errors,
    and network connectivity in a single report, useful as a first-response triage tool
    before escalating a ticket or remoting in for deeper investigation.
.PARAMETER ComputerName
    Target computer. Defaults to localhost.
#>

param(
    [string]$ComputerName = $env:COMPUTERNAME,
    [string]$OutputPath = ".\DiagnosticSnapshot_$($ComputerName)_$(Get-Date -Format 'yyyyMMdd_HHmm').txt"
)

$snapshot = @()
$snapshot += "=== Diagnostic Snapshot for $ComputerName ==="
$snapshot += "Generated: $(Get-Date)"
$snapshot += ""

$snapshot += "--- Disk Space ---"
$snapshot += (Get-CimInstance -ComputerName $ComputerName -ClassName Win32_LogicalDisk -Filter "DriveType=3" |
    Select-Object DeviceID, @{N='FreeGB';E={[math]::Round($_.FreeSpace/1GB,2)}}, @{N='SizeGB';E={[math]::Round($_.Size/1GB,2)}} |
    Format-Table -AutoSize | Out-String)

$snapshot += "--- Memory Usage ---"
$os = Get-CimInstance -ComputerName $ComputerName -ClassName Win32_OperatingSystem
$snapshot += "Free: $([math]::Round($os.FreePhysicalMemory/1MB,2)) GB / Total: $([math]::Round($os.TotalVisibleMemorySize/1MB,2)) GB"
$snapshot += ""

$snapshot += "--- Stopped Automatic Services ---"
$snapshot += (Get-Service -ComputerName $ComputerName | Where-Object { $_.StartType -eq 'Automatic' -and $_.Status -ne 'Running' } |
    Format-Table Name, Status -AutoSize | Out-String)

$snapshot += "--- Recent System Errors (last 24h) ---"
$snapshot += (Get-WinEvent -ComputerName $ComputerName -FilterHashtable @{LogName='System'; Level=2; StartTime=(Get-Date).AddHours(-24)} -ErrorAction SilentlyContinue |
    Select-Object TimeCreated, Id, Message -First 10 | Format-Table -AutoSize | Out-String)

$snapshot | Out-File -FilePath $OutputPath
Write-Host "Diagnostic snapshot saved to $OutputPath" -ForegroundColor Green