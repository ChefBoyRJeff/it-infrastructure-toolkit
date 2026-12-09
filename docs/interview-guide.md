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

# Interview guide: Windows Update compliance (M10)

Again **hands-on project work against my home servers**, not production experience.

## 3-minute walkthrough

1. **Problem.** The old patch report looked at one thing, the newest hotfix date. It called every failure
   "Unreachable" with no reason, its help promised a pending-update count that didn't exist, and a missing date
   counted as stale (in PowerShell, `$null` is less than any date).
2. **Measure first.** Before writing code I ran two read-only probes against both servers over WinRM. They showed
   three things that changed the design:
   - the only pending update on both servers was a Microsoft Defender definition, released several times a day;
   - the Windows Update reboot check is denied over WinRM even for an administrator (incident m10-01);
   - my Hyper-V host really had a pending reboot.
3. **What I built.**
   - The server only collects facts; my PC applies five rules and gives a reason for each finding.
   - Five statuses. `Incomplete` means a fact is missing, so the report never calls a server compliant because a
     check couldn't run.
   - 24 mocked tests (64 in the repository), then 13 live checks against both servers.
4. **Result.** `lark-dc01` Compliant, `lark-hv01` NonCompliant with "reboot pending (Component Based Servicing)". A
   separate direct read of the same registry keys and hotfix dates agreed with the report (live check 1.4).
5. **Show.** `docs/evidence/m10-00-probes.txt` (what the design is based on), the incident, then the live run.

## Deep dive topics (10 minutes)

| Topic | Points |
|---|---|
| Choosing data sources | `Get-HotFix` lists only Component Based Servicing updates, which is exactly "OS patches", and is a weakness for anything else. WUA history is complete, but its newest entry is almost always a Defender definition, and its categories were empty for the November security update. Each fact comes from the source that answers it. |
| Definition updates | Identified by WUA's own `Definition Updates` category on the pending update, not by matching titles. Counting them would make every server permanently non-compliant, and a report that is always red gets ignored. |
| Remote WUA | Microsoft documents which WUA interfaces remote callers can use. Search, history and the Automatic Updates results are on the list; `ISystemInformation` is not, which explains the access denied. Downloading and installing aren't allowed remotely either, which suits a read-only report. |
| Facts remote, rules local | The remote code only has to run in Windows PowerShell 5.1. The rules are plain PowerShell 7 code with tests for each rule and each boundary. One test sends the data through the same serializer WinRM uses, because an empty list that came back as "nothing" would have turned every server `Incomplete`. |
| Unreachable vs Error | A `PSRemotingTransportException` means the connection failed: name not resolved, access denied, WinRM off. Each needs a different fix, so the exact message is kept. Anything else means it connected and the collection broke. |
| Cached vs online scan | Cached takes about 1 s per server and puts no load on the update service, but it is only as current as the last scan, so scan age is a rule. Online takes seconds to a minute and shows what is available right now. |

## The hardest problem (m10-01) in STAR form

- **Situation:** I planned to read "reboot required" from the Windows Update API, the usual way.
- **Task:** confirm every data source works over WinRM before building on it.
- **Action:**
  - Probed each source on both servers and recorded the result.
  - `Microsoft.Update.SystemInfo` returned `0x80070005` (access denied), although the same session was a local
    administrator and the other WUA objects worked.
  - Found the reason in Microsoft's list of interfaces available to remote callers, and switched to the two registry
    keys Windows sets for a pending restart.
- **Result:** the reboot rule works on both servers, and a separate direct read agrees with it. The incident write-up
  separates what is documented from what is inferred and not tested (that the call works in a local console
  session). My prediction that every WUA object would work was wrong, and the write-up says so.

## Likely questions

**Why not WSUS, Intune or Azure Update Manager?**
In a real environment I would use one of those for reporting across many machines. This script is for a quick check
of a few servers, or a site without that tooling. For Azure and Arc-enabled servers, Azure Update Manager does
assessment and patching.

**Why doesn't it install updates?**
It's a report. Installing is a change that needs a maintenance window and approval, and WUA doesn't allow remote
installation anyway. Separating "detect" from "change" is deliberate.

**What would you change for production?**
- Run it as a dedicated account with only the remote rights it needs, not a domain admin.
- Run it on a schedule and send the JSON to a log system with an alert on `NonCompliant`.
- Test it against WSUS-managed clients and Windows 11.
- Add the security update release date, so patch age is measured against the latest release instead of a fixed
  35 days.

**Did it catch anything real?**
Two things, both with evidence:
- **Detect, fix, verify.** It flagged my Hyper-V host for a pending reboot. I rebooted it, reran the report, and it
  came back Compliant with 0 pending file renames (m10-02).
- **New updates.** The morning after Patch Tuesday, before I installed anything, it flagged both servers with the
  December security update and the .NET update pending. The daily Defender definition was still listed but not
  counted (m10-03). After I installed them and rebooted, both came back Compliant on the new build (m10-04).

**What is still unexplained?**
What set the host's reboot flag after its last boot. The reboot cleared it before I captured the cause. Next time I
would record the staged servicing packages and the servicing log (CBS.log) before rebooting. I'd rather say "not
determined" than guess.
