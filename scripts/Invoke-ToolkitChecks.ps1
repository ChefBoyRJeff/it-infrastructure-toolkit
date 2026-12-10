<#
.SYNOPSIS
Runs the repository checks: PSScriptAnalyzer on the hardened scripts and the Pester tests.

.DESCRIPTION
The same script runs in the GitHub "checks" workflow and on the admin PC, so both give the same answer.
  1. PSScriptAnalyzer with PSScriptAnalyzerSettings.psd1 on the hardened files listed below: any error or warning
     fails. The other scripts in this repository have not been hardened yet and are not analyzed.
  2. Pester on tests/: Active Directory, CIM, event log, hotfix, Windows Update, remoting, Microsoft Graph and
     SharePoint Online calls are all mocked (no domain, no tenant, no network);
     any failed test fails.
Exits 1 if anything failed. Needs Pester 5.5 or later and PSScriptAnalyzer 1.22 or later.

.EXAMPLE
./scripts/Invoke-ToolkitChecks.ps1
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$failed = [Collections.Generic.List[string]]::new()

$hardened = @(
    'AD-InactiveAccountReport.ps1'
    'AssetForecast-Export.ps1'
    'Get-EndpointDiagnosticSnapshot.ps1'
    'Intune-DeviceComplianceReport.ps1'
    'M365-LicenseUsageReport.ps1'
    'NewHire-ProvisioningAutomation.ps1'
    'SharePoint-BulkPermissionAudit.ps1'
    'WindowsUpdate-ComplianceReport.ps1'
    'modules/ToolkitCommon/ToolkitCommon.psm1'
    'scripts/Invoke-ToolkitChecks.ps1'
)

# 1. PSScriptAnalyzer
Import-Module PSScriptAnalyzer -MinimumVersion 1.22.0
"PSScriptAnalyzer $((Get-Module PSScriptAnalyzer).Version)"
$settings = Join-Path $repo 'PSScriptAnalyzerSettings.psd1'
$diag = foreach ($f in $hardened) {
    Invoke-ScriptAnalyzer -Path (Join-Path $repo $f) -Settings $settings
}
if ($diag) {
    $diag | ForEach-Object { '  {0}:{1} {2} {3}: {4}' -f (Split-Path $_.ScriptPath -Leaf), $_.Line, $_.Severity, $_.RuleName, $_.Message }
    $failed.Add("PSScriptAnalyzer: $(@($diag).Count) issue(s)")
} else {
    "  no errors or warnings in $($hardened.Count) file(s)"
}

# 2. Pester
Import-Module Pester -MinimumVersion 5.5.0
"Pester $((Get-Module Pester).Version)"
$config = New-PesterConfiguration
$config.Run.Path = Join-Path $repo 'tests'
$config.Run.PassThru = $true
$config.Output.Verbosity = 'Detailed'
$result = Invoke-Pester -Configuration $config
if ($result.Result -ne 'Passed') { $failed.Add("Pester: $($result.FailedCount) failed, $($result.PassedCount) passed") }
# The tests replace the AD, CIM, event log and hotfix commands with global stand-in functions (tests/StandIns.ps1) and must
# remove them; a leftover would shadow the real command for everything that runs afterwards in this session.
$standIns = 'Get-ADUser', 'Get-ADGroup', 'Get-ADObject', 'Get-ADOrganizationalUnit', 'New-ADUser', 'Set-ADUser', 'Add-ADGroupMember', 'Remove-ADUser', 'Get-CimInstance', 'Get-WinEvent', 'Get-HotFix', 'New-Object',
    'Get-MgContext', 'Connect-MgGraph', 'Get-MgUser', 'Get-MgSubscribedSku', 'Get-MgDeviceManagementManagedDevice', 'Connect-SPOService', 'Get-SPOUser', 'Get-SPOSiteGroup'
$leaked = @(Get-Command -CommandType Function -Name $standIns -ErrorAction SilentlyContinue | Where-Object Definition -Like '*stand-in*')
if ($leaked) { $failed.Add("tests left stand-in function(s) behind: $(($leaked.Name) -join ', ')") }

if ($failed.Count) {
    "CHECKS FAILED: $($failed -join '; ')"
    exit 1
}
'ALL CHECKS PASSED'
