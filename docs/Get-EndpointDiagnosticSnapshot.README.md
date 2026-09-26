# Get-EndpointDiagnosticSnapshot.ps1

Collects a quick diagnostic snapshot from a Windows endpoint: disk space,
memory usage, stopped automatic services, and recent system errors.

## Why this exists
A fast first-response triage tool for support tickets, cutting down on the
back-and-forth before deciding whether deeper remote investigation is needed.

## Usage
```powershell
.\Get-EndpointDiagnosticSnapshot.ps1 -ComputerName "WORKSTATION01"
```

## Parameters
- `-ComputerName` (string, default: local machine)
- `-OutputPath` (string): text file export location

## Requirements
- PowerShell remoting enabled on target machine (if run against a remote computer)
- Read access to system event logs
