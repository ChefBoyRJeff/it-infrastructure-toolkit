# m9-01: New hire created without "must change password at next logon"

| | |
|---|---|
| Date | 12-06-2026, 12:36 PM to 12:41 PM EST |
| Environment | Larkspur home domain `ad.larkspur.home.arpa`; DC `lark-dc01` (Windows Server 2025 Standard Evaluation, build 26100); admin PC not domain-joined, PowerShell 7.6.10, ActiveDirectory module 1.0.1.0 |
| Found by | Live test 3.2 (`tests/live/Invoke-LiveTests.ps1`) |
| Impact | Test account only, deleted by the test's teardown. In real use, a new hire's first password would not have been forced to change. |
| Status | Fixed and verified (live run 2: 17 of 17 passed) |

## Symptoms

Live test 3.2 created `ana.reyes` with `NewHire-ProvisioningAutomation.ps1` and read the account back. Every attribute was correct (disabled, Operations, manager, the 2 role groups) except one:

```
FAIL 3.2: ... enabled=False pwdLastSet=134410522135518731 dept=Operations manager=CN=Toolkit Manager groups=GG-Toolkit-AllStaff,GG-Toolkit-Dispatch
```

`pwdLastSet` = 0 is how AD stores "user must change password at next logon". 134410522135518731 is a timestamp: the moment the account was created. The script had passed `-ChangePasswordAtLogon $true` to `New-ADUser`.

All 40 mocked Pester tests passed before this run. They could not catch it: the mock returned what we assumed AD would do.

Evidence: [m9-01-live-run1.txt](../evidence/m9-01-live-run1.txt)

## Hypothesis (written before the diagnosis)

`New-ADUser` writes `pwdLastSet = 0` first and then sets the password as a separate step. Setting a password stamps `pwdLastSet` with the current time, which would erase the flag for every account created with a password. If so:
- case A (disabled, with password) and case B (enabled, with password) would not be 0;
- case C (no password) and case D (A plus `Set-ADUser`) would be 0.

## Diagnosis

`tests/live/Test-PwdLastSetBehavior.ps1` created 3 users in a temporary OU with the plain AD cmdlets (not the toolkit script), read `pwdLastSet`, and deleted the OU. It used one user per case.

| Case | How the user was created | Expected | Actual |
|---|---|---|---|
| A | password, `-ChangePasswordAtLogon $true`, **disabled** | not 0 | **134410524071167934** (not 0) |
| B | password, `-ChangePasswordAtLogon $true`, **enabled** | not 0 | **0** |
| C | no password, `-ChangePasswordAtLogon $true`, disabled | 0 | 0 |
| D | user A, then `Set-ADUser -ChangePasswordAtLogon $true` | 0 | 0 |

Evidence: [m9-02-diag-pwdlastset.txt](../evidence/m9-02-diag-pwdlastset.txt)

**Case B disproved the hypothesis.** An enabled account created with a password kept the flag. Only a disabled account created with a password lost it.

## Root cause

**Confirmed:** in this environment, `New-ADUser -AccountPassword <pw> -ChangePasswordAtLogon $true -Enabled $false` leaves `pwdLastSet` at the creation time instead of 0. Two disabled accounts showed it (live run 1 and case A); one enabled account did not (case B).

**Not determined:** why the cmdlet behaves differently for enabled and disabled accounts. One untested idea: enabling the account is a later write that happens to re-apply the flag. A search of Microsoft Learn (New-ADUser, Set-ADUser, pwdLastSet) did not turn up this behavior. With one sample per case, it should be treated as observed behavior, not a documented rule.

**Contributing cause (the M9 change itself):** the original script created accounts enabled, so it would not have hit this. The M9 change to create accounts disabled by default exposed it, and the mocked tests assumed the cmdlet does what its parameter says.

## Remediation

`NewHire-ProvisioningAutomation.ps1` no longer relies on `New-ADUser` for the flag. After creating the account it:
1. runs `Set-ADUser -ChangePasswordAtLogon $true` as a separate write (case D showed this works on a disabled account);
2. reads `pwdLastSet` back;
3. if it is not 0, throws inside the rollback block, so the account is deleted before any group is added.

Two Pester tests cover it:
- the flag is set and read back;
- a non-zero `pwdLastSet` rolls the account back with no group added.

## Verification

Live run 2, after the fix: `PASS 3.2 ... enabled=False pwdLastSet=0 ...`, and 17 of 17 checks passed. The script log now records `Must change password at next logon: set and verified (pwdLastSet 0)`.

Evidence: [m9-03-live-run2.txt](../evidence/m9-03-live-run2.txt)

## Prevention

- **Verify security settings by reading them back from the system,** not by trusting the parameter that set them. The script now does this for the one setting that protects the first password.
- **Mocked tests prove the script's logic; only a live test proves what the platform actually does.** The live test suite stays in `tests/live/` and is rerun before changes to the provisioning flow.
- **Write the hypothesis and its expected results down before the diagnostic run,** so a wrong guess is visible (case B) instead of being explained away afterwards.
