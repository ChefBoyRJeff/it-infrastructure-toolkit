# m10-01: Reboot check through the Windows Update API is denied over WinRM

| | |
|---|---|
| Date | 12-08-2026, 09:34 AM EST |
| Environment | Larkspur home domain; `lark-hv01` and `lark-dc01` (Windows Server 2025 Standard Evaluation 24H2, build 26100.33822, remote endpoint Windows PowerShell 5.1); admin PC not domain-joined, PowerShell 7.6.10; account `LARKSPUR\jeff.admin`, local administrator on both servers |
| Found by | Read-only probe run before the rewrite (`docs/evidence/m10-00-probes.txt`, probe 1) |
| Impact | None in use: found before any code depended on it. Building the reboot check on this object would have made every remote server report its reboot state as unknown. |
| Status | Design changed; reboot state read from the registry instead, verified by live tests 1.3 and 1.4 |

## Symptoms

Probe 1 read every candidate data source inside one WinRM session per server. All Windows Update Agent (WUA) objects
worked except one, on both servers:

```
Session            user LARKSPUR\jeff.admin, local admin True, logon via WinRM
WuaSession         created
WuaSearchOffline   ResultCode 2 in 1.1 s; 1 not installed: ...
AutoUpdateResults  LastSearchSuccessDate (UTC) 2026-12-08 08:59; ...
RebootSystemInfo   ERROR 0x80070005 Creating an instance of the COM component with CLSID {<guid>} from the IClassFactory
                   failed due to the following error: 80070005 Access is denied.
RebootRegistry     CBS RebootPending True; WU RebootRequired False
```

`Microsoft.Update.SystemInfo` (the `ISystemInformation` interface, whose `RebootRequired` property is the usual
"does this machine need a restart for updates" check) was denied, in a session that was a local administrator and
that could create the update session, run a search and read the Automatic Updates results.

## What I expected, and why it was wrong

I expected every WUA object to work, because Microsoft documents that remote callers with administrator rights can
use the WUA API. That was only half the documentation. The prediction was wrong.

## Root cause

Microsoft Learn, [Using WUA From a Remote Computer](https://learn.microsoft.com/windows/win32/wua_sdk/using-wua-from-a-remote-computer),
lists the interfaces that are available to remote users and applications. `IUpdateSession`, `IUpdateSearcher`,
`IAutomaticUpdates` and the history interfaces are on the list; `ISystemInformation` is not. The
[security page](https://learn.microsoft.com/windows/win32/wua_sdk/secured-methods-and-properties-in-the-wua-api)
lists `ISystemInformation` as available to local Administrators, Users and Power Users.

| | |
|---|---|
| Confirmed | The call is denied over WinRM on both servers, while the interfaces on the remote list work in the same session. |
| Documented | `ISystemInformation` is not in Microsoft's list of interfaces available to remote callers. |
| Inferred, not tested | That WUA treats a WinRM (network logon) session as a remote caller, and that the same call works in a local console session on the server. |

## Remediation

The reboot check reads the two registry keys that Windows sets when an update needs a restart:

- `HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending`
- `HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired`

Either key makes the server NonCompliant with the reason `reboot pending (<which key>)`. `PendingFileRenameOperations`
is counted for information only: many programs leave entries there without an update needing a restart.

## Verification

Live run 1 (`docs/evidence/m10-01-live-run1.txt`):
- 1.3: every reason is backed by its fact. `lark-hv01` reports `reboot pending (Component Based Servicing)` and
  `lark-dc01` reports none.
- 1.4: the report agrees with a separate, direct `Test-Path` of both keys on both servers.

## Prevention

- Probe the real data sources before designing a check. The probe took about 10 seconds per server and changed the
  design before any code was written.
- Each fact is collected in its own `try`. A denied call becomes one entry in `Errors`, and the server is reported as
  `Incomplete` instead of `Compliant`. A missing fact is never treated as a passing check.

## Open question (separate from this incident)

`lark-hv01` last booted 12-01-2026 10:57 AM (server time), after its November updates, yet the Component Based
Servicing flag was set and 62 file renames were pending.

**Update 12-08-2026:** the host was rebooted at 10:08 AM. The rerun at 10:11 AM
([m10-02](../evidence/m10-02-after-reboot.txt)) showed the flag cleared, 0 pending file renames, and `lark-hv01`
Compliant. What set the flag after the 12-01 boot was **not determined**: the reboot cleared it before its source was
captured. Next time, before rebooting, record which packages Component Based Servicing has staged (for example
`Get-WindowsPackage -Online | Where-Object PackageState -ne Installed`) and the matching entries in
`C:\Windows\Logs\CBS\CBS.log`.
