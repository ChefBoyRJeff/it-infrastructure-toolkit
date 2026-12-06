# AD-InactiveAccountReport.ps1

Reports enabled Active Directory user accounts that have not signed in within a threshold, for security reviews,
license reclamation and offboarding cleanup. Hardened and live-tested in M9.

## Why this exists
Stale accounts are a common audit finding and an easy way in for an attacker. This gives a repeatable list without
a full identity governance platform.

## Usage
```powershell
# From a computer that is not domain-joined (or as a different account):
$cred = Get-Credential 'LARKSPUR\jeff.admin'
.\AD-InactiveAccountReport.ps1 -DaysInactive 90 -Server lark-dc01.ad.larkspur.home.arpa -Credential $cred

# One OU only, CSV to a chosen file:
.\AD-InactiveAccountReport.ps1 -SearchBase 'OU=Staff,DC=ad,DC=larkspur,DC=home,DC=arpa' -OutputPath .\output\stale.csv
```
Rows go to the pipeline and, when there are any, to the CSV. Progress goes to the information stream
(`-InformationAction Ignore` hides it). A JSON-lines log goes to `<temp>\it-toolkit-logs\` unless `-LogPath` is given.

## How accounts are classified
| Status | Rule | Reported |
|---|---|---|
| `Inactive` | LastLogonDate older than the cutoff | yes |
| `NeverLoggedOn` | no sign-in recorded, account older than the cutoff | yes |
| (new) | no sign-in recorded, account created after the cutoff (for example a hire who has not started) | no, only counted in the log |

Disabled accounts are excluded by the query itself (an LDAP filter evaluated on the domain controller).

## Parameters
| Parameter | Default | Notes |
|---|---|---|
| `-DaysInactive` | 90 | 15 to 3650. See the 14-day note below |
| `-SearchBase` | whole domain | OU distinguished name |
| `-Server` | default DC | needed on a computer that is not domain-joined |
| `-Credential` | signed-in user | needs read access to user objects |
| `-OutputPath` | `.\InactiveAccounts_<yyyyMMdd>.csv` | folder must exist |
| `-LogPath` | `<temp>\it-toolkit-logs\AD-InactiveAccountReport_<yyyyMMdd>.log` | JSON lines |

## Design decisions
- **Minimum threshold of 15 days.** LastLogonDate comes from `lastLogonTimestamp`, which domain controllers only
  update when the stored value is 9 to 14 days old (Microsoft Learn: the Last-Logon-Timestamp schema page and
  "The lastLogonTimestamp attribute ... may not be accurate"). A shorter threshold could flag people who signed in
  within the last two weeks.
- **Fail loudly.** Any AD error stops the script with "AD query failed, no report written". The old version could
  produce an empty report on failure, which reads the same as "no stale accounts".
- **New accounts are not stale.** Without this rule, every account created for a future start date shows up.

## Tested
- 6 mocked Pester tests (`tests/AD-InactiveAccountReport.Tests.ps1`).
- Live, 12-06-2026, home domain (checks 2.1 to 2.4 in `docs/evidence/m9-03-live-run2.txt`): new account not reported,
  disabled account skipped, whole-domain scan of 16 enabled users, threshold of 10 rejected, unreachable DC fails loudly.
- Not tested live: a genuinely `Inactive` account. The home domain is newer than 90 days, and LastLogonDate cannot be
  set by hand. That path is covered by the mocked tests only.

## Requirements
- PowerShell 7.2 or later; ActiveDirectory module (RSAT); read access to user objects.
- On a computer that is not domain-joined, `$env:ADPS_LoadDefaultDrive = 0` before running avoids a harmless warning
  from the module trying to mount the AD: drive.
