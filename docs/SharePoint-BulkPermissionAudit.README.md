# SharePoint-BulkPermissionAudit.ps1

Lists who has access to a set of SharePoint Online sites and at what permission level, and flags the grants an access review cares about: the whole organization, guests and Full Control. Over-shared sites pile up quietly, and this makes the periodic review a CSV instead of clicking through each site's permissions page. Rebuilt in December 2026 and tested with mocked SharePoint calls only (see [Tested](#tested)).

## Usage
```powershell
.\SharePoint-BulkPermissionAudit.ps1 -AdminUrl https://contoso-admin.sharepoint.com -SiteUrls 'https://contoso.sharepoint.com/sites/HR', 'https://contoso.sharepoint.com/sites/Finance'
```
With `-AdminUrl` the script signs in with `Connect-SPOService` first. Leave it out if you already connected in this session. Every row goes to the CSV; the flagged ones go to the pipeline.

## How it reads a site
For each site it reads the site's users (`Get-SPOUser -Limit All`) and its SharePoint groups with their permission levels and members (`Get-SPOSiteGroup`), then writes one row per person or group per way they get in:

| Via | Meaning |
|---|---|
| `SiteCollectionAdmin` | A site collection administrator |
| `Group: <name>` | A member of that SharePoint group; `Access` is the group's permission levels, like `Full Control` or `Edit` |
| `NotInAnyGroup` | On the site's user list but not in a group and not an admin. Either a permission granted straight to the person, which this module can't show, or someone who only visited once. Check the site's Advanced permissions page |

Flags:

| Flag | When |
|---|---|
| `Broad` | The "Everyone" or "Everyone except external users" claim. Either one opens the site to the whole organization |
| `External` | A guest (`#ext#` in the login) or a SharePoint-only external user (`urn:spo:guest`) |
| `HighPrivilege` | A site collection administrator, or a group with Full Control |

If one site fails (no access, wrong URL), it's logged and the other sites are still audited. If every site fails, the script stops without writing a report.

## Parameters
| Parameter | Default | Notes |
|---|---|---|
| `-SiteUrls` | required | One or more site URLs, https only. The same site with and without a trailing slash is read once |
| `-AdminUrl` | none | `https://<tenant>-admin.sharepoint.com`. Anything else is rejected |
| `-OutputPath` | `.\SPO_PermissionAudit_<yyyyMMdd>.csv` | Holds names and logins, so don't commit it |
| `-LogPath` | `<temp>\it-toolkit-logs\SharePoint-BulkPermissionAudit_<yyyyMMdd>.log` | JSON lines |

## What changed from the original
| Original | Now | Why |
|---|---|---|
| Never connected to SharePoint | `-AdminUrl` signs in; without it, a clear message says to connect | Microsoft says `Connect-SPOService` must run before any other SharePoint Online cmdlet |
| Listed who exists on the site, with no permission level | Permission levels from each group, and site collection admins | An access review needs to know who has Full Control, not just who's on the list |
| "Everyone except external users" was just another row | `Broad` flag, for both everyone claims | It's the most common way a site ends up open to the whole company |
| When it couldn't connect, it wrote an empty report and said "Audit complete. 0 permission entries" | Stops with an error and writes nothing when no site can be read | An empty audit reads as "nobody has access" |
| Loaded the module the Windows PowerShell 5.1 way | `Import-Module -UseWindowsPowerShell` | Microsoft says PowerShell 7 needs it for this module |

## Tested
- 9 mocked Pester tests (`tests/SharePoint-BulkPermissionAudit.Tests.ps1`). The SharePoint cmdlets, and the module check and import, are replaced by stand-ins. No tenant is touched.
- On my Windows PC on 12-10-2026 ([m12-01](evidence/m12-01-cloud-scripts.txt), section 2c): the original and the rebuilt script on the same synthetic HR site plus a Finance site that fails. The original listed 5 names with no permission levels and only flagged the guest. The rebuilt one showed Ann's Full Control, the guest's and the everyone claim's Edit, and the site admin, and flagged 1 broad, 1 external and 2 high-privilege rows.
- With no connection at all (section 3), the original exited normally with "Audit complete. 0 permission entries" and an empty CSV. The rebuilt one stopped with an error and wrote nothing.
- Not tested: a real tenant. Mine has no SharePoint license. The property names the script reads (`Roles`, `Users`, `IsSiteAdmin`, `IsGroup`) and the login format of the everyone claims come from the module and SharePoint, not from a run of mine, so a first real run should be checked against the site's permissions page.
- Known gap: permissions granted directly to a person, and sharing on individual files and folders, aren't listed. That needs PnP PowerShell or the SharePoint REST API.

## Requirements
PowerShell 7.2 or later on Windows, the `Microsoft.Online.SharePoint.PowerShell` module, and an account that is a SharePoint administrator and a site collection administrator of each site.
