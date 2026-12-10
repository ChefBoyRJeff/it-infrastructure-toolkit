# SharePoint-BulkPermissionAudit.ps1

Lists the users and groups on a set of SharePoint Online sites and marks the external (guest) accounts. It's meant for periodic access reviews, where over-shared sites pile up quietly.

Status: the original version, not rebuilt or tested.

## Usage
```powershell
Connect-SPOService -Url https://contoso-admin.sharepoint.com
.\SharePoint-BulkPermissionAudit.ps1 -SiteUrls 'https://contoso.sharepoint.com/sites/HR', 'https://contoso.sharepoint.com/sites/Finance'
```
Connect first. The script doesn't connect on its own (see below).

## Parameters
| Parameter | Default | Notes |
|---|---|---|
| `-SiteUrls` | required | One or more site URLs |
| `-OutputPath` | `.\SPO_PermissionAudit_<yyyyMMdd>.csv` | Holds names and logins, so don't commit it |

## Output
One row per user or group per site: site, display name, login name, whether it's a group, and `IsExternal` (the login contains `#ext#`). A site that fails is skipped with a warning.

## Problems I found reading the code
I haven't run it, so these come from reading it against Microsoft's documentation:
- It never calls `Connect-SPOService`, which Microsoft says must run before any other SharePoint Online cmdlet. Without a connection already open, every site fails.
- `Get-SPOUser` lists who exists on the site, not what permission level each one has. So it can't say who has Full Control or Edit.
- The original description promised to flag broad access, but only guests are flagged. "Everyone" and "Everyone except external users" aren't detected.

## Requirements
The SharePoint Online Management Shell module (Microsoft.Online.SharePoint.PowerShell), and SharePoint Administrator or site collection administrator rights.
