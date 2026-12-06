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
| `WindowsUpdate-ComplianceReport.ps1` | Reports patch compliance across domain-joined machines |
| `Get-EndpointDiagnosticSnapshot.ps1` | Collects a triage snapshot from one or more Windows endpoints. **Hardened and tested (M9)** |

Each script has its own README in the [`docs/`](docs/) folder with usage details,
parameters, and requirements.

## Hardened scripts (M9)

Three scripts were rebuilt to a production-minded standard and tested against a real (home) Active Directory domain,
`ad.larkspur.home.arpa`, on 12-06-2026. The other scripts are unchanged and untested.

| Script | Main changes | Tests |
|---|---|---|
| `NewHire-ProvisioningAutomation.ps1` | Groups from a reviewed role file instead of copying the manager's; 24-character random password never shown; created disabled; pre-flight checks, `-WhatIf` and rollback; "must change password" verified after creation | 19 mocked, 6 live |
| `AD-InactiveAccountReport.ps1` | `-Server`/`-Credential`/`-SearchBase`; enabled users filtered on the DC; never-used accounts separated from new ones; 15-day minimum because LastLogonDate lags 9 to 14 days; fails instead of writing an empty report | 6 mocked, 4 live |
| `Get-EndpointDiagnosticSnapshot.ps1` | Works in PowerShell 7 (the old `Get-Service -ComputerName` does not exist there); one WinRM call per computer; structured JSON; per-section errors; unreachable computers reported with the reason | 7 mocked, 3 live |

Shared by all three: `modules/ToolkitCommon` (JSON-lines log, module check, cryptographic password generator).
Details, design decisions and breaking changes are in each script's page under [`docs/`](docs/).

**Incident found by the live tests:** [m9-01](docs/incidents/m9-01-must-change-password-not-set.md). A disabled
account created by `New-ADUser` with `-ChangePasswordAtLogon $true` did not get "must change password at next logon".
It passed every mocked test, was diagnosed with a hypothesis that turned out to be partly wrong, and is now fixed and
verified.

### Architecture

```mermaid
flowchart LR
    PC["Admin PC (not domain-joined)<br/>PowerShell 7 + RSAT"]
    DC["lark-dc01<br/>domain controller"]
    HV["lark-hv01<br/>Hyper-V host"]
    GH["GitHub Actions<br/>Lint and test (mocked)"]
    PC -- "AD cmdlets, AD Web Services 9389<br/>NewHire, InactiveAccountReport" --> DC
    PC -- "WinRM 5985<br/>EndpointDiagnosticSnapshot" --> HV
    PC -. "push / pull request" .-> GH
```

### Repository structure

```
*.ps1, *.pq                        scripts (3 hardened, 7 original)
config/newhire-roles.psd1          role -> department, title, groups
modules/ToolkitCommon/             shared helpers for the hardened scripts
scripts/Invoke-ToolkitChecks.ps1   PSScriptAnalyzer + Pester; same command locally and in GitHub
tests/*.Tests.ps1                  mocked Pester tests (40)
tests/live/                        live tests against the home domain (run by hand)
docs/                              per-script pages, testing.md, incidents/, evidence/
.github/workflows/checks.yml       "Lint and test" on every pull request
```

### Checks and testing

```powershell
./scripts/Invoke-ToolkitChecks.ps1      # lint + 40 mocked tests, no domain needed
./tests/live/Invoke-LiveTests.ps1       # live tests: creates and deletes a temporary OU in the home domain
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
- The other seven scripts have not been hardened, tested or analyzed.

### Skills demonstrated
Active Directory administration from PowerShell, least-privilege onboarding design, secure secret handling,
`ShouldProcess`/`-WhatIf`, rollback design, PowerShell remoting, Pester mocking, PSScriptAnalyzer, GitHub Actions,
live testing with teardown, and evidence-based incident analysis.

## Background

These scripts reflect the kind of automation work I do day to day as an IT
Infrastructure/Service Delivery Analyst supporting enterprise environments,
reducing manual administrative work, improving visibility into asset lifecycle
and compliance posture, and supporting audit, security, and onboarding processes.

## Requirements

- PowerShell 7.2+ for the three hardened scripts; PowerShell 5.1+ for the others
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
