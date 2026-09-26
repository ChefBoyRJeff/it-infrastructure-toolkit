# M365-LicenseUsageReport.ps1

Reports Microsoft 365 license assignments and flags licenses attached to
disabled or inactive accounts.

## Why this exists
License waste is a common, easy-to-fix cost issue. This script surfaces it
directly rather than relying on manual review in the admin center.

## Usage
```powershell
.\M365-LicenseUsageReport.ps1 -InactiveDaysThreshold 60
```

## Parameters
- `-InactiveDaysThreshold` (int, default 60): flags users inactive beyond this window
- `-OutputPath` (string): CSV export location

## Requirements
- Microsoft.Graph.Users module
- `User.Read.All`, `Organization.Read.All` Graph scopes
