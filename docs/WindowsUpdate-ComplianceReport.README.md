# WindowsUpdate-ComplianceReport.ps1

Reports Windows Update compliance for one or more Windows computers, with the reason for every finding. Read only:
nothing is downloaded, installed or changed. Hardened and live-tested in M10.

## Why this exists
A quick patch-compliance pass outside a full WSUS, Intune or Azure Update Manager console: spot-checking a site, a
group of servers or a single machine before a change window, and saying exactly why a machine is not compliant.

## Usage
```powershell
.\WindowsUpdate-ComplianceReport.ps1                                    # this computer
.\WindowsUpdate-ComplianceReport.ps1 -ComputerName lark-hv01.ad.larkspur.home.arpa, lark-dc01.ad.larkspur.home.arpa -Credential (Get-Credential)
.\WindowsUpdate-ComplianceReport.ps1 -ComputerListPath .\computers.txt -OnlineScan
```
Each computer returns one object. The run writes a CSV (one row per computer) and a JSON file with the same name
holding everything, including each pending update and each unresolved failed install.

## How it decides
One WinRM call per computer collects **facts**. The **rules** run on the admin PC, so they are tested without a server.

| Rule | Source of the fact | NonCompliant when |
|---|---|---|
| Pending updates | Windows Update Agent (WUA) search: software, not installed, not hidden. Cached result of the computer's last scan by default; `-OnlineScan` asks the update service now. | 1 or more pending that are not definition updates and not optional |
| OS patch age | Newest `Get-HotFix` date | older than `-MaxPatchAgeDays` |
| Scan freshness | Automatic Updates `LastSearchSuccessDate` (UTC) | older than `-MaxScanAgeDays`, or never; not applied with `-OnlineScan` |
| Reboot pending | Registry: Component Based Servicing `RebootPending`, Windows Update `RebootRequired` | either key present |
| Failed installs | WUA install history | failed within `-FailureLookbackDays` and the same update has not installed successfully since |

| Status | Meaning |
|---|---|
| `Compliant` | every rule passed |
| `NonCompliant` | at least one rule failed; `Reasons` lists each one |
| `Incomplete` | no rule failed, but a fact could not be collected (`Errors` says which), so compliance cannot be confirmed |
| `Unreachable` | the WinRM connection failed; `Reasons` has the error (name not resolved, access denied, ...) |
| `Error` | the connection worked but the collection failed as a whole |

## Design decisions (from measurements, `docs/evidence/m10-00-probes.txt`)
| Decision | Why |
|---|---|
| Definition updates listed, not counted | Microsoft Defender definitions are released several times a day. On both servers the only pending update was one, so counting it would make every server permanently non-compliant. They are identified by WUA's own `Definition Updates` category, not by matching titles. |
| Patch age from `Get-HotFix`, not from WUA history | `Get-HotFix` lists only updates installed by Component Based Servicing, which are the operating system updates. The newest WUA history entry is almost always a Defender definition, so it would make every server look freshly patched. History categories are not reliable either: the November security update had none. |
| Failures count only if never resolved | The one failed install on `lark-hv01` (an Intel driver, `0x80240016`: another installation was in progress or a restart was pending) installed successfully in the same minute. Reporting it would be noise. |
| Reboot state from the registry | `Microsoft.Update.SystemInfo` is denied over WinRM even for an administrator: incident [m10-01](incidents/m10-01-systeminfo-access-denied.md). |
| `LastSearchSuccessDate`, not `LastInstallationSuccessDate` | On `lark-dc01` the install date was the empty value 1601-01-01 although its history shows installs. The search date is documented as UTC and was correct on both servers. |
| Cached search by default | 1.1 s per server against 3 to 8 s online in the probe, and no load on the update service. Scan freshness is a rule, so a stale cache is reported instead of trusted. |
| Facts remote, rules local | The remote code only has to work in Windows PowerShell 5.1 and collect; every rule is covered by mocked tests. |

## Output
| Field | Content |
|---|---|
| `Status`, `Reasons` | see above |
| `PendingRequired`, `PendingDefinition`, `PendingOptional` | pending update counts; only `PendingRequired` counts against compliance |
| `LastOsUpdate`, `LastOsUpdateId`, `PatchAgeDays` | newest OS update date (server's local date), one KB installed that day, age in days |
| `LastScanSuccessUtc`, `ScanAgeDays`, `ScanSource` | last successful Automatic Updates scan; `Cached (last scan)` or `Online (this run)` |
| `RebootPending`, `PendingFileRenames` | reboot rule; file renames waiting for a restart (information only) |
| `UnresolvedFailures` | failed installs with no later success |
| `Errors` | one entry per fact that could not be collected; the others still return |
| `PendingUpdates`, `FailedInstalls` | JSON and pipeline only: title, KB, categories, severity, optional flag; failed title and HRESULT |

## Parameters
| Parameter | Default | Notes |
|---|---|---|
| `-ComputerName` | this computer | one or more |
| `-ComputerListPath` | | one name per line; blank lines and `#` comments skipped; duplicates removed |
| `-Credential` | signed-in user | remote computers only; must be an administrator there (WUA requires it for remote callers) |
| `-MaxPatchAgeDays` | 35 | 1 to 365; alias `-StaleDaysThreshold` |
| `-MaxScanAgeDays` | 7 | 1 to 90 |
| `-FailureLookbackDays` | 30 | 1 to 365 |
| `-OnlineScan` | off | search the update service now |
| `-OutputPath` | `.\PatchCompliance_<yyyyMMdd_HHmm>.csv` | the folder must exist; the JSON file is written next to it |
| `-LogPath` | `<temp>\it-toolkit-logs\WindowsUpdate-ComplianceReport_<yyyyMMdd>.log` | JSON lines |

## Changes from the original version
| Before | After | Why |
|---|---|---|
| Newest `Get-HotFix` date only | Five rules with reasons | One date cannot say whether updates are pending, a restart is needed or installs are failing |
| "Pending update count" promised in the help, not implemented | Implemented, without definition and optional updates | The help described a feature that did not exist |
| Any error = `Unreachable`, no reason | `Unreachable` with the WinRM error; `Error` and `Incomplete` for collection problems | "Access denied", "name not resolved" and "WinRM off" need different fixes |
| A missing date counted as stale (`$null -lt` a date is true) | A missing fact is `Incomplete` | A missing value must never look like a real finding or a pass |
| No `-Credential` | `-Credential` | Needed from a non-domain admin PC |
| `Write-Host` summary, CSV | Objects, CSV, JSON, JSON-lines log | Can be filtered, compared and ingested |
| `-StaleDaysThreshold` | `-MaxPatchAgeDays` | Old name kept as an alias; old command lines still work (live test 4.3) |

## Tested
- 24 mocked Pester tests (`tests/WindowsUpdate-ComplianceReport.Tests.ps1`): every rule and its boundary, data that
  went through remoting serialization, unreachable versus error, list-file parsing, CSV and JSON output, and the
  collection itself on this computer with stand-in WUA objects.
- Live, 12-08-2026, 13 of 13 (`docs/evidence/m10-01-live-run1.txt`), against `lark-hv01` and `lark-dc01` from the
  non-domain admin PC: cached and online scans, a separate direct read that agrees with the report, a host that does
  not exist, an account that does not exist, a list file, and the pre-M10 command line.
- Verification runs with real changes:
  - 12-08-2026, after `lark-hv01` was rebooted: NonCompliant (reboot pending) became Compliant
    (`docs/evidence/m10-02-after-reboot.txt`).
  - 12-09-2026, the morning after Patch Tuesday: both servers NonCompliant with `KB5134635` (2026-12 security update)
    and `KB5137282` (.NET Framework) pending, `lark-hv01` also `KB890830` (Malicious Software Removal Tool); the
    Defender definition listed and not counted (`docs/evidence/m10-03-patch-tuesday.txt`).
  - 12-09-2026, after installing those updates and rebooting: both servers Compliant on build 26100.34029
    (`docs/evidence/m10-04-after-updates.txt`).

## Requirements
PowerShell 7.2 or later on the computer running the script. Targets need WinRM and an administrator credential. The
collection code also runs in Windows PowerShell 5.1, the default remoting endpoint on Windows Server.

## Limitations
- WUA history dates were observed to be UTC (they line up with boot times); Microsoft documents UTC only for the
  Automatic Updates dates.
- `LastOsUpdateId` is one of the updates installed on the newest date; several often share a day.
- With `-OnlineScan`, `LastScanSuccessUtc` still shows the last Automatic Updates scan: a search by another program
  does not update it (documented).
- Tested on two Windows Server 2025 servers without WSUS. Not tested against a WSUS-managed client or Windows 11.
