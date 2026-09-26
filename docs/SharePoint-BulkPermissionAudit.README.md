# SharePoint-BulkPermissionAudit.ps1

Audits permissions across a list of SharePoint Online sites and flags
external or broadly-shared access.

## Why this exists
Over-provisioned SharePoint access is easy to accumulate and hard to track
manually. This script gives a repeatable snapshot for periodic access reviews.

## Usage
```powershell
.\SharePoint-BulkPermissionAudit.ps1 -SiteUrls "https://contoso.sharepoint.com/sites/HR","https://contoso.sharepoint.com/sites/Finance"
```

## Parameters
- `-SiteUrls` (string[], required): sites to audit
- `-OutputPath` (string): CSV export location

## Requirements
- SharePoint Online Management Shell module
- SharePoint admin or site collection admin permissions
