# M365-LicenseUsageReport.ps1

Lists every licensed Microsoft 365 user with their last sign-in, and flags licenses sitting on disabled or inactive accounts. License waste is one of the easiest cost fixes in Microsoft 365, and this is quicker than scrolling the admin center.

Status: the original version. It hasn't been rebuilt or tested, and it's one of the next two scripts I plan to rebuild.

## Usage
```powershell
.\M365-LicenseUsageReport.ps1 -InactiveDaysThreshold 60
```
It signs in to Microsoft Graph interactively, writes a CSV and prints how many accounts it flagged.

## Parameters
| Parameter | Default | Notes |
|---|---|---|
| `-InactiveDaysThreshold` | 60 | A licensed user whose last sign-in is older than this is flagged |
| `-OutputPath` | `.\M365_LicenseReport_<yyyyMMdd>.csv` | Holds names and UPNs, so don't commit it (`*.csv` is gitignored) |

## Output
One row per licensed user: display name, UPN, whether the account is enabled, how many license SKUs it has, last sign-in, and `FlaggedInactive`. A user is flagged when the account is disabled or the last sign-in is older than the threshold.

## Problems I found reading the code
I haven't run this version, so these come from reading it against Microsoft's Graph documentation:
- It asks Graph for `User.Read.All` and `Organization.Read.All`, but sign-in activity needs `AuditLog.Read.All` (with `Directory.Read.All`) and a Microsoft Entra ID P1 or P2 license in the tenant. As written, Graph should refuse the sign-in data.
- A licensed user who has never signed in isn't flagged unless the account is also disabled. Those are often the best licenses to reclaim.
- `Organization.Read.All` is requested but never used.
- `LicenseCount` is the number of SKUs, not which ones, so the report can't say what reclaiming would save.

## Requirements
The Microsoft.Graph.Users module, and an account that can consent to the scopes above.
