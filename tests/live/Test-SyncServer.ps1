# Live test, not a Pester test: it changes a real (home) domain. Run by hand from the repository; see docs/testing.md.
<#
Live test of NewHire-ProvisioningAutomation.ps1 -SyncServer against lark-sync01 (Entra Connect Sync). $0.
First passed 12-10-2026 at 05:23 PM, with the home domain's LDAP protections enforced (docs/evidence/m9-04-syncserver-live.txt).

  1. Read only, lark-sync01 over WinRM: scheduler, staging mode, whether a sync is running (waits up to 3 minutes).
     Get-ADSyncRunProfileResult is not used: it fails over WinRM ("The pipe name could not be obtained for
     net.pipe://localhost/ADSyncManagement") while the scheduler, run status and connector cmdlets work (m9-04).
  2. Temporary OU=Toolkit-Test (2 groups, a disabled manager) at the domain root, outside the synced OU, so nothing
     from this test reaches Entra ID.
  3. New hire Ana Reyes with -SyncServer: SyncStarted must be True and the log must say so.
  4. Watches lark-sync01 every 3 seconds: a connector must be seen running and the engine must go idle again; then
     lists the sync engine's Application log events since the start: none may be an error.
  5. Ben Ortiz with -SyncServer pointing at a host that does not exist: the account is still created, SyncStarted is
     False and the log has the warning.
  6. Directory Service events 3044-3046 (blocked by LDAP enforcement) since the start: must be 0.
  7. Teardown, always: deletes the OU and every test account and checks nothing is left.

Writes output\syncserver-live.txt (gitignored), with GUIDs, e-mail addresses and the tenant name masked.
Passwords: the only prompt is Get-Credential for LARKSPUR\jeff.admin.
#>
& {
    $tk = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $out = Join-Path $tk 'output\syncserver-live.txt'   # gitignored
    New-Item -ItemType Directory -Path (Split-Path $out -Parent) -Force | Out-Null
    $dc = 'lark-dc01.ad.larkspur.home.arpa'
    $syncHost = 'lark-sync01.ad.larkspur.home.arpa'
    $domainDn = 'DC=ad,DC=larkspur,DC=home,DC=arpa'
    $ou = "OU=Toolkit-Test,$domainDn"
    $guidPattern = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
    $results = [Collections.Generic.List[object]]::new()
    function Say([string]$m) {
        $m = ((($m -replace $guidPattern, '<guid>') -replace '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '<email>') -replace '[A-Za-z0-9-]+\.onmicrosoft\.com', '<tenant>.onmicrosoft.com') -replace "`e\[[0-9;]*m", ''
        $m | Out-Host; Add-Content -Path $out -Value $m
    }
    function Record([string]$Id, [string]$Test, [bool]$Pass, [string]$Detail) {
        $results.Add([pscustomobject]@{ Id = $Id; Pass = $Pass })
        Say ("  {0} {1}: {2} - {3}" -f $(if ($Pass) { 'PASS' } else { 'FAIL' }), $Id, $Test, $Detail)
    }
    function T($d) { if (-not $d) { '(none)' } else { ([datetime]$d).ToString('MM-dd-yyyy hh:mm:ss tt') } }
    # Read-only look at lark-sync01. Runs in Windows PowerShell 5.1 there (the default WinRM endpoint), where ADSync loads.
    $syncState = {
        Import-Module ADSync -ErrorAction Stop
        $s = Get-ADSyncScheduler
        $running = @(Get-ADSyncConnectorRunStatus)
        [pscustomobject]@{
            SyncCycleEnabled   = $s.SyncCycleEnabled
            StagingModeEnabled = $s.StagingModeEnabled
            NextUtc            = $s.NextSyncCycleStartTimeInUTC
            Running            = @($running | ForEach-Object { "$($_.ConnectorName) $($_.RunState)".Trim() } | ForEach-Object { if ($_) { $_ } else { '(a connector)' } }) -join '; '
        }
    }
    # Sync engine events in lark-sync01's Application log since a time (its own clock), oldest first.
    $syncEvents = {
        param($since)
        try {
            @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = $since } -ErrorAction Stop |
                    Where-Object { $_.ProviderName -match 'ADSync|Directory Synchronization' } | Sort-Object TimeCreated |
                    Select-Object TimeCreated, ProviderName, Id, LevelDisplayName, @{ n = 'Text'; e = { (($_.Message -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -First 1) } })
        } catch { if ($_.Exception.Message -notmatch 'No events were found') { throw }; @() }
    }

    Set-Content -Path $out -Value "=== -SyncServer live test on lark-sync01, $(Get-Date -Format 'MM-dd-yyyy hh:mm:ss tt') EST ==="
    $started = Get-Date
    $setupDone = $false
    try {
        $env:ADPS_LoadDefaultDrive = 0
        Import-Module ActiveDirectory -WarningAction SilentlyContinue -ErrorAction Stop
        Import-Module (Join-Path $tk 'modules\ToolkitCommon\ToolkitCommon.psd1') -Force
        $cred = Get-Credential -UserName 'LARKSPUR\jeff.admin' -Message 'sync-test: -SyncServer live test'
        if (-not $cred) { throw 'no credential entered; nothing was created' }
        $ad = @{ Server = $dc; Credential = $cred }
        $remote = @{ ComputerName = $syncHost; Credential = $cred; ErrorAction = 'Stop' }

        Say ''
        Say '--- 1. lark-sync01 before (read only) ---'
        $st = Invoke-Command @remote -ScriptBlock $syncState
        Say "  scheduler enabled $($st.SyncCycleEnabled), staging mode $($st.StagingModeEnabled), next scheduled cycle $(T $st.NextUtc) UTC"
        $wait = 0
        while ($st.Running -and $wait -lt 180) {
            Say "  a sync is running ($($st.Running)); waiting 15 s"
            Start-Sleep -Seconds 15; $wait += 15
            $st = Invoke-Command @remote -ScriptBlock $syncState
        }
        Record '1.1' 'lark-sync01 reachable over WinRM, ADSync loads, no sync running' (-not $st.Running) "running: $(if ($st.Running) { $st.Running } else { 'nothing' })"
        if ($st.Running) { Say 'STOPPED: a sync is still running after 3 minutes; nothing was created'; return }
        Record '1.2' 'lark-sync01 is not in staging mode (a staging server does not export)' (-not $st.StagingModeEnabled) "StagingModeEnabled $($st.StagingModeEnabled)"
        if ($st.StagingModeEnabled) { Say 'STOPPED: lark-sync01 is in staging mode; nothing was created'; return }

        Say ''
        Say '--- 2. Setup: temporary OU outside the synced OU ---'
        if (Get-ADOrganizationalUnit @ad -LDAPFilter '(ou=Toolkit-Test)' -SearchBase $domainDn -SearchScope OneLevel) {
            Say "  $ou is left over from an earlier run: deleting it first"
            Remove-ADOrganizationalUnit @ad -Identity $ou -Recursive -Confirm:$false
        }
        $setupDone = $true
        New-ADOrganizationalUnit @ad -Name 'Toolkit-Test' -Path $domainDn -ProtectedFromAccidentalDeletion $false
        foreach ($g in 'GG-Toolkit-AllStaff', 'GG-Toolkit-Dispatch') {
            New-ADGroup @ad -Name $g -SamAccountName $g -GroupScope Global -GroupCategory Security -Path $ou
        }
        New-ADUser @ad -Name 'Toolkit Manager' -SamAccountName 'toolkit.manager' -UserPrincipalName 'toolkit.manager@ad.larkspur.home.arpa' `
            -Path $ou -AccountPassword (New-ToolkitPassword) -Enabled $false
        $made = @(Get-ADObject @ad -SearchBase $ou -LDAPFilter '(|(objectClass=user)(objectClass=group))')
        Record '2.1' 'Test OU, 2 groups and a disabled manager created' ($made.Count -eq 3) "$($made.Count) objects in $ou"

        Say ''
        Say '--- 3. New hire with -SyncServer lark-sync01 ---'
        $newhire = Join-Path $tk 'NewHire-ProvisioningAutomation.ps1'
        $log = Join-Path ([IO.Path]::GetTempPath()) "sync-test-newhire-$(Get-Date -Format 'yyyyMMddHHmmss').log"
        $hire = @{ Role = 'Dispatcher'; Manager = 'toolkit.manager'; LogPath = $log; InformationAction = 'SilentlyContinue'; WarningAction = 'SilentlyContinue' }
        $remoteNow = Invoke-Command @remote -ScriptBlock { Get-Date }
        $r = & $newhire @ad @hire -FirstName 'Ana' -LastName 'Reyes' -SyncServer $syncHost
        $logLines = @(Get-Content -LiteralPath $log | ConvertFrom-Json)
        $syncLine = ($logLines | Where-Object message -Like '*sync*' | Select-Object -Last 1)
        Record '3.1' 'Account created and SyncStarted is True' ($r.SamAccountName -eq 'ana.reyes' -and $r.SyncStarted -eq $true) "SyncStarted=$($r.SyncStarted); log: [$($syncLine.level)] $($syncLine.message)"

        Say ''
        Say '--- 4. The delta cycle on lark-sync01 ---'
        $seen = [Collections.Generic.List[string]]::new()
        $wait = 0
        $idleAfterBusy = $false
        while ($wait -lt 300) {
            $st = Invoke-Command @remote -ScriptBlock $syncState
            if ($st.Running) { if (-not $seen.Contains($st.Running)) { $seen.Add($st.Running); Say "  $wait s: running $($st.Running)" } }
            elseif ($seen.Count) { $idleAfterBusy = $true; break }
            Start-Sleep -Seconds 3; $wait += 3
        }
        Say "  watched $wait s; engine idle again after running: $idleAfterBusy"
        Record '4.1' 'The cycle was seen running on lark-sync01 and finished' $idleAfterBusy "$($seen.Count) different run state(s) seen"
        Start-Sleep -Seconds 10   # lets the engine write its last events
        $ev = @(Invoke-Command @remote -ScriptBlock $syncEvents -ArgumentList $remoteNow.AddSeconds(-2))
        foreach ($e in $ev) { $t = [string]$e.Text; Say ("  {0} {1} {2} {3}: {4}" -f (T $e.TimeCreated), $e.ProviderName, $e.Id, $e.LevelDisplayName, $t.Substring(0, [Math]::Min(160, $t.Length))) }
        $errors = @($ev | Where-Object { $_.LevelDisplayName -eq 'Error' })
        Record '4.2' 'No sync engine errors in the Application log since the sync started' ($errors.Count -eq 0) "$($ev.Count) event(s), $($errors.Count) error(s)"

        Say ''
        Say '--- 5. Negative: a sync server that does not exist ---'
        $r2 = & $newhire @ad @hire -FirstName 'Ben' -LastName 'Ortiz' -SyncServer 'lark-nosync.ad.larkspur.home.arpa'
        $warn = (Get-Content -LiteralPath $log | ConvertFrom-Json | Where-Object { $_.level -eq 'Warning' -and $_.message -like '*lark-nosync*' } | Select-Object -Last 1)
        $ben = Get-ADUser @ad -LDAPFilter '(sAMAccountName=ben.ortiz)'
        Record '5.1' 'Account still created, SyncStarted False, warning logged' ($null -ne $ben -and $r2.SyncStarted -eq $false -and $null -ne $warn) "ben.ortiz exists: $($null -ne $ben); SyncStarted=$($r2.SyncStarted); log: $($warn.message)"
        Remove-Item -LiteralPath $log -ErrorAction SilentlyContinue

        Say ''
        Say '--- 6. LDAP enforcement: blocked operations since the test started ---'
        $blocked = @(Invoke-Command -ComputerName $dc -Credential $cred -ErrorAction Stop -ArgumentList $started.AddMinutes(-5) -ScriptBlock {
                param($since)
                try { @(Get-WinEvent -FilterHashtable @{ LogName = 'Directory Service'; Id = 3044, 3045, 3046; StartTime = $since } -ErrorAction Stop | Select-Object Id, TimeCreated) }
                catch { if ($_.Exception.Message -notmatch 'No events were found') { throw }; @() }
            })
        Record '6.1' 'No operation blocked by LDAP enforcement (events 3044-3046)' ($blocked.Count -eq 0) "$($blocked.Count) event(s)"
    } catch {
        Say "UNEXPECTED ERROR: $($_.Exception.Message)"
        $results.Add([pscustomobject]@{ Id = 'X'; Pass = $false })
    } finally {
        if ($setupDone) {
            Say ''
            Say '--- 7. Teardown ---'
            try {
                if (Get-ADOrganizationalUnit @ad -LDAPFilter '(ou=Toolkit-Test)' -SearchBase $domainDn -SearchScope OneLevel) {
                    Remove-ADOrganizationalUnit @ad -Identity $ou -Recursive -Confirm:$false
                }
                $left = Get-ADOrganizationalUnit @ad -LDAPFilter '(ou=Toolkit-Test)' -SearchBase $domainDn -SearchScope OneLevel
                $strays = @(Get-ADUser @ad -LDAPFilter '(|(sAMAccountName=ana.reyes)(sAMAccountName=ben.ortiz)(sAMAccountName=toolkit.*))')
                Record '7.1' 'Test OU and every test account deleted' (($null -eq $left) -and $strays.Count -eq 0) "OU present: $($null -ne $left), test accounts left: $($strays.Count)"
            } catch {
                Record '7.1' 'Teardown' $false "TEARDOWN FAILED, delete $ou by hand: $($_.Exception.Message)"
            }
        }
        $fail = @($results | Where-Object { -not $_.Pass })
        Say ''
        Say "SUMMARY: $(@($results).Count - $fail.Count) passed, $($fail.Count) failed"
        Say 'DONE syncserver-live'
    }
}
