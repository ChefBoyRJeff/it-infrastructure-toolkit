# Interview guide: toolkit hardening (M9)

Describe this as **hands-on project work in a home lab domain**, not production experience. The original scripts
were generalized examples; M9 rebuilt three of them and tested them against a real Active Directory domain I run at
home.

## 3-minute walkthrough

1. **Problem.** The toolkit's scripts looked finished but had never been tested, and three had real defects:
   - the onboarding script copied every group the manager belonged to (including any admin access) and used a
     guessable `TempP@ss####!` password;
   - the endpoint script called `Get-Service -ComputerName`, which doesn't exist in PowerShell 7;
   - the inactive-account report could turn a failed query into an empty, "all clear" report.
2. **What I built.**
   - The three scripts, each with pre-flight checks, structured output and a JSON-lines log.
   - A small shared module.
   - 40 mocked Pester tests and PSScriptAnalyzer, run by one script locally and as a required GitHub check.
   - A live test suite that creates a temporary OU in my home domain, runs 17 checks and deletes everything.
3. **What I found.** The first live run failed one check: a new, disabled account didn't get "must change password at
   next logon", although the script asked for it and every mocked test passed. I wrote down a hypothesis, tested it
   with a small diagnostic, and the diagnostic proved me partly wrong. Then I fixed the script to verify the setting
   by reading it back, and reran: 17 of 17.
4. **Show.** `docs/incidents/m9-01-...md`, then the three evidence files: the failure, the diagnosis and the passing
   rerun.

## Deep dive topics (10 minutes)

| Topic | Points |
|---|---|
| Role-based access | Access is defined in `config/newhire-roles.psd1` and changed by pull request. Copying a manager's groups spreads privilege; this is the "least privilege" answer. |
| Pre-flight + rollback | All reads happen before any write, and every problem is reported at once. After the create, any failure deletes the account (rollback), and a failed rollback names the account to delete by hand. |
| Password handling | `RandomNumberGenerator`, not `Get-Random` (predictable). It is a SecureString only, never logged or returned. The account stays disabled until day one, when the service desk sets a first password with the person present. |
| LastLogonDate | It is replicated from `lastLogonTimestamp`, which only updates when 9 to 14 days old, so the threshold minimum is 15. For exact times you would query `lastLogon` on every DC. |
| Fail loudly | A report that can't tell "nothing found" from "query failed" is worse than no report. |
| WinRM vs RPC | The snapshot needs one port (5985) and one call per machine. The collection code is 5.1-compatible because remote Windows Server endpoints run Windows PowerShell. |
| Testing | Stand-in functions let mocked tests run on Linux in GitHub. Mocks prove logic, live tests prove platform behavior, and m9-01 is the example. |

## Alternatives considered

| Decision | Alternative | Why not |
|---|---|---|
| Role file in the repo | Copy from a "template user" | Template users drift and get extra groups over time; a file gets reviewed |
| Disabled + unknown password | Print a temp password, or e-mail it | Anything printed or sent can leak; a Temporary Access Pass would be the cloud-era answer |
| Verify `pwdLastSet` after create | Trust `-ChangePasswordAtLogon` | m9-01 showed the parameter alone isn't enough for disabled accounts here |
| JSON output | Text report | Text can't be filtered, compared or ingested |

## The hardest problem (m9-01) in STAR form

- **Situation:** all 40 unit tests passed, and the first live run failed check 3.2: `pwdLastSet` was a timestamp, not 0.
- **Task:** find out whether it was my script or the platform, without guessing.
- **Action:**
  - Wrote the hypothesis and the expected value for 4 cases before running anything.
  - Reproduced with the plain AD cmdlets (no toolkit code).
  - The enabled case disproved the hypothesis: only disabled accounts created with a password lose the flag.
  - Fixed by setting the flag in a separate write and reading it back, rolling back if it isn't 0.
- **Result:** 17 of 17 on the rerun, with an incident write-up that separates what was confirmed from what wasn't (the
  internal reason is still unknown). My own change, making accounts disabled by default, was what exposed it.

## Likely questions

**Why did the unit tests miss it?**
The mock of `New-ADUser` returned what I assumed AD would do. Mocks test my logic against my assumptions; only the
live test checked AD itself.

**How do you know the fix works and isn't a coincidence?**
The diagnostic (case D) showed `Set-ADUser` gives 0 on a disabled account with a password. The rerun showed 0 through
the real script. And the script now refuses to continue unless it reads 0 back, so if the behavior changes it fails
safely instead of silently.

**What would you change for production?**
- Run as a dedicated account with delegated rights on the user OU and the role groups, not a domain admin.
- Trigger it from the HR system, not by hand.
- Add a Temporary Access Pass for the first sign-in in Entra ID.
- Use a test domain with two DCs to cover replication.
- Send the JSON logs to a central log system.

**Did you write this yourself?**
I designed and ran it, and made the decisions (role file, disabled by default, fail loudly). I used an AI coding
assistant to write and review code and tests, and I verified everything by running the checks and the live tests
myself. The evidence files are unedited output from those runs.

**What's the difference between authentication and authorization here?**
`-Credential` authenticates me to the DC. What the account may do (create users in an OU, change group membership)
is authorization, set by delegation on those objects. The new hire's role file controls their authorization.
