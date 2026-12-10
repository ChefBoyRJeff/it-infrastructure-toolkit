# M365-LicenseUsageReport.ps1

Finds Microsoft 365 licenses that are paid for but not used: licenses on disabled accounts, on accounts nobody has signed in to for a while, and on accounts that have never been used. It also shows, per license type, how many were bought, how many are unassigned and how many sit on flagged accounts. License waste is one of the easiest cost fixes in Microsoft 365, and this is quicker than scrolling the admin center. Rebuilt in December 2026 and tested with mocked Graph calls only (see [Tested](#tested)).

## Usage
```powershell
.\M365-LicenseUsageReport.ps1 -InactiveDays 60
.\M365-LicenseUsageReport.ps1 -NoSignInActivity     # tenant without Entra ID P1
```
If a Microsoft Graph session with the right permissions is already open, the script uses it. Otherwise it opens the normal Graph sign-in. Rows go to the pipeline and to two CSV files. Progress goes to the information stream (`-InformationAction Ignore` hides it), and a JSON-lines log goes to `<temp>\it-toolkit-logs\` unless `-LogPath` is given.

## How it decides
Each user holding at least one license gets one status:

| Status | Rule | Flagged |
|---|---|---|
| `Disabled` | The account is blocked from signing in but still has licenses | Yes |
| `Inactive` | Last sign-in older than `-InactiveDays` | Yes |
| `NeverSignedIn` | No sign-in on record, and the account is older than `-InactiveDays` | Yes |
| `New` | No sign-in on record, but the account was created recently (a new hire who hasn't started) | No |
| `Active` | Signed in within `-InactiveDays` | No |
| `NotChecked` | `-NoSignInActivity` was used, so only disabled accounts can be found | No |

Which sign-in time counts: Graph has three. `lastSuccessfulSignInDateTime` is the last time the account was really used, interactive or not, so that comes first. Microsoft only started recording it on 12-01-2023 and didn't backfill it, so when it's empty the script uses the later of the last interactive and last non-interactive sign-in attempts. Those include failed attempts, so the `LastSignInSource` column says which one was used (`LastSuccessful` or `LastAttempt`).

The non-interactive time matters. Someone who only reads mail on a phone may not have signed in interactively for months, while the phone app signs in for them every day.

## Parameters
| Parameter | Default | Notes |
|---|---|---|
| `-InactiveDays` | 60 | 7 to 3650. Microsoft says the sign-in time can take up to 24 hours to update |
| `-NoSignInActivity` | off | For tenants without Entra ID P1 or P2. Only `Disabled` is flagged |
| `-OutputPath` | `.\M365_LicenseReport_<yyyyMMdd>.csv` | One row per licensed user. Holds names and UPNs, so don't commit it (`*.csv` is gitignored) |
| `-SummaryPath` | `.\M365_LicenseSummary_<yyyyMMdd>.csv` | One row per license SKU: purchased, assigned, unassigned, on flagged accounts |
| `-LogPath` | `<temp>\it-toolkit-logs\M365-LicenseUsageReport_<yyyyMMdd>.log` | JSON lines |

## What changed from the original
| Original | Now | Why |
|---|---|---|
| Asked Graph for `User.Read.All` and `Organization.Read.All` | Asks for `User.Read.All`, `LicenseAssignment.Read.All` and `AuditLog.Read.All` | Microsoft's docs say sign-in activity needs `AuditLog.Read.All` and an Entra ID P1 or P2 license; `LicenseAssignment.Read.All` is the least privileged permission that reads the license list |
| A licensed account that never signed in wasn't flagged | `NeverSignedIn`, unless the account is new | Those are often the easiest licenses to take back |
| Used the last interactive sign-in attempt only | Last successful sign-in first, then the later of interactive and non-interactive attempts | The original flagged a user who reads mail on her phone every day |
| `LicenseCount` (a number) | License names, and a per-SKU summary with unassigned counts | A number can't tell you what reclaiming would save |
| Wrote the report whatever happened | Stops with an error and writes nothing if Graph refuses | An empty report reads as "nothing to reclaim" |
| No way to run without P1 | `-NoSignInActivity` | Small tenants often don't have P1 |

## Tested
- 10 mocked Pester tests (`tests/M365-LicenseUsageReport.Tests.ps1`). Graph is replaced by stand-in functions with synthetic users and licenses, so no tenant is touched.
- On my Windows PC on 12-10-2026 ([m12-01](evidence/m12-01-cloud-scripts.txt), section 2a): the full checks (110 tests passed), then the original and the rebuilt script on the same 7 synthetic users through the same stand-ins. Both flagged 3 accounts, but not the same 3. The original flagged fay, who signs in from her phone every day, and missed dan, who has never signed in. The rebuilt one flagged ben, cara and dan, marked eve as a new account, and reported 4 unassigned E3 licenses.
- With Graph refusing the request (section 3), both stopped and neither wrote a file. That's because my stand-in throws. I haven't tested how the real Graph cmdlets report a refusal, which is why the rebuild runs with `$ErrorActionPreference = 'Stop'` and catches both kinds of error.
- Not tested: a real tenant. My tenant has no Microsoft 365 licenses, and the free developer sandbox needs a Visual Studio subscription or partner status I don't have.

## Requirements
PowerShell 7.2 or later, the `Microsoft.Graph.Users` and `Microsoft.Graph.Identity.DirectoryManagement` modules, and an account that can consent to the permissions above. In a delegated session the signed-in account also needs a directory role that can read sign-in data; for sign-in logs, Microsoft lists roles such as Global Reader and Reports Reader.
