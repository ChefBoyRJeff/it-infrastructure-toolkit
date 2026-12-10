# Interview guide

How I talk about this toolkit in an interview. The scripts started as generalized versions of ones I used at work. I rebuilt four of them and tested them against my home Active Directory domain and its two servers, so I describe that part as hands-on project work in a home domain, not production experience. Later I rebuilt four more: the asset forecast and the three Microsoft 365 scripts. The Microsoft 365 ones are tested with mocks only, and I say that every time. The proof is in [`evidence/`](evidence/) and the [incident reports](incidents/).

## The 30-second version
I took four PowerShell scripts I'd used for everyday admin work and rebuilt them properly: new-hire provisioning, an inactive-account report, a server health snapshot and a Windows Update compliance report. Each one checks everything before it changes anything, fails loudly instead of writing an empty report, and has mocked Pester tests that run on every pull request. Then I tested them live against my home domain. The live tests found two things no mock could: a disabled new account that didn't get "must change password", and a Windows Update call that's denied over remote PowerShell. The patch report then caught a real pending reboot and a real Patch Tuesday.

## 3-5 minute walkthrough
Problem (40 s). The scripts looked finished but had never been tested, and they had real defects. The onboarding script copied every group the manager belonged to, including any admin access, and used a guessable password pattern. The health script called `Get-Service -ComputerName`, which doesn't exist in PowerShell 7. The inactive-account report could turn a failed query into an empty, "all clear" report. And the patch report only looked at the newest hotfix date and called every error "Unreachable".

What I built (60 s). Groups for a new hire now come from a role file that only changes through a pull request, and the account is created disabled with a random password nobody sees. Every check runs before anything is created, and a failure halfway rolls back. The reports stop with an error instead of writing an empty file. The patch report collects facts over WinRM and applies five rules on my PC, so every finding has a reason. There are 110 mocked Pester tests and PSScriptAnalyzer behind a required GitHub check, including the asset forecast and the three Microsoft 365 scripts I rebuilt later.

What the live tests found (60 s). The first live AD run failed one of 17 checks: a disabled account created with `-ChangePasswordAtLogon $true` didn't get the flag. I wrote down a hypothesis before testing it, and a small diagnostic proved me partly wrong. Now the script sets the flag in a separate step, reads it back and rolls back if it isn't set. The rerun passed 17 of 17. For the patch report, I probed every data source before writing code, and the usual reboot check came back access denied over WinRM. Microsoft's list of what remote callers may use explained why, so the report reads the registry instead.

Results (30 s). Over one patch cycle, the report flagged my Hyper-V host for a pending reboot, and after a reboot it came back Compliant. The morning after Patch Tuesday it flagged both servers with the December security update pending, and after I installed it, both came back Compliant on the new build.

## 10-minute deep dive (pick by audience)
| Minutes | Topic | Show |
|---|---|---|
| 0-2 | Least privilege for new hires: the role file, disabled by default, no password anyone sees | `config/newhire-roles.psd1`, [NewHire page](NewHire-ProvisioningAutomation.README.md) |
| 2-3 | Pre-flight checks and rollback | NewHire page, "What it does" |
| 3-5 | m9-01: hypothesis first, the diagnostic that disproved it, read-back as the fix | [m9-01](incidents/m9-01-must-change-password-not-set.md), [m9-02](evidence/m9-02-diag-pwdlastset.txt) |
| 5-6 | `LastLogonDate` and why the threshold minimum is 15 days | [AD-InactiveAccountReport page](AD-InactiveAccountReport.README.md) |
| 6-8 | Measure first: the probes, definition updates, m10-01 | [m10-00](evidence/m10-00-probes.txt), [m10-01](incidents/m10-01-systeminfo-access-denied.md) |
| 8-9 | Detect, fix, verify over a patch cycle | [m10-02](evidence/m10-02-after-reboot.txt), [m10-03](evidence/m10-03-patch-tuesday.txt), [m10-04](evidence/m10-04-after-updates.txt) |
| 9-10 | Mocks versus live tests, and what isn't covered | [testing](testing.md) |

## Problems worth telling (situation, action, result)
| Story | What happened | What I did | Result |
|---|---|---|---|
| A flag the cmdlet didn't set | Every mocked test passed; live check 3.2 found `pwdLastSet` was a timestamp, not 0 | Wrote the hypothesis and expected values for 4 cases, then reproduced with the plain AD cmdlets | Only disabled accounts created with a password lose the flag; the script now sets it separately and reads it back; 17 of 17 ([m9-01](incidents/m9-01-must-change-password-not-set.md)) |
| A call that's denied remotely | `Microsoft.Update.SystemInfo` returned `0x80070005` over WinRM as a local admin, while other Windows Update objects worked | Found Microsoft's list of interfaces remote callers may use; switched to the registry keys Windows sets for a pending restart | The reboot rule works on both servers, and a separate direct read agrees ([m10-01](incidents/m10-01-systeminfo-access-denied.md)) |
| A report that's always red | The only pending update on both servers was a Defender definition, released several times a day | Excluded definition updates by Windows Update's own category, not by title | The report flags real patches; definitions are listed but not counted ([m10-00](evidence/m10-00-probes.txt)) |
| A sync command that only works on the server | The first live test of `-SyncServer` stopped at its first remote read with "no endpoint listening at net.pipe://localhost/ADSyncManagement". My first guess, that the sync service was down, was wrong: it had been running for two days | Ran each ADSync cmdlet on its own over WinRM, three times: only the run-history cmdlet failed, with "The pipe name could not be obtained"; the scheduler and run status worked from the same session | Rebuilt the test to watch the run status and the event log instead; 9 of 9 passed, and the delta cycle ran clean with the domain's LDAP protections enforced ([m9-04](evidence/m9-04-syncserver-live.txt)) |
| Detect, fix, verify | The report flagged lark-hv01 for a pending reboot | Rebooted, reran | Compliant, with pending file renames 62 to 0 ([m10-02](evidence/m10-02-after-reboot.txt)) |
| Patch Tuesday | The morning after, both servers NonCompliant with KB5134635 and KB5137282 pending | Installed them and rebooted | Both Compliant on build 26100.34029 ([m10-03](evidence/m10-03-patch-tuesday.txt), [m10-04](evidence/m10-04-after-updates.txt)) |
| Reports that looked right on fake data | My tenant has no Microsoft 365 licenses, so the license, Intune and SharePoint scripts could only be tested with stand-ins | Ran the original and the rebuilt version of each through the same stand-ins and the same synthetic data, plus a failure case for each | The originals flagged a daily phone user as inactive, missed a never-used account, showed two silent devices as compliant, and wrote an empty SharePoint audit with no connection; the rebuilds didn't ([m12-01](evidence/m12-01-cloud-scripts.txt)) |
| A forecast that hid the backlog | The original asset forecast never counted assets already past five years, and a blank date reused the previous row's date | Rebuilt it with an `Overdue` row and errors that name the line, then ran both versions side by side on the same inputs | The rebuild found 2 overdue assets the original missed, and stopped on 3 of 4 broken inputs where the original wrote a report anyway ([m11-01](evidence/m11-01-asset-forecast.txt)) |

## Questions I expect
**Q: Why not copy the manager's groups? That's how a lot of places do it.**
Because it spreads privilege. If the manager has admin access or a group left over from an old project, the new hire gets it too. A role file says exactly what each role gets, and it only changes through a reviewed pull request. Template users have the same problem as copying a manager: they drift.

**Q: Why did the unit tests miss m9-01?**
The mock of `New-ADUser` returned what I assumed AD would do. Mocks test my logic against my assumptions; only the live test checked what AD actually does. Both of my incidents passed every mocked test.

**Q: How do you know the m9-01 fix works and isn't a coincidence?**
The diagnostic showed `Set-ADUser -ChangePasswordAtLogon $true` gives 0 on a disabled account. The rerun showed 0 through the real script. And the script now refuses to continue unless it reads 0 back, so if the behavior ever changes, it fails safely instead of silently. Why `New-ADUser` behaves that way is still not determined, and the write-up says so.

**Q: Why won't the inactive-account report take a threshold under 15 days?**
`LastLogonDate` comes from `lastLogonTimestamp`, which domain controllers only update when the stored value is 9 to 14 days old. A shorter threshold could flag someone who signed in last week. For an exact time you'd query `lastLogon` on every domain controller.

**Q: Why not WSUS, Intune or Azure Update Manager?**
In a real environment I'd use one of those for reporting across many machines. This script is for a quick check of a few servers, or a site without that tooling. For Azure and Arc-enabled servers, Azure Update Manager does assessment and patching.

**Q: Why doesn't the patch report install updates?**
It's a report. Installing is a change that needs a maintenance window and approval, and Windows Update doesn't allow remote installation anyway. Keeping "detect" separate from "change" is deliberate.

**Q: What's the difference between authentication and authorization here?**
`-Credential` authenticates me to the domain controller. What that account may do, like create users in an OU or change group membership, is authorization, set by delegation on those objects. The role file controls the new hire's authorization.

**Q: Your Microsoft 365 scripts have never touched a real tenant. Why should I trust them?**
You shouldn't trust them fully yet, and the pages say so. What the mocks prove is the logic: which accounts get flagged, which devices count as stale, and that a failed call stops the script instead of producing an empty report. I checked every permission and property against Microsoft's documentation before writing code. What they can't prove is how the real cmdlets behave, for example whether a refused Graph call throws or just writes an error. The script handles both, but I'd still do a first real run next to the admin center and compare.

**Q: Why the last successful sign-in and not the last sign-in?**
Graph's `lastSignInDateTime` is the last interactive attempt, and it counts failed attempts too. Someone who reads mail on a phone may not sign in interactively for months, because the app signs in non-interactively. In my test data the original flagged exactly that user. `lastSuccessfulSignInDateTime` covers both kinds and only counts successes, but Microsoft only started recording it at the end of 2023, so the script falls back to the later of the two attempt times and says which one it used.

**Q: Why not just use the Microsoft 365 admin center reports?**
For one tenant and a quick look, I would. The script is for a repeatable review: the same rules every month, a CSV you can hand to finance, and a per-SKU count of licenses sitting on accounts nobody uses.

**Q: Did you write this yourself?**
I designed and ran it, and made the decisions: the role file, disabled by default, failing loudly, facts remote and rules local. I used an AI coding assistant to write and review code and tests, and I verified everything by running the checks and the live tests myself. The evidence files are unedited output from those runs.

## Practice (answer out loud, without notes)
1. Walk me through what the new-hire script does, in order, and where it can roll back.
2. The inactive-account report returns no rows. How do you know that's true?
3. A server shows `Incomplete`. What does that mean, and what do you check?
4. A server shows `Unreachable`. Give three different causes.
5. Why does the patch report collect facts remotely but apply the rules locally?
6. What would you change before running the new-hire script in production?
7. You rebuilt the Microsoft 365 scripts without a tenant. What did you check, and what's still unproven?
8. Two of the ten scripts are still the originals. Why did you leave them?

### Model answers
Check your own answers against these. Don't memorize them; an answer recited word for word sounds rehearsed.

**1. New-hire order.** First, read-only checks: the manager exists, every group for the role exists, the OU exists, and the name isn't taken. All problems are reported at once, and nothing is created if any check fails. Then it creates the account, disabled, with a random 24-character password that's never shown or logged. Then it sets "must change password" and reads it back, then adds the groups. If anything after the create fails, it deletes the account it just made, and if that delete fails too, the error names the account to remove by hand. `-WhatIf` runs only the checks.

**2. No rows.** The report stops with an error when the AD query fails, so an empty result means the query worked and found nothing. The log records how many enabled users it scanned: 16 in my live test. If that number looks wrong, the scope (`-SearchBase`) is the first thing to check.

**3. `Incomplete`.** A fact the rules need couldn't be read, so the report won't call the server compliant. The reason names which fact. I'd check whether that source works on that server, for example whether a Windows Update scan has ever run there.

**4. `Unreachable`.** The name didn't resolve, access was denied, or WinRM isn't enabled or reachable on port 5985. The report keeps the exact message from the connection error because each one needs a different fix.

**5. Facts remote, rules local.** The remote code only has to run in Windows PowerShell 5.1, which is what the servers have, and it stays small. The rules are plain PowerShell 7 code with a test for each rule and each boundary, and they run without a server. One test sends the facts through the same serializer WinRM uses, because an empty list that came back as nothing would have turned every server `Incomplete`.

**6. New-hire in production.** Run it as a dedicated account with delegated rights on the user OU and the role groups, not a domain admin. Trigger it from the HR system instead of by hand. Add a Temporary Access Pass in Entra ID for the first sign-in. Test it in a domain with two domain controllers, and send the JSON logs to a central log system.

**7. Microsoft 365 without a tenant.** Before writing code I checked each permission, property and value against Microsoft's docs: `AuditLog.Read.All` and Entra ID P1 for sign-in data, `LicenseAssignment.Read.All` for the license list, the seven Intune compliance states, and that the SharePoint module needs `Connect-SPOService` first and `-UseWindowsPowerShell` on PowerShell 7. Then 26 mocked tests, and a side-by-side run of the originals and the rebuilds on the same synthetic data. Still unproven: how the real cmdlets fail, and whether the SharePoint property names match a live tenant. A first real run next to the admin center would settle both.

**8. The two originals.** The VMware check needs a vCenter and the Power Query script needs Excel desktop, and I have neither at home. They're useful in an environment that has them, so I kept them as reference scripts and say they're untested. Their pages list the problems I found by reading the code, for example the Power Query script subtracts a date from a datetime, which M doesn't allow. When I rebuilt the others, running the originals side by side found problems reading hadn't, like the asset forecast reusing the previous row's date when one was blank.

## Honest limits
- One domain controller and two servers, no WSUS and no Windows 11 clients.
- No live test of a genuinely inactive account (the domain is too new).
- Why `New-ADUser` skips the password flag on disabled accounts, and what set lark-hv01's reboot flag on 12-01, are still unexplained.
- The Microsoft 365, Intune and SharePoint scripts are tested with mocks only; none has run against a real tenant.
- Two scripts (VMware and Power Query) are untested originals with known problems.

## Skills this maps to
The toolkit is mostly on-premises Windows administration, so it sits next to AZ-104 rather than inside it.

| Area | Where |
|---|---|
| Identity and least privilege: role-based groups, delegated rights, authentication versus authorization | [NewHire page](NewHire-ProvisioningAutomation.README.md), [m9-01](incidents/m9-01-must-change-password-not-set.md) |
| Account hygiene and access reviews | [AD-InactiveAccountReport page](AD-InactiveAccountReport.README.md) |
| Update management and compliance reporting | [WindowsUpdate-ComplianceReport page](WindowsUpdate-ComplianceReport.README.md) |
| Remote management over WinRM, troubleshooting with evidence | [Get-EndpointDiagnosticSnapshot page](Get-EndpointDiagnosticSnapshot.README.md), [m10-01](incidents/m10-01-systeminfo-access-denied.md) |
| Microsoft 365 licensing, device compliance and SharePoint access reviews with Microsoft Graph (least privilege read permissions) | [licenses](M365-LicenseUsageReport.README.md), [Intune](Intune-DeviceComplianceReport.README.md), [SharePoint](SharePoint-BulkPermissionAudit.README.md) |
| Automated testing and CI | [testing](testing.md), `.github/workflows/checks.yml` |
