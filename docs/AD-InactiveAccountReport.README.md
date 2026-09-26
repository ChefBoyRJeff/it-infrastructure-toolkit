# AD-InactiveAccountReport.ps1

Scans Active Directory for enabled accounts that haven't logged in within a
specified threshold and exports the results to CSV.

## Why this exists
Stale accounts are a common security finding in audits and a source of
unnecessary licensing/access risk. This script gives a quick, repeatable way
to identify them without needing a full IAM platform.

## Usage
```powershell
.\AD-InactiveAccountReport.ps1 -DaysInactive 90 -OutputPath ".\report.csv"
```

## Parameters
- `-DaysInactive` (int, default 90): threshold for flagging inactivity
- `-OutputPath` (string): CSV export location

## Requirements
- ActiveDirectory PowerShell module (RSAT)
- Read access to AD user objects
