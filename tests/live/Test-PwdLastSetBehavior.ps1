# Live test, not a Pester test: it changes a real (home) domain. Run by hand from the repository; see docs/testing.md.
<#
M9 diagnosis for live test 3.2: New-ADUser -ChangePasswordAtLogon $true left pwdLastSet at a timestamp instead of 0.
Read-mostly: creates a temporary OU=Toolkit-Diag with 4 test users made with the plain AD cmdlets (not the toolkit
script), reads pwdLastSet for each, then deletes the OU. $0. Writes output\m9-diag-pwd.txt (gitignored).

  A  New-ADUser, password + ChangePasswordAtLogon $true, disabled    (what the toolkit script does)
  B  same, enabled
  C  New-ADUser, NO password + ChangePasswordAtLogon $true, disabled  (isolates the password set)
  D  user A, then Set-ADUser -ChangePasswordAtLogon $true            (the proposed fix)
Hypothesis: New-ADUser writes pwdLastSet = 0 and then sets the password as a separate step, which stamps pwdLastSet
with the current time. If so: A and B are not 0, C is 0, D is 0.
Result 12-06-2026 (docs/evidence/m9-02-diag-pwdlastset.txt): A not 0, B 0, C 0, D 0. Case B disproved the hypothesis:
only a DISABLED account created with a password loses the flag. See docs/incidents/m9-01-must-change-password-not-set.md.
#>
$ErrorActionPreference = 'Stop'
$tk = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$report = Join-Path $tk 'output\m9-diag-pwd.txt'   # output/ is gitignored
New-Item -ItemType Directory -Path (Split-Path $report) -Force | Out-Null
$dc = 'lark-dc01.ad.larkspur.home.arpa'
$domainDn = 'DC=ad,DC=larkspur,DC=home,DC=arpa'
$ou = "OU=Toolkit-Diag,$domainDn"
function Say([string]$s) { Add-Content -LiteralPath $report -Value $s; $s | Out-Host }

Set-Content -LiteralPath $report -Value "=== M9 pwdLastSet diagnosis, $(Get-Date -Format 'MM-dd-yyyy hh:mm:ss tt') EST ==="
$cred = Get-Credential -UserName 'LARKSPUR\jeff.admin' -Message 'M9 diagnosis: Larkspur home domain admin'
$ad = @{ Server = $dc; Credential = $cred }
$env:ADPS_LoadDefaultDrive = 0
Import-Module ActiveDirectory -WarningAction SilentlyContinue
Import-Module (Join-Path $tk 'modules\ToolkitCommon\ToolkitCommon.psd1') -Force
$dcInfo = Get-ADDomainController @ad -Identity $dc
Say "DC $($dcInfo.HostName), OS $($dcInfo.OperatingSystem) $($dcInfo.OperatingSystemVersion); AD module $((Get-Module ActiveDirectory).Version) on PowerShell $($PSVersionTable.PSVersion)"

function Show([string]$Case, [string]$Sam, [string]$Expect) {
    $u = Get-ADUser @ad -Identity $Sam -Properties pwdLastSet, whenCreated, Enabled, PasswordExpired
    $when = if ($u.pwdLastSet -gt 0) { [DateTime]::FromFileTimeUtc($u.pwdLastSet).ToLocalTime().ToString('hh:mm:ss tt') } else { '-' }
    Say ("  {0}  pwdLastSet={1,-20} ({2}) created {3} enabled={4} PasswordExpired={5}  expected by hypothesis: {6}" -f $Case, $u.pwdLastSet, $when, $u.whenCreated.ToString('hh:mm:ss tt'), $u.Enabled, $u.PasswordExpired, $Expect)
}

try {
    if (Get-ADOrganizationalUnit @ad -LDAPFilter '(ou=Toolkit-Diag)' -SearchBase $domainDn -SearchScope OneLevel) {
        Remove-ADOrganizationalUnit @ad -Identity $ou -Recursive -Confirm:$false
    }
    New-ADOrganizationalUnit @ad -Name 'Toolkit-Diag' -Path $domainDn -ProtectedFromAccidentalDeletion $false
    $common = @{ Path = $ou; ChangePasswordAtLogon = $true }
    New-ADUser @ad @common -Name 'Diag A' -SamAccountName 'diag.a' -AccountPassword (New-ToolkitPassword) -Enabled $false
    New-ADUser @ad @common -Name 'Diag B' -SamAccountName 'diag.b' -AccountPassword (New-ToolkitPassword) -Enabled $true
    New-ADUser @ad @common -Name 'Diag C' -SamAccountName 'diag.c' -Enabled $false
    Say ''
    Say 'Right after New-ADUser:'
    Show 'A' 'diag.a' 'not 0'
    Show 'B' 'diag.b' 'not 0'
    Show 'C' 'diag.c' '0'
    Set-ADUser @ad -Identity 'diag.a' -ChangePasswordAtLogon $true
    Say ''
    Say 'After Set-ADUser -ChangePasswordAtLogon $true on A:'
    Show 'D' 'diag.a' '0'
} catch {
    Say "UNEXPECTED ERROR at line $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message)"
} finally {
    if (Get-ADOrganizationalUnit @ad -LDAPFilter '(ou=Toolkit-Diag)' -SearchBase $domainDn -SearchScope OneLevel) {
        Remove-ADOrganizationalUnit @ad -Identity $ou -Recursive -Confirm:$false
    }
    $left = Get-ADOrganizationalUnit @ad -LDAPFilter '(ou=Toolkit-Diag)' -SearchBase $domainDn -SearchScope OneLevel
    Say ''
    Say "Teardown: OU=Toolkit-Diag present afterwards: $($null -ne $left)"
    Say 'DONE m9-diag-pwd'
}
