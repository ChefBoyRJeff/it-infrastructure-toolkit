# NewHire-ProvisioningAutomation.ps1

Creates a new hire's Active Directory account with exactly the groups defined for their role. Manual onboarding is
slow and inconsistent, so this makes it one command: access comes from a reviewed file, every check runs before any
change, and a failure halfway rolls back. Rebuilt and tested live against my home domain in December 2026.

## Usage
```powershell
$cred = Get-Credential 'LARKSPUR\jeff.admin'
$dc = @{ Server = 'lark-dc01.ad.larkspur.home.arpa'; Credential = $cred }

# Dry run: runs the real pre-flight checks, changes nothing
.\NewHire-ProvisioningAutomation.ps1 -FirstName Ana -LastName Reyes -Role Dispatcher -Manager toolkit.manager @dc -WhatIf

# Create (disabled until day one)
.\NewHire-ProvisioningAutomation.ps1 -FirstName Ana -LastName Reyes -Role Dispatcher -Manager toolkit.manager @dc
```
Returns one object: sAMAccountName, UPN, DN, role, groups added, enabled, whether a sync was started, and
`PasswordShown = False`.

## What it does
1. Loads `config/newhire-roles.psd1` and checks the role exists.
2. Pre-flight, read only: the manager exists, every group for the role exists, the OU exists, and the
   sAMAccountName, UPN and object name are all free. Every problem is reported at once and nothing is created.
3. Creates the user with a 24-character random password (operating system random number generator) that is never
   displayed, logged or returned. The account is disabled unless `-Enable` is given.
4. Sets "must change password at next logon" again and reads `pwdLastSet` back; it must be 0 (incident m9-01).
5. Adds the role's groups.
6. If step 4 or 5 fails, deletes the new account (rollback) and throws. If the rollback also fails, the error
   says which account to delete by hand.
7. Optional `-SyncServer`: starts an Entra Connect delta sync on that server over WinRM. A sync failure is a warning
   only; the account is complete and the scheduled sync picks it up.

## Role file
```powershell
@{
    UpnSuffix = 'ad.larkspur.home.arpa'
    UserOU    = 'OU=Toolkit-Test,DC=ad,DC=larkspur,DC=home,DC=arpa'
    Roles     = @{
        Dispatcher = @{ Department = 'Operations'; Title = 'Dispatcher'; Groups = @('GG-Toolkit-AllStaff', 'GG-Toolkit-Dispatch') }
    }
}
```
The committed file matches the temporary M9 test OU. For another domain, copy it to `newhire-roles.local.psd1`
(gitignored) and pass `-RoleConfigPath`.

## Parameters
| Parameter | Notes |
|---|---|
| `-FirstName`, `-LastName` | letters, spaces, hyphens, apostrophes; 1 to 32 characters |
| `-Role` | a role in the role file |
| `-Manager` | sAMAccountName; must exist |
| `-SamAccountName` | overrides the generated `first.last` (accents removed, at most 20 characters) |
| `-Enable` | create enabled; default disabled |
| `-RoleConfigPath` | default `config/newhire-roles.psd1` |
| `-Server`, `-Credential` | used for every read and write, so pre-flight and changes see the same DC |
| `-SyncServer` | optional Entra Connect server |
| `-WhatIf`, `-Confirm` | standard |

## Changes from the original version (breaking)
| Before | After | Why |
|---|---|---|
| Copied every group of the manager | Groups from the role file | Copying a manager's groups also copies their privileged access |
| `TempP@ss####!` (`Get-Random`) | 24 random characters, never shown | The old pattern had 9,000 possible values and anyone reading the script knew it |
| Created enabled | Disabled unless `-Enable` | An unused enabled account with a known password pattern is a target |
| No checks | Pre-flight, `-WhatIf`, rollback | No half-created accounts |
| `-Department`, `-Title`, `-OUPath`, contoso values | From the role file | One reviewed source of truth |
| `Start-ADSyncSyncCycle` always, locally | Optional `-SyncServer`, remote | It only worked when run on the sync server |

## Tested
- 19 mocked Pester tests (`tests/NewHire-ProvisioningAutomation.Tests.ps1`).
- Live, 12-06-2026, home domain (checks 3.1 to 3.6 in `docs/evidence/m9-03-live-run2.txt`):
  - `-WhatIf` created nothing;
  - a real account was created disabled, with `pwdLastSet` 0, the manager and the role's groups only;
  - the password was not in the log;
  - a duplicate and a missing group were stopped by the pre-flight;
  - a failing group add rolled the account back.
- First live run found incident [m9-01](incidents/m9-01-must-change-password-not-set.md).
- Live, 12-10-2026, `-SyncServer` against lark-sync01 (Entra Connect Sync), with the domain's LDAP protections enforced
  ([m9-04](evidence/m9-04-syncserver-live.txt), `tests/live/Test-SyncServer.ps1`): 9 of 9 checks passed.
  - the script started a delta cycle over WinRM and returned `SyncStarted` True; the cycle ran import, sync and
    export on both connectors in 12.8 s with no errors in the sync engine's log;
  - with a sync server that does not exist, the account was still created, `SyncStarted` was False and the warning
    was logged.
- What the first try of that test found: `Get-ADSyncRunProfileResult` (run history) fails over WinRM with "The pipe
  name could not be obtained for net.pipe://localhost/ADSyncManagement", while the scheduler, run status and connector
  cmdlets work from the same session. The script doesn't use run history, so it wasn't affected; the test watches the
  run status and the event log instead.

## Requirements
PowerShell 7.2 or later; ActiveDirectory module (RSAT); rights to create users in the OU and change the groups'
membership.
