# Live test, not a Pester test: it changes a real (home) domain. Run by hand from the repository; see docs/testing.md.
<#
M9 live tests for the 3 hardened toolkit scripts, run from the admin PC against the Larkspur home domain. $0.

  0. Checks on this PC (PSScriptAnalyzer + Pester), then one credential prompt and a domain read.
  1. Setup: temporary OU=Toolkit-Test with 2 groups, a disabled manager and an enabled idle user.
  2. AD-InactiveAccountReport: test OU, whole domain (read only), threshold under 15, unreachable DC.
  3. NewHire-ProvisioningAutomation: -WhatIf, real create, duplicate, missing group, rollback.
  4. Get-EndpointDiagnosticSnapshot: this PC, lark-hv01 over WinRM, a host that does not exist.
  5. Teardown: deletes the whole test OU (always runs, even after a failure) and checks it is gone.

Writes output\m9-live.txt (GUIDs and e-mail addresses masked). Script output goes to output\m9-out\ (gitignored).
Passwords: the only prompt is Get-Credential for LARKSPUR\jeff.admin. Test accounts get random passwords nobody sees.
#>
$ErrorActionPreference = 'Stop'
$tk = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$scratch = Join-Path $tk 'output'   # gitignored
$outDir = Join-Path $scratch 'm9-out'
$report = Join-Path $scratch 'm9-live.txt'
$dc = 'lark-dc01.ad.larkspur.home.arpa'
$domainDn = 'DC=ad,DC=larkspur,DC=home,DC=arpa'
$ou = "OU=Toolkit-Test,$domainDn"
$results = [Collections.Generic.List[object]]::new()

function Mask([string]$s) {
    $s -replace '\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b', '<guid>' `
        -replace '\b[0-9a-fA-F]{32}\b', '<id>' -replace '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '<email>'
}
function Say([string]$s) { $m = Mask $s; Add-Content -LiteralPath $report -Value $m; $m | Out-Host }
function Record([string]$Id, [string]$Test, [bool]$Pass, [string]$Detail) {
    $results.Add([pscustomobject]@{ Id = $Id; Test = $Test; Result = $(if ($Pass) { 'PASS' } else { 'FAIL' }); Detail = $Detail })
    Say ("  {0} {1}: {2} - {3}" -f $(if ($Pass) { 'PASS' } else { 'FAIL' }), $Id, $Test, $Detail)
}
# Runs a script block that is expected to throw; returns the message, or $null if it did not throw.
function Get-ThrownMessage([scriptblock]$Block) {
    try { & $Block | Out-Null; $null } catch { $_.Exception.Message }
}

New-Item -ItemType Directory -Path $outDir -Force | Out-Null
Set-Content -LiteralPath $report -Value "=== M9 live tests, $(Get-Date -Format 'MM-dd-yyyy hh:mm:ss tt') EST ==="
Say "PC $env:COMPUTERNAME, PowerShell $($PSVersionTable.PSVersion), toolkit $((git -C $tk rev-parse --short HEAD)) + working tree changes"

# --- 0. Checks on this PC ---
Say ''
Say '--- 0. Checks on this PC (same script as GitHub) ---'
$checks = & pwsh -NoProfile -File (Join-Path $tk 'scripts\Invoke-ToolkitChecks.ps1') 2>&1 | Out-String
$checkExit = $LASTEXITCODE
($checks -split "`r?`n" | Where-Object { $_ -match 'PSScriptAnalyzer|no errors|Tests Passed|CHECKS|ALL CHECKS|\[-\]' }) | ForEach-Object { Say "  $($_ -replace '\x1b\[[0-9;]*m', '')" }
Record '0.1' 'Invoke-ToolkitChecks on Windows' ($checkExit -eq 0) "exit code $checkExit"
if ($checkExit -ne 0) { Say 'STOPPED: checks failed on this PC; nothing was changed in AD.'; return }

Say ''
Say 'Credential prompt: enter LARKSPUR\jeff.admin and the password from your password manager.'
$cred = Get-Credential -UserName 'LARKSPUR\jeff.admin' -Message 'M9 live tests: Larkspur home domain admin'
$ad = @{ Server = $dc; Credential = $cred }
# Skip the AD: drive, which tries to find a domain controller for this (non-domain) PC and warns when it cannot.
$env:ADPS_LoadDefaultDrive = 0
Import-Module ActiveDirectory -WarningAction SilentlyContinue
Import-Module (Join-Path $tk 'modules\ToolkitCommon\ToolkitCommon.psd1') -Force
$domain = Get-ADDomain @ad
Record '0.2' 'Read the domain over AD Web Services from a non-domain PC' ($domain.DNSRoot -eq 'ad.larkspur.home.arpa') "DNSRoot $($domain.DNSRoot), DC $dc"

try {
    # --- 1. Setup ---
    Say ''
    Say '--- 1. Setup: temporary test OU ---'
    if (Get-ADOrganizationalUnit @ad -LDAPFilter '(ou=Toolkit-Test)' -SearchBase $domainDn -SearchScope OneLevel) {
        Say "  $ou is left over from an earlier run: deleting it first"
        Remove-ADOrganizationalUnit @ad -Identity $ou -Recursive -Confirm:$false
    }
    New-ADOrganizationalUnit @ad -Name 'Toolkit-Test' -Path $domainDn -ProtectedFromAccidentalDeletion $false
    foreach ($g in 'GG-Toolkit-AllStaff', 'GG-Toolkit-Dispatch') {
        New-ADGroup @ad -Name $g -SamAccountName $g -GroupScope Global -GroupCategory Security -Path $ou
    }
    New-ADUser @ad -Name 'Toolkit Manager' -SamAccountName 'toolkit.manager' -UserPrincipalName 'toolkit.manager@ad.larkspur.home.arpa' `
        -Path $ou -AccountPassword (New-ToolkitPassword) -Enabled $false
    New-ADUser @ad -Name 'Toolkit Idle' -SamAccountName 'toolkit.idle' -UserPrincipalName 'toolkit.idle@ad.larkspur.home.arpa' `
        -Path $ou -AccountPassword (New-ToolkitPassword) -Enabled $true
    $made = @(Get-ADObject @ad -SearchBase $ou -LDAPFilter '(|(objectClass=user)(objectClass=group))')
    Record '1.1' 'Create test OU, 2 groups, disabled manager, enabled idle user' ($made.Count -eq 4) "$($made.Count) objects in $ou"

    # --- 2. AD-InactiveAccountReport ---
    Say ''
    Say '--- 2. AD-InactiveAccountReport ---'
    $inactive = Join-Path $tk 'AD-InactiveAccountReport.ps1'
    $csv1 = Join-Path $outDir 'inactive-testou.csv'
    $log2 = Join-Path $outDir 'inactive.log'
    Remove-Item $csv1, $log2 -ErrorAction SilentlyContinue
    $r = @(& $inactive @ad -SearchBase $ou -DaysInactive 90 -OutputPath $csv1 -LogPath $log2 -InformationAction SilentlyContinue)
    $line = (Get-Content $log2 | ConvertFrom-Json | Where-Object message -Like 'Scanned*' | Select-Object -Last 1).message
    Record '2.1' 'Test OU: new idle user is not reported, disabled manager is skipped' (($r.Count -eq 0) -and ($line -like 'Scanned 1 enabled user(s): 0 inactive, 0 never logged on, 1 created after*') -and -not (Test-Path $csv1)) $line

    $csv2 = Join-Path $outDir 'inactive-domain.csv'
    Remove-Item $csv2 -ErrorAction SilentlyContinue
    $r = @(& $inactive @ad -DaysInactive 90 -OutputPath $csv2 -LogPath $log2 -InformationAction SilentlyContinue)
    $line = (Get-Content $log2 | ConvertFrom-Json | Where-Object message -Like 'Scanned*' | Select-Object -Last 1).message
    Record '2.2' 'Whole domain, read only' ($line -like 'Scanned *') $line
    foreach ($row in $r) { Say ("    {0,-14} {1,-20} last logon {2}" -f $row.Status, $row.SamAccountName, $(if ($row.LastLogonDate) { $row.LastLogonDate.ToString('MM-dd-yyyy') } else { 'never' })) }

    $msg = Get-ThrownMessage { & $inactive @ad -DaysInactive 10 -OutputPath $csv2 -LogPath $log2 }
    Record '2.3' 'Threshold of 10 days rejected (LastLogonDate lags 9-14 days)' ($msg -like '*10*') "$msg"

    $csv3 = Join-Path $outDir 'inactive-baddc.csv'
    $msg = Get-ThrownMessage { & $inactive -Server 'lark-dc99.ad.larkspur.home.arpa' -Credential $cred -OutputPath $csv3 -LogPath $log2 -InformationAction SilentlyContinue }
    Record '2.4' 'Unreachable DC fails loudly, no empty report' (($msg -like 'AD query failed, no report written*') -and -not (Test-Path $csv3)) "$msg"

    # --- 3. NewHire-ProvisioningAutomation ---
    Say ''
    Say '--- 3. NewHire-ProvisioningAutomation ---'
    $newhire = Join-Path $tk 'NewHire-ProvisioningAutomation.ps1'
    $log3 = Join-Path $outDir 'newhire.log'
    Remove-Item $log3 -ErrorAction SilentlyContinue
    $hire = @{ FirstName = 'Ana'; LastName = 'Reyes'; Role = 'Dispatcher'; Manager = 'toolkit.manager'; LogPath = $log3; InformationAction = 'SilentlyContinue' }

    & $newhire @ad @hire -WhatIf | Out-Null
    $exists = Get-ADUser @ad -LDAPFilter '(sAMAccountName=ana.reyes)'
    Record '3.1' '-WhatIf runs the pre-flight and creates nothing' ($null -eq $exists) "ana.reyes exists after -WhatIf: $($null -ne $exists)"

    $r = & $newhire @ad @hire
    $u = Get-ADUser @ad -Identity 'ana.reyes' -Properties MemberOf, Manager, Department, Title, pwdLastSet, Enabled
    $groupNames = @($u.MemberOf | ForEach-Object { ($_ -split ',')[0] -replace '^CN=' }) | Sort-Object
    $ok = (-not $u.Enabled) -and ($u.pwdLastSet -eq 0) -and ($u.Manager -like 'CN=Toolkit Manager,*') -and
        ($u.Department -eq 'Operations') -and (($groupNames -join ',') -eq 'GG-Toolkit-AllStaff,GG-Toolkit-Dispatch') -and ($r.PasswordShown -eq $false)
    Record '3.2' 'Create: disabled, must change password, manager, role groups only' $ok `
        "enabled=$($u.Enabled) pwdLastSet=$($u.pwdLastSet) dept=$($u.Department) manager=$(($u.Manager -split ',')[0]) groups=$($groupNames -join ',')"
    $pwLeak = Select-String -Path $log3 -Pattern 'AccountPassword|SecureString' -Quiet
    Record '3.3' 'Password not in the log' (-not $pwLeak) "log lines: $(@(Get-Content $log3).Count)"

    $msg = Get-ThrownMessage { & $newhire @ad @hire }
    $count = @(Get-ADUser @ad -SearchBase $ou -LDAPFilter '(sAMAccountName=ana.reyes*)').Count
    Record '3.4' 'Duplicate stopped by pre-flight' (($msg -like "*nothing was created*already exists*") -and $count -eq 1) "$msg | ana.reyes* accounts: $count"

    $badCfg = Join-Path $outDir 'roles-missing-group.psd1'
    Set-Content -LiteralPath $badCfg -Value @"
@{ UpnSuffix = 'ad.larkspur.home.arpa'; UserOU = '$ou'
   Roles = @{ Dispatcher = @{ Department = 'Operations'; Title = 'Dispatcher'; Groups = @('GG-Toolkit-AllStaff', 'GG-Toolkit-DoesNotExist') } } }
"@
    $msg = Get-ThrownMessage { & $newhire @ad @hire -FirstName 'Ben' -LastName 'Ortiz' -RoleConfigPath $badCfg }
    $ben = Get-ADUser @ad -LDAPFilter '(sAMAccountName=ben.ortiz)'
    Record '3.5' 'Missing group stopped by pre-flight, nothing created' (($msg -like "*group 'GG-Toolkit-DoesNotExist' not found*") -and $null -eq $ben) "$msg"

    # Rollback: 'Domain Users' exists (pre-flight passes) but a new user is already in it as its primary group.
    # Hypothesis: Add-ADGroupMember throws "already a member", which must trigger the rollback.
    $rbCfg = Join-Path $outDir 'roles-rollback.psd1'
    Set-Content -LiteralPath $rbCfg -Value @"
@{ UpnSuffix = 'ad.larkspur.home.arpa'; UserOU = '$ou'
   Roles = @{ Dispatcher = @{ Department = 'Operations'; Title = 'Dispatcher'; Groups = @('GG-Toolkit-AllStaff', 'Domain Users') } } }
"@
    $msg = Get-ThrownMessage { & $newhire @ad @hire -FirstName 'Cara' -LastName 'Lin' -RoleConfigPath $rbCfg -WarningAction SilentlyContinue }
    $cara = Get-ADUser @ad -LDAPFilter '(sAMAccountName=cara.lin)'
    $members = @(Get-ADGroupMember @ad -Identity 'GG-Toolkit-AllStaff' | ForEach-Object SamAccountName)
    Record '3.6' 'Group add fails after create: account rolled back' (($msg -like '*account rolled back*') -and $null -eq $cara -and $members -notcontains 'cara.lin') `
        "$msg | cara.lin exists: $($null -ne $cara) | AllStaff members: $($members -join ',')"

    # --- 4. Get-EndpointDiagnosticSnapshot ---
    Say ''
    Say '--- 4. Get-EndpointDiagnosticSnapshot ---'
    $snapScript = Join-Path $tk 'Get-EndpointDiagnosticSnapshot.ps1'
    $log4 = Join-Path $outDir 'snapshot.log'
    $s = & $snapScript -OutputDirectory $outDir -LogPath $log4 -InformationAction SilentlyContinue -WarningAction SilentlyContinue
    Record '4.1' "This PC ($env:COMPUTERNAME), local" ($s.Reachable -and @($s.Errors).Count -eq 0 -and @($s.Disks).Count -ge 1) `
        "uptime $($s.UptimeHours) h, memory free $($s.Memory.FreePercent)%, disks $(@($s.Disks).Count), stopped auto services $(@($s.StoppedAutoServices).Count) (trigger-start $(@($s.StoppedAutoServices | Where-Object TriggerStart).Count)), system errors $(@($s.SystemErrors).Count), section errors $(@($s.Errors).Count)"

    $s = & $snapScript -ComputerName 'lark-hv01.ad.larkspur.home.arpa' -Credential $cred -OutputDirectory $outDir -LogPath $log4 -InformationAction SilentlyContinue -WarningAction SilentlyContinue
    Record '4.2' 'lark-hv01 over WinRM from a non-domain PC' ($s.Reachable -and @($s.Errors).Count -eq 0) `
        "reachable $($s.Reachable), errors: $((@($s.Errors) -join ' | '))"
    if ($s.Reachable) { Say "    remote name $($s.ComputerName), uptime $($s.UptimeHours) h, disks $(@($s.Disks).Count), stopped auto services $(@($s.StoppedAutoServices).Count), system errors $(@($s.SystemErrors).Count)" }

    $s = & $snapScript -ComputerName 'lark-nohost.ad.larkspur.home.arpa' -Credential $cred -OutputDirectory $outDir -LogPath $log4 -InformationAction SilentlyContinue -WarningAction SilentlyContinue
    Record '4.3' 'Host that does not exist: reported, not skipped' ((-not $s.Reachable) -and @($s.Errors).Count -eq 1) "$(@($s.Errors)[0])"
} catch {
    Say "UNEXPECTED ERROR at line $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message)"
    Record 'X' 'Script error' $false $_.Exception.Message
} finally {
    # --- 5. Teardown ---
    Say ''
    Say '--- 5. Teardown ---'
    try {
        if (Get-ADOrganizationalUnit @ad -LDAPFilter '(ou=Toolkit-Test)' -SearchBase $domainDn -SearchScope OneLevel) {
            Remove-ADOrganizationalUnit @ad -Identity $ou -Recursive -Confirm:$false
        }
        $left = Get-ADOrganizationalUnit @ad -LDAPFilter '(ou=Toolkit-Test)' -SearchBase $domainDn -SearchScope OneLevel
        $strays = @(Get-ADUser @ad -LDAPFilter '(|(sAMAccountName=ana.reyes)(sAMAccountName=ben.ortiz)(sAMAccountName=cara.lin)(sAMAccountName=toolkit.*))')
        Record '5.1' 'Test OU and every test account deleted' (($null -eq $left) -and $strays.Count -eq 0) "OU present: $($null -ne $left), test accounts left: $($strays.Count)"
    } catch {
        Record '5.1' 'Teardown' $false "TEARDOWN FAILED, delete $ou by hand: $($_.Exception.Message)"
    }
    Say ''
    $fail = @($results | Where-Object Result -EQ 'FAIL')
    Say "SUMMARY: $(@($results).Count - $fail.Count) passed, $($fail.Count) failed"
    Say 'DONE m9-live'
}
