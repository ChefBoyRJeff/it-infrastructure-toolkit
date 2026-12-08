# IT Infrastructure Toolkit

A collection of PowerShell and Power Query scripts built to automate enterprise IT
operations across identity management, endpoint compliance, virtualization, licensing,
and onboarding. These are sanitized, generalized versions of tools originally developed
to support enterprise infrastructure across a multi-site, multi-business-unit environment.

## Contents

| Script | Purpose |
|---|---|
| `AD-InactiveAccountReport.ps1` | Flags inactive Active Directory accounts for security review and cleanup. **Hardened and tested (M9)** |
| `SharePoint-BulkPermissionAudit.ps1` | Audits SharePoint Online site permissions, flags external/broad access |
| `Intune-DeviceComplianceReport.ps1` | Pulls device compliance status via Microsoft Graph |
| `AssetLifecycle_PowerQuery.pq` | Tracks IT asset age and lifecycle stage in Excel via Power Query |
| `AssetForecast-Export.ps1` | Forecasts upcoming hardware refresh needs and estimated cost by year |
| `VMware-VMHealthCheck.ps1` | Flags aging/orphaned VMware snapshots and VM resource issues |
| `M365-LicenseUsageReport.ps1` | Identifies unused or underutilized Microsoft 365 licenses |
| `NewHire-ProvisioningAutomation.ps1` | Creates a new hire's AD account with role-based groups. **Hardened and tested (M9)** |
| `WindowsUpdate-ComplianceReport.ps1` | Reports Windows Update compliance with the reason for every finding. **Hardened and tested (M10)** |
| `Get-EndpointDiagnosticSnapshot.ps1` | Collects a triage snapshot from one or more Windows endpoints. **Hardened and tested (M9)** |

Each script has its own README in the [`docs/`](docs/) folder with usage details,
parameters, and requirements.

## Hardened scripts (M9, M10)

### M9: Active Directory and endpoint scripts

Three scripts were rebuilt to a production-minded standard and tested against a real (home) Active Directory domain,
`ad.larkspur.home.arpa`, on 12-06-2026.

| Script | Main changes | Tests |
|---|---|---|
| `NewHire-ProvisioningAutomation.ps1` | Groups from a reviewed role file instead of copying the manager's; 24-character random password never shown; created disabled; pre-flight checks, `-WhatIf` and rollback; "must change password" verified after creation | 19 mocked, 6 live |
| `AD-InactiveAccountReport.ps1` | `-Server`/`-Credential`/`-SearchBase`; enabled users filtered on the DC; never-used accounts separated from new ones; 15-day minimum because LastLogonDate lags 9 to 14 days; fails instead of writing an empty report | 6 mocked, 4 live |
| `Get-EndpointDiagnosticSnapshot.ps1` | Works in PowerShell 7 (the old `Get-Service -ComputerName` does not exist there); one WinRM call per computer; structured JSON; per-section errors; unreachable computers reported with the reason | 7 mocked, 3 live |

Shared by all hardened scripts: `modules/ToolkitCommon` (JSON-lines log, module check, cryptographic password generator).
Details, design decisions and breaking changes are in each script's page under [`docs/`](docs/).

**Incident found by the live tests:** [m9-01](docs/incidents/m9-01-must-change-password-not-set.md). A disabled
account created by `New-ADUser` with `-ChangePasswordAtLogon $true` did not get "must change password at next logon".
It passed every mocked test, was diagnosed with a hypothesis that turned out to be partly wrong, and is now fixed and
verified.

### M10: Windows Update compliance

`WindowsUpdate-ComplianceReport.ps1` was rebuilt on 12-08-2026 and tested against the two Windows Server 2025 servers
in the home domain. The old version reported only the newest hotfix date, called every error "Unreachable" with no
reason, promised a pending-update count it never collected, and counted a missing date as stale.

Before writing code, two read-only probes measured what each data source returns over WinRM
([m10-00](docs/evidence/m10-00-probes.txt)). They changed the design:
- Microsoft Defender definition updates are pending almost all the time, so they are listed but not counted.
- The reboot check through the Windows Update API is denied over WinRM, even for an administrator. Incident
  [m10-01](docs/incidents/m10-01-systeminfo-access-denied.md) explains why, from Microsoft's documentation. The check
  reads the registry instead.
- `lark-hv01` has a real pending reboot, which the report now flags.

| Change | Tests |
|---|---|
| Five rules (pending updates, OS patch age, scan freshness, reboot pending, unresolved failed installs), each with a reason; statuses `Compliant`, `NonCompliant`, `Incomplete`, `Unreachable` (with the WinRM error) and `Error`; facts collected remotely, rules applied locally; `-Credential`, list file, `-OnlineScan`, CSV + JSON | 24 mocked, 13 live ([m10-01](docs/evidence/m10-01-live-run1.txt)) |

Details: [docs/WindowsUpdate-ComplianceReport.README.md](docs/WindowsUpdate-ComplianceReport.README.md).

### Architecture

```mermaid
flowchart LR
    PC["Admin PC (not domain-joined)<br/>PowerShell 7 + RSAT"]
    DC["lark-dc01<br/>domain controller"]
    HV["lark-hv01<br/>Hyper-V host"]
    GH["GitHub Actions<br/>Lint and test (mocked)"]
    PC -- "AD cmdlets, AD Web Services 9389<br/>NewHire, InactiveAccountReport" --> DC
    PC -- "WinRM 5985<br/>EndpointDiagnosticSnapshot, WindowsUpdate-ComplianceReport" --> HV
    PC -- "WinRM 5985<br/>WindowsUpdate-ComplianceReport" --> DC
    PC -. "push / pull request" .-> GH
```

### Repository structure

```
*.ps1, *.pq                        scripts (4 hardened, 6 original)
config/newhire-roles.psd1          role -> department, title, groups
modules/ToolkitCommon/             shared helpers for the hardened scripts
scripts/Invoke-ToolkitChecks.ps1   PSScriptAnalyzer + Pester; same command locally and in GitHub
tests/*.Tests.ps1                  mocked Pester tests (64)
tests/live/                        live tests against the home domain and servers (run by hand)
docs/                              per-script pages, testing.md, incidents/, evidence/
.github/workflows/checks.yml       "Lint and test" on every pull request
```

### Checks and testing

```powershell
./scripts/Invoke-ToolkitChecks.ps1      # lint + 64 mocked tests, no domain needed
./tests/live/Invoke-LiveTests.ps1       # M9 live tests: creates and deletes a temporary OU in the home domain
./tests/live/Test-WindowsUpdateCompliance.ps1   # M10 live tests: read only, lark-hv01 and lark-dc01
```
See [docs/testing.md](docs/testing.md) for what each covers and the recorded results.

### Security
- No passwords in code, logs or output. New-hire passwords come from the operating system's cryptographic random
  number generator and only exist as a SecureString.
- Access comes from `config/newhire-roles.psd1`, which changes only through a reviewed pull request.
- Reports and logs can contain names and machine details: `*.csv`, `*.log`, `output/` and snapshot files are
  gitignored. Published evidence masks GUIDs and e-mail addresses.
- Credentials are passed with `-Credential` (from `Get-Credential`) and never stored.

### Limitations
- Tested against one home domain with one domain controller; replication between DCs was not exercised.
- No live test of a genuinely inactive account (the home domain is under 90 days old) or of `-SyncServer` (no Entra
  Connect server). Both are covered by mocked tests only.
- The root cause of m9-01 is observed, not explained: why `New-ADUser` keeps the flag for enabled accounts but not
  disabled ones is undetermined. The script verifies the result instead of relying on it.
- The Windows Update report was tested on two Windows Server 2025 servers without WSUS; not on a WSUS-managed client
  or Windows 11. Why `lark-hv01` has a pending reboot after its last boot is not yet known.
- The other six scripts have not been hardened, tested or analyzed.

### Skills demonstrated
Active Directory administration from PowerShell, least-privilege onboarding design, secure secret handling,
`ShouldProcess`/`-WhatIf`, rollback design, PowerShell remoting, Pester mocking, PSScriptAnalyzer, GitHub Actions,
live testing with teardown, evidence-based incident analysis, the Windows Update Agent API, and measuring data
sources before designing a check.

## Background

These scripts reflect the kind of automation work I do day to day as an IT
Infrastructure/Service Delivery Analyst supporting enterprise environments,
reducing manual administrative work, improving visibility into asset lifecycle
and compliance posture, and supporting audit, security, and onboarding processes.

## Requirements

- PowerShell 7.2+ for the four hardened scripts; PowerShell 5.1+ for the others
- ActiveDirectory module (RSAT) for AD scripts
- Pester 5.5+ and PSScriptAnalyzer 1.22+ to run the checks
- SharePoint Online Management Shell module
- Microsoft.Graph modules (Users, DeviceManagement) for Graph-based scripts
- VMware PowerCLI for the VM health check script
- Microsoft Excel with Power Query for the asset lifecycle workbook

## Usage

Each script includes parameter documentation via comment-based help. Run
`Get-Help .\ScriptName.ps1 -Full` for details before running against a live
environment. All scripts are written generically and should be reviewed and
adjusted for your specific environment before use.

## Disclaimer

These are sanitized, generalized examples adapted from production automation
work. No organization-specific data, credentials, or identifiers are included.
