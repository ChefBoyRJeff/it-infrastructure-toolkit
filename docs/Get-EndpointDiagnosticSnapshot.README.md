# Get-EndpointDiagnosticSnapshot.ps1

Collects a triage snapshot from one or more Windows computers: uptime, disks, memory, automatic services that aren't
running, and recent System log errors. It's what I run before escalating a ticket or remoting in, because it covers
the usual causes of "the PC is slow" or "a service is down" in one result. Rebuilt and tested live against my home
servers in December 2026.

## Usage
```powershell
.\Get-EndpointDiagnosticSnapshot.ps1                                   # this computer
.\Get-EndpointDiagnosticSnapshot.ps1 -ComputerName lark-hv01.ad.larkspur.home.arpa -Credential (Get-Credential)
.\Get-EndpointDiagnosticSnapshot.ps1 -ComputerName pc1, pc2 -EventHours 72 -OutputDirectory .\output
```
Each computer returns one object and one JSON file `DiagnosticSnapshot_<computer>_<yyyyMMdd_HHmm>.json`.

## Output
| Field | Content |
|---|---|
| `Reachable` | False when the computer could not be contacted; `Errors` says why |
| `UptimeHours`, `LastBoot` | from Win32_OperatingSystem |
| `Memory` | total, free, free % |
| `Disks` | fixed disks: size, free, free % |
| `StoppedAutoServices` | start mode Auto and not running; `TriggerStart = True` marks trigger-start services, which are often stopped by design |
| `SystemErrors` | newest critical and error events in the System log, first line of the message |
| `Errors` | one entry per section that failed; the other sections still return |

## Parameters
| Parameter | Default | Notes |
|---|---|---|
| `-ComputerName` | this computer | one or more |
| `-Credential` | signed-in user | remote computers only |
| `-EventHours` | 24 | 1 to 168 |
| `-MaxEvents` | 10 | 1 to 100 |
| `-OutputDirectory` | current folder | must exist |
| `-LogPath` | `<temp>\it-toolkit-logs\Get-EndpointDiagnosticSnapshot_<yyyyMMdd>.log` | JSON lines |

## Changes from the original version (breaking)
| Before | After | Why |
|---|---|---|
| `Get-Service -ComputerName` | `Win32_Service` inside one WinRM call | `-ComputerName` was removed from `Get-Service` in PowerShell 7; the old script failed there |
| CIM + remote event log + service control (several ports) | One `Invoke-Command` (WinRM 5985) per remote computer | One port to open and troubleshoot |
| Text file from `Format-Table` | Objects + JSON | Can be filtered, compared and sent to a ticket or log system |
| Event errors silently dropped | Per-section `Errors`; "no events found" is not an error | A failure looked the same as a healthy machine |
| `-OutputPath` | `-OutputDirectory` | One file per computer |

## Tested
- 7 mocked Pester tests (`tests/Get-EndpointDiagnosticSnapshot.Tests.ps1`).
- Live, 12-06-2026 (checks 4.1 to 4.3 in `docs/evidence/m9-03-live-run2.txt`):
  - the admin PC locally, with no section errors and 3 of its 6 stopped automatic services marked trigger-start;
  - `lark-hv01` over WinRM from the non-domain PC with explicit credentials;
  - a host that does not exist, reported as unreachable with the WinRM error.

## Requirements
PowerShell 7.2 or later on the computer running the script. Remote targets need WinRM enabled. The collection
code is written to also run in Windows PowerShell 5.1, the default remoting endpoint on Windows Server.
