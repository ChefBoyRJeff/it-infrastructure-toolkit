# Testing

The eight rebuilt scripts are tested with mocked tests, and the four that touch Active Directory or servers are also tested live. The three Microsoft 365 scripts are mocked only: my tenant has no Microsoft 365 licenses. Mocked tests prove the script's logic on any machine, and run on
every pull request. Live tests prove what Active Directory and Windows actually do, and run by hand against the
Larkspur home domain and servers. Neither replaces the other: incident
[m9-01](incidents/m9-01-must-change-password-not-set.md) passed every mocked test and was caught by the live test. In
M10 the order was reversed: read-only probes measured the real servers first, and incident
[m10-01](incidents/m10-01-systeminfo-access-denied.md) changed the design before any code was written.

## 1. Repository checks (automatic)

```powershell
./scripts/Invoke-ToolkitChecks.ps1
```
- PSScriptAnalyzer (`PSScriptAnalyzerSettings.psd1`) on the hardened files. Any warning or error fails.
- Pester on `tests/*.Tests.ps1`. Every AD, CIM, event log, hotfix, Windows Update, remoting, Microsoft Graph and
  SharePoint Online call is mocked: no domain, no tenant, no network, no credentials. `tests/StandIns.ps1` defines stand-in functions for those commands, so the
  tests behave the same on Linux (where they do not exist) and on Windows (where the real AD cmdlets would bind
  parameters differently). `New-Object -ComObject` only exists on Windows, so its stand-in takes `-ComObject` and
  passes every other call to the real `New-Object`. M12 added stand-ins for the Graph and SharePoint cmdlets, so the
  Microsoft 365 tests need none of those modules installed.
- Fails if a stand-in function is left behind after the tests.

The GitHub workflow `.github/workflows/checks.yml` ("Lint and test") runs the same script on every pull request and
push to `main`. It is a required check for `main`.

| Area | Tests |
|---|---|
| `ToolkitCommon` module | 14 |
| `AD-InactiveAccountReport.ps1` | 6 |
| `Get-EndpointDiagnosticSnapshot.ps1` | 7 |
| `NewHire-ProvisioningAutomation.ps1` | 19 |
| `WindowsUpdate-ComplianceReport.ps1` | 24 |
| `AssetForecast-Export.ps1` | 14 |
| `M365-LicenseUsageReport.ps1` | 10 |
| `Intune-DeviceComplianceReport.ps1` | 7 |
| `SharePoint-BulkPermissionAudit.ps1` | 9 |
| Total | 110 |

Results: 40 passed on 12-06-2026 (M9), 64 passed on 12-08-2026 (M10), 78 passed on 12-10-2026 (M11) and 110 passed
on 12-10-2026 (M12), each on Linux (development) and on the Windows admin PC (check 0.1 of each live run; section 1
of m11-01 and m12-01).

## 2. Live tests (by hand)

### Active Directory and endpoint scripts (M9)

```powershell
./tests/live/Invoke-LiveTests.ps1
```
Needs: the ActiveDirectory module, network access to `lark-dc01` (AD Web Services, port 9389) and `lark-hv01` (WinRM,
5985), and the `LARKSPUR\jeff.admin` password, typed into a `Get-Credential` prompt. Takes 1 to 3 minutes. Writes
`output/m9-live.txt` (gitignored) with GUIDs and e-mail addresses masked.

| # | Checks |
|---|---|
| 0 | Repository checks on Windows; read the domain from a non-domain PC |
| 1 | Create a temporary `OU=Toolkit-Test`: 2 groups, a disabled manager, an enabled idle user |
| 2 | Inactive report: new account not reported, whole-domain read, threshold under 15 rejected, unreachable DC fails loudly |
| 3 | New hire: `-WhatIf`; real create (disabled, `pwdLastSet` 0, manager, role groups only); password not logged; duplicate and missing group stopped by pre-flight; group-add failure rolled back |
| 4 | Snapshot: this PC, `lark-hv01` over WinRM, a host that does not exist |
| 5 | Teardown: delete the OU and every test account, then check nothing is left. Runs even after a failure |

`tests/live/Test-PwdLastSetBehavior.ps1` is the diagnostic for m9-01. It creates three users with the plain AD
cmdlets, reads `pwdLastSet` on each and deletes them.

### Entra Connect delta sync (`-SyncServer`)

```powershell
./tests/live/Test-SyncServer.ps1
```
Needs: the ActiveDirectory module, AD Web Services (9389) on `lark-dc01`, WinRM (5985) to `lark-sync01` and
`lark-dc01`, and the `LARKSPUR\jeff.admin` password, typed into a `Get-Credential` prompt. Takes 1 to 6 minutes, most of
it waiting for the sync. Writes `output/syncserver-live.txt` (gitignored) with GUIDs, e-mail addresses and the tenant
name masked. The test OU is outside the synced OU, so nothing from the test reaches Entra ID.

| # | Checks |
|---|---|
| 1 | `lark-sync01` reachable, ADSync loads, no sync running, not in staging mode |
| 2 | Temporary `OU=Toolkit-Test` with 2 groups and a disabled manager |
| 3 | New hire with `-SyncServer`: `SyncStarted` True and logged |
| 4 | The cycle is seen running and finishes; no errors from the sync engine in the Application log since it started |
| 5 | `-SyncServer` pointing at a host that does not exist: account still created, `SyncStarted` False, warning logged |
| 6 | No operation blocked by the domain's LDAP protections (Directory Service 3044-3046) |
| 7 | Teardown: the OU and every test account deleted |

It doesn't read the sync run history: `Get-ADSyncRunProfileResult` fails over WinRM (m9-04, run 3).

### Windows Update compliance (M10)

```powershell
./tests/live/Test-WindowsUpdateCompliance.ps1
```
Read only: nothing is installed, downloaded or changed. Needs WinRM (5985) to `lark-hv01` and `lark-dc01` and the
`LARKSPUR\jeff.admin` password, typed into a `Get-Credential` prompt. Takes about 2 minutes, most of it the online
scan. Writes `output/m10-live.txt` (gitignored) with GUIDs and e-mail addresses masked.

| # | Checks |
|---|---|
| 0 | Repository checks on Windows |
| 1 | Both servers, cached scan results: every fact collected; definition updates listed but not counted; every reason backed by its fact; the report agrees with a separate direct read of the hotfix date and reboot keys |
| 2 | Both servers with `-OnlineScan`: every fact collected, reasons backed by facts |
| 3 | A host that does not exist and an account that does not exist are `Unreachable` with the WinRM reason; a bad host first does not stop the next one |
| 4 | List file (comment, blank line, duplicate); CSV and JSON match the results; the pre-M10 command line (`-StaleDaysThreshold`) still works |

The probes that came before the build are in `docs/evidence/m10-00-probes.txt`. They were scratch scripts, not part
of the repository; their output is kept as evidence of what the design was based on.

## Results

| Run | Date and time (EST) | Result | Evidence |
|---|---|---|---|
| Environment check | 12-06-2026 12:07 PM | modules, DNS and ports OK | [m9-00](evidence/m9-00-environment.txt) |
| Live run 1 | 12-06-2026 12:36 PM | 16 passed, 1 failed (3.2, m9-01) | [m9-01](evidence/m9-01-live-run1.txt) |
| Diagnosis | 12-06-2026 12:39 PM | only disabled + password loses the flag | [m9-02](evidence/m9-02-diag-pwdlastset.txt) |
| Live run 2 (after the fix) | 12-06-2026 12:40 PM | 17 passed, 0 failed | [m9-03](evidence/m9-03-live-run2.txt) |
| M10 probes (read only) | 12-08-2026 09:34 AM and 09:36 AM | data sources measured; m10-01 found | [m10-00](evidence/m10-00-probes.txt) |
| M10 live run 1 | 12-08-2026 09:52 AM | 13 passed, 0 failed | [m10-01](evidence/m10-01-live-run1.txt) |
| M10 after the `lark-hv01` reboot | 12-08-2026 10:11 AM | `lark-hv01` NonCompliant -> Compliant (reboot flag cleared) | [m10-02](evidence/m10-02-after-reboot.txt) |
| M10 after Patch Tuesday, before installing | 12-09-2026 09:22 AM | both NonCompliant: December security updates pending | [m10-03](evidence/m10-03-patch-tuesday.txt) |
| M10 after installing the December updates | 12-09-2026 10:48 AM | both Compliant, build 26100.34029 | [m10-04](evidence/m10-04-after-updates.txt) |
| M11 asset forecast, original vs rebuilt | 12-10-2026 12:07 PM | checks 78 passed; the rebuild finds the 2 overdue assets and stops on 3 of 4 broken inputs, where the original wrote a report every time | [m11-01](evidence/m11-01-asset-forecast.txt) |
| `-SyncServer` live, after LDAP enforcement | 12-10-2026 05:04 PM to 05:23 PM | first run stopped before creating anything (net.pipe error); diagnosis showed only the run-history cmdlet fails over WinRM; rerun 9 passed, 0 failed | [m9-04](evidence/m9-04-syncserver-live.txt) |
| M12 Microsoft 365 scripts, original vs rebuilt (mocked) | 12-10-2026 04:38 PM | checks 110 passed; on the same synthetic data the rebuilds flag the never-used account, the stale devices and the everyone claim the originals missed; with no SharePoint connection the original wrote an empty audit, the rebuild stopped | [m12-01](evidence/m12-01-cloud-scripts.txt) |

Runs m10-02 to m10-04 used a scratch wrapper (not in the repository) that reads each server's last boot and newest OS
update directly, then runs the merged report with cached results and with `-OnlineScan`.

## Not covered

- The Microsoft 365, Intune and SharePoint scripts against a real tenant. The tenant has no Microsoft 365, Intune or
  SharePoint licenses, so m12-01 runs both versions through stand-in functions. Two things only a real tenant can
  show: how the Graph cmdlets report a refused request (the stand-ins throw), and whether the SharePoint property
  names the audit reads match what the module returns.
- `VMware-VMHealthCheck.ps1` and `AssetLifecycle_PowerQuery.pq`: no vCenter and no Excel desktop to test against.

- A genuinely inactive account. LastLogonDate cannot be set by hand and the home domain is under 90 days old;
  mocked tests only.
- Windows Update on other systems. Tested on two Windows Server 2025 servers that get updates straight from
  Microsoft. Not tested against a WSUS-managed computer, Windows 11, or a computer with a failed cumulative update
  (the unresolved-failure rule is covered by mocked tests only).
- More than one domain controller. The home domain has one DC, so replication delay between DCs was not tested.
  The new-hire script sends every read and write to the same `-Server` for this reason.
