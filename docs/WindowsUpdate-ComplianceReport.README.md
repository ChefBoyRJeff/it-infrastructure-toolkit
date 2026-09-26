# WindowsUpdate-ComplianceReport.ps1

Checks a list of domain-joined machines for their most recent update install
date and flags machines that haven't patched within a threshold.

## Why this exists
Useful for a quick compliance pass outside of a full WSUS/Intune reporting
console, especially for spot-checking a specific site or device group.

## Usage
```powershell
.\WindowsUpdate-ComplianceReport.ps1 -ComputerListPath ".\computers.txt" -StaleDaysThreshold 30
```

## Parameters
- `-ComputerListPath` (string, required): text file, one computer name per line
- `-StaleDaysThreshold` (int, default 30): flags machines not updated within this window
- `-OutputPath` (string): CSV export location

## Requirements
- PowerShell remoting enabled on target machines
- Sufficient permissions to query `Get-HotFix` remotely
