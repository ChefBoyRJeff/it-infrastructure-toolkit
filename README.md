# IT Infrastructure Toolkit

[![checks](https://github.com/ChefBoyRJeff/it-infrastructure-toolkit/actions/workflows/checks.yml/badge.svg)](https://github.com/ChefBoyRJeff/it-infrastructure-toolkit/actions/workflows/checks.yml)

PowerShell scripts for the everyday admin work I do in enterprise IT: onboarding new hires in Active Directory, finding inactive accounts, checking Windows Update compliance and pulling a quick health snapshot from a server. They started as generalized versions of scripts I used at work. Eight of them are now rebuilt and tested with mocked Pester tests on every pull request. The four that touch Active Directory or servers are also tested live against my home domain (`ad.larkspur.home.arpa`) and its two Windows Server 2025 servers. The three Microsoft 365 scripts are tested with mocks only, because my tenant has no Microsoft 365 licenses.

> **Status:** 8 of 10 scripts rebuilt and tested (December 2026), including one full patch cycle on two servers. 110 mocked tests run in GitHub Actions; 39 live checks passed against the home domain and servers. The Microsoft 365, Intune and SharePoint scripts are mocked only. The VMware and Power Query scripts are originals I keep for reference and haven't tested. See [Scripts](#scripts).

## Scripts
| Script | What it does | State |
|---|---|---|
| `NewHire-ProvisioningAutomation.ps1` | Creates a new hire's AD account from a role file | Rebuilt, 19 mocked + 6 live tests, and a 9-check live test of `-SyncServer` |
| `AD-InactiveAccountReport.ps1` | Finds enabled accounts nobody has signed in to | Rebuilt, 6 mocked + 4 live tests |
| `Get-EndpointDiagnosticSnapshot.ps1` | Collects uptime, disks, memory, stopped services and recent errors from servers | Rebuilt, 7 mocked + 3 live tests |
| `WindowsUpdate-ComplianceReport.ps1` | Says whether each server is patched, and why not | Rebuilt, 24 mocked + 13 live tests |
| `AssetForecast-Export.ps1` | Counts assets due for refresh per year, including the overdue backlog | Rebuilt, 14 mocked tests, compared with the original on Windows |
| `M365-LicenseUsageReport.ps1` | Finds licenses on disabled, inactive and never-used accounts, and unassigned licenses per SKU | Rebuilt, 10 mocked tests, compared with the original on Windows |
| `Intune-DeviceComplianceReport.ps1` | Reports Intune compliance by state and flags devices that stopped checking in | Rebuilt, 7 mocked tests, compared with the original on Windows |
| `SharePoint-BulkPermissionAudit.ps1` | Lists who has access to SharePoint sites at what level, and flags org-wide, guest and Full Control access | Rebuilt, 9 mocked tests, compared with the original on Windows |
| `VMware-VMHealthCheck.ps1`, `AssetLifecycle_PowerQuery.pq` | VMware snapshot ages, and asset lifecycle in Excel | Original, kept for reference in an environment that has vCenter or Excel; not tested. Each page lists the problems I found reading the code |

Each script has a page in [`docs/`](docs/) with its parameters, what it needs and, for the originals, what I know is wrong with them. The rebuilt ones need PowerShell 7.2 or later, the AD ones need RSAT, and the Microsoft 365 ones need the Microsoft Graph or SharePoint Online module. `Get-Help .\<script>.ps1 -Full` shows the same help.

## Architecture
```mermaid
flowchart LR
    PC["Admin PC (not domain-joined)<br/>PowerShell 7 + RSAT"]
    DC["lark-dc01<br/>domain controller"]
    HV["lark-hv01<br/>Hyper-V host"]
    GH["GitHub Actions<br/>Lint and test (mocked)"]
    PC -- "AD cmdlets, AD Web Services 9389<br/>NewHire, InactiveAccountReport" --> DC
    PC -- "WinRM 5985<br/>EndpointDiagnosticSnapshot, WindowsUpdate-ComplianceReport" --> HV
    PC -- "WinRM 5985<br/>WindowsUpdate-ComplianceReport" --> DC
    SY["lark-sync01<br/>Entra Connect Sync"]
    PC -- "WinRM 5985<br/>NewHire -SyncServer" --> SY
    PC -. "pull request" .-> GH
```

I run everything from my own PC, which is not joined to the domain, so every script takes `-Server` or `-ComputerName` and `-Credential`. That turned out to be a good test on its own: a script that only works on a domain-joined admin box hides a lot of assumptions.

## New hires and inactive accounts
The old new-hire script copied the manager's groups, which is how people end up with access they shouldn't have. Now groups come from `config/newhire-roles.psd1`, which only changes through a pull request. The account is created disabled with a 24-character random password nobody sees, every check runs before anything is created (manager, groups, OU, duplicate names), and if a step fails halfway it rolls back what it made. `-WhatIf` runs the checks and creates nothing. With `-SyncServer` it starts an Entra Connect delta sync on lark-sync01 so the new account reaches Entra ID without waiting for the 30-minute schedule; tested live on 12-10, after the domain's LDAP protections were enforced ([m9-04](docs/evidence/m9-04-syncserver-live.txt)).

The live tests found a real problem the mocks couldn't: a **disabled** account created by `New-ADUser -ChangePasswordAtLogon $true` did not get "must change password at next logon", while an enabled one did. The script now sets the flag after creating the account, reads it back and rolls back if it isn't set. I still don't know why the cmdlet behaves that way, and the write-up says so. Details: [m9-01](docs/incidents/m9-01-must-change-password-not-set.md).

The inactive-account report filters on the domain controller instead of pulling every user, and won't accept a threshold under 15 days, because `LastLogonDate` can lag 9 to 14 days behind the real sign-in. If it can't reach the domain it stops with an error instead of writing an empty report that looks clean.

## Server health snapshot
The old snapshot script used `Get-Service -ComputerName`, which doesn't exist in PowerShell 7. It now makes one WinRM call per server and returns uptime, disks, memory, automatic services that aren't running (marking the trigger-start ones that are stopped on purpose) and recent System log errors as JSON. If one section fails, the rest still come back; a server it can't reach is reported with the reason instead of being skipped.

## Windows Update compliance
The old report only looked at the newest hotfix date, called every error "Unreachable" and promised a pending-update count it never collected. Before rewriting it I ran two read-only probes against both servers to see what each data source actually returns over WinRM ([m10-00](docs/evidence/m10-00-probes.txt)). That changed the design before I wrote any code:
- The only pending update on both servers was a Microsoft Defender definition, which ships several times a day. Counting it would make every server permanently non-compliant, so definition updates are listed but not counted.
- The usual reboot check through the Windows Update API returns access denied over WinRM, even as an administrator. Microsoft's list of what remote callers can use explains it; the report reads the registry instead ([m10-01](docs/incidents/m10-01-systeminfo-access-denied.md)).

The report checks five things (pending updates, OS patch age, scan age, pending reboot and failed installs that never succeeded later) and gives the reason for every finding. A server is Compliant, NonCompliant, Incomplete (a fact couldn't be read, so it won't call it compliant), Unreachable or Error.

It caught real things over one patch cycle:
- **12-08:** lark-hv01 NonCompliant, reboot pending. I rebooted it and it came back Compliant ([live run](docs/evidence/m10-01-live-run1.txt), [after the reboot](docs/evidence/m10-02-after-reboot.txt)).
- **12-09, the morning after Patch Tuesday:** both servers NonCompliant with the December security update (KB5134635) and .NET update (KB5137282) pending ([m10-03](docs/evidence/m10-03-patch-tuesday.txt)).
- **12-09, after I installed them and rebooted:** both servers Compliant on the new build, 26100.34029 ([after the updates](docs/evidence/m10-04-after-updates.txt)).

Details: [docs/WindowsUpdate-ComplianceReport.README.md](docs/WindowsUpdate-ComplianceReport.README.md).

## Asset refresh forecast
The original forecast counted an asset only in the year it turned five, so anything already past five years, the backlog most worth budgeting for, never showed up. It also wrote a forecast whatever happened: a missing file or column gave all zeros, which reads as "nothing due", and a blank purchase date quietly reused the previous row's date. The rebuild puts the backlog in an `Overdue` row, leaves out retired and disposed assets, reads costs like `$1,200.00`, and stops with an error naming the line when a row can't be read. I ran the original and the rebuild side by side on the same synthetic inventory and on four broken inputs on my PC ([m11-01](docs/evidence/m11-01-asset-forecast.txt)). Details: [docs/AssetForecast-Export.README.md](docs/AssetForecast-Export.README.md).

## Microsoft 365 licenses, Intune and SharePoint
These three are tested with mocks only. My tenant has no Microsoft 365 licenses, and the free developer sandbox needs a Visual Studio subscription or partner status I don't have, so every Graph and SharePoint call in the tests is a stand-in returning synthetic data. I ran the original and the rebuilt version of each on the same synthetic data on my PC ([m12-01](docs/evidence/m12-01-cloud-scripts.txt)):
- Licenses: both flagged 3 of 6 licensed users, but not the same 3. The original flagged someone who reads mail on her phone every day (it only looked at interactive sign-ins) and missed an account that had never been used. The rebuild uses the last successful sign-in, flags never-used accounts unless they're new, and adds a per-SKU summary with unassigned licenses. It also asks for the permission Microsoft says sign-in data needs (`AuditLog.Read.All`), which the original didn't.
- Intune: the original called 4 of 7 devices non-compliant, including one in its grace period and one that had just enrolled, and showed two devices that hadn't checked in for 60 days or ever as compliant. The rebuild keeps each compliance state apart and flags stale devices separately.
- SharePoint: the original never connected to SharePoint and only listed names. With no connection it still exited normally with "Audit complete. 0 permission entries" and an empty CSV. The rebuild shows each group's permission level and the site admins, flags "Everyone except external users", guests and Full Control, and stops without a report when no site can be read.

What the mocks can't tell me: how the real Graph cmdlets report a refusal, and whether the SharePoint property names match a live tenant. Each page lists what a first real run should be checked against. Details: [licenses](docs/M365-LicenseUsageReport.README.md), [Intune](docs/Intune-DeviceComplianceReport.README.md), [SharePoint](docs/SharePoint-BulkPermissionAudit.README.md).

## Testing
Every pull request runs `scripts/Invoke-ToolkitChecks.ps1` in GitHub Actions: PSScriptAnalyzer and 110 Pester tests with every AD, WinRM, Windows Update, Microsoft Graph and SharePoint call mocked, so it needs no domain and no tenant. The same script runs on my PC. The live tests in `tests/live/` run by hand against the home domain: the AD tests create a temporary OU and delete it afterwards, and the Windows Update tests only read. Results and what isn't covered: [docs/testing.md](docs/testing.md).

Mocks prove the logic; they don't prove what Windows does. Both incidents above passed every mocked test.

## Security
- No passwords in code, logs or output. Credentials come from `Get-Credential` and aren't stored.
- Who gets which groups is in a reviewed file, not copied from another person.
- The Microsoft 365 scripts only read, and ask Graph for the least privileged read permissions Microsoft lists for each call.
- Reports and logs can contain names and machine details, so `*.csv`, `*.log` and `output/` are gitignored. Published evidence has GUIDs and e-mail addresses masked.

## Repository layout
| Path | Contents |
|---|---|
| `*.ps1`, `*.pq` | The scripts |
| `config/` | `newhire-roles.psd1`: role to department, title and groups |
| `modules/ToolkitCommon/` | Shared logging, module check, password generator, UTC date handling and Graph sign-in |
| `scripts/` | `Invoke-ToolkitChecks.ps1`: the same checks locally and in GitHub |
| `tests/` | Mocked Pester tests (`StandIns.ps1` replaces the AD, Graph and SharePoint commands); `live/` has the tests that run against the home domain |
| `docs/` | A page per script, [testing](docs/testing.md), [interview guide](docs/interview-guide.md), `incidents/`, `evidence/` (unedited output from live runs) |
| `.github/workflows/` | "Lint and test" on every pull request |

## Limitations
- One domain controller and two servers, no WSUS, no Windows 11 clients. Replication between domain controllers isn't tested.
- No live test yet of a genuinely inactive account (the domain is too new); mocked only.
- Why `New-ADUser` skips the password flag on disabled accounts, and what set lark-hv01's reboot flag on 12-01, are both still unexplained.
- The Microsoft 365, Intune and SharePoint scripts have never run against a real tenant. The SharePoint audit doesn't list permissions granted straight to a person or sharing on single files.
- The VMware and Power Query scripts are untested originals with known problems.

The domain and servers are my home setup; all names and data in this repository are synthetic or sanitized.
