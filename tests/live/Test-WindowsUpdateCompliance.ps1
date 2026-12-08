# Live test, not a Pester test: it talks to real (home) servers. Read only. Run by hand; see docs/testing.md.
<#
M10 live tests for WindowsUpdate-ComplianceReport.ps1, run from the admin PC (not domain-joined) against lark-hv01
and lark-dc01 in the Larkspur home domain. $0. Nothing is installed, downloaded or changed on either server.

  0. Checks on this PC (PSScriptAnalyzer + Pester), then one credential prompt.
  1. Both servers with cached scan results (the default): every fact collected, definition updates not counted,
     every reason backed by a fact, and the facts agree with a separate direct read.
  2. Both servers with -OnlineScan.
  3. Failures: a host that does not exist, an account that does not exist, and a list mixing a bad and a good host.
  4. Inputs and output: list file with a comment, a blank line and a duplicate; CSV and JSON files; the command
     line from before M10 (-ComputerListPath with -StaleDaysThreshold) still works.

Writes output\m10-live.txt (GUIDs and e-mail addresses masked). Report files go to output\m10-out\ (gitignored).
Passwords: the only prompt is Get-Credential for LARKSPUR\jeff.admin. Test 3.2 uses an account that does not exist
with a random password nobody sees.
#>
$ErrorActionPreference = 'Stop'
$tk = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$scratch = Join-Path $tk 'output'   # gitignored
$outDir = Join-Path $scratch 'm10-out'
$report = Join-Path $scratch 'm10-live.txt'
$hv = 'lark-hv01.ad.larkspur.home.arpa'
$dc = 'lark-dc01.ad.larkspur.home.arpa'
$sut = Join-Path $tk 'WindowsUpdate-ComplianceReport.ps1'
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
function Show($r) {
    Say ("    {0}: {1}{2}" -f $r.ComputerName, $r.Status, $(if (@($r.Reasons).Count) { ' - ' + (@($r.Reasons) -join '; ') }))
    if ($r.Status -in 'Unreachable', 'Error') { return }
    Say ("      {0}; last OS update {1} {2} ({3} days); scan {4} UTC ({5} days, {6})" -f $r.OsVersion, $r.LastOsUpdate, $r.LastOsUpdateId, $r.PatchAgeDays, $r.LastScanSuccessUtc, $r.ScanAgeDays, $r.ScanSource)
    Say ("      pending: required {0}, definition {1}, optional {2}; reboot pending {3}; pending file renames {4}; unresolved failed installs {5}; errors {6}" -f $r.PendingRequired, $r.PendingDefinition, $r.PendingOptional, $r.RebootPending, $r.PendingFileRenames, $r.UnresolvedFailures, @($r.Errors).Count)
    foreach ($u in @($r.PendingUpdates)) { Say "        pending [$(@($u.Categories) -join ', ')]$(if ($u.Severity) { " $($u.Severity)" })$(if ($u.BrowseOnly) { ' optional' }): $($u.Title)" }
    foreach ($e in @($r.Errors)) { Say "        error: $e" }
}
function Invoke-Report([hashtable]$Arguments) {
    $t = [Diagnostics.Stopwatch]::StartNew()
    $r = @(& $sut @Arguments -LogPath (Join-Path $outDir 'report.log') -InformationAction SilentlyContinue -WarningAction SilentlyContinue)
    $t.Stop()
    [pscustomobject]@{ Results = $r; Seconds = [Math]::Round($t.Elapsed.TotalSeconds, 1) }
}
function Test-Collected($r) { $r.Status -in 'Compliant', 'NonCompliant' -and @($r.Errors).Count -eq 0 }
# Each reason must be backed by the matching fact, and each failing fact must produce its reason.
function Test-ReasonsMatchFacts($r) {
    $why = @($r.Reasons) -join ' | '
    (($r.PendingRequired -gt 0) -eq ($why -match 'required update\(s\) pending')) -and
    ([bool]$r.RebootPending -eq ($why -match 'reboot pending')) -and
    (($r.UnresolvedFailures -gt 0) -eq ($why -match 'failed install\(s\) not resolved')) -and
    (($r.Status -eq 'Compliant') -eq (@($r.Reasons).Count -eq 0))
}

New-Item -ItemType Directory -Path $outDir -Force | Out-Null
Set-Content -LiteralPath $report -Value "=== M10 live tests, $(Get-Date -Format 'MM-dd-yyyy hh:mm:ss tt') EST ==="
Say "PC $env:COMPUTERNAME, PowerShell $($PSVersionTable.PSVersion), toolkit $((git -C $tk rev-parse --short HEAD)) + working tree changes"

# --- 0. Checks on this PC ---
Say ''
Say '--- 0. Checks on this PC (same script as GitHub) ---'
$checks = & pwsh -NoProfile -File (Join-Path $tk 'scripts\Invoke-ToolkitChecks.ps1') 2>&1 | Out-String
$checkExit = $LASTEXITCODE
($checks -split "`r?`n" | Where-Object { $_ -match 'PSScriptAnalyzer|no errors|Tests Passed|CHECKS|ALL CHECKS|\[-\]' }) | ForEach-Object { Say "  $($_ -replace '\x1b\[[0-9;]*m', '')" }
Record '0.1' 'Invoke-ToolkitChecks on Windows' ($checkExit -eq 0) "exit code $checkExit"
if ($checkExit -ne 0) { Say 'STOPPED: checks failed on this PC.'; Say 'DONE m10-live'; return }

Say ''
Say 'Credential prompt: enter LARKSPUR\jeff.admin and the password from your password manager.'
$cred = Get-Credential -UserName 'LARKSPUR\jeff.admin' -Message 'M10 live tests: read-only Windows Update compliance on lark-hv01 and lark-dc01'
if (-not $cred) { Say 'STOPPED: no credential entered.'; Say 'DONE m10-live'; return }
Import-Module (Join-Path $tk 'modules\ToolkitCommon\ToolkitCommon.psd1') -Force

try {
    # --- 1. Cached scan results ---
    Say ''
    Say '--- 1. Both servers, cached scan results (default) ---'
    $run = Invoke-Report @{ ComputerName = $hv, $dc; Credential = $cred; OutputPath = (Join-Path $outDir 'cached.csv') }
    Say "  run took $($run.Seconds) s"
    $run.Results | ForEach-Object { Show $_ }
    $h = $run.Results | Where-Object { $_.ComputerName -like 'LARK-HV01*' }
    $d = $run.Results | Where-Object { $_.ComputerName -like 'LARK-DC01*' }
    Record '1.1' 'Both servers reached over WinRM, every fact collected' ($run.Results.Count -eq 2 -and $h -and $d -and (Test-Collected $h) -and (Test-Collected $d)) `
        "statuses: $(($run.Results | ForEach-Object { "$($_.ComputerName)=$($_.Status)" }) -join ', ')"
    $defMentioned = @($run.Results | Where-Object { (@($_.Reasons) -join ' ') -match 'KB2267602|Definition' })
    Record '1.2' 'Definition updates listed but not counted' ($defMentioned.Count -eq 0) `
        "definition updates pending: hv01 $($h.PendingDefinition), dc01 $($d.PendingDefinition); reasons mentioning them: $($defMentioned.Count)"
    Record '1.3' 'Every reason backed by its fact, and every failing fact has its reason' ((Test-ReasonsMatchFacts $h) -and (Test-ReasonsMatchFacts $d)) `
        "hv01 reboot pending $($h.RebootPending), dc01 reboot pending $($d.RebootPending)"

    # Same facts read a different way: one plain Invoke-Command per server, no report code involved.
    $direct = Invoke-Command -ComputerName $hv, $dc -Credential $cred -ErrorAction Stop -ScriptBlock {
        [pscustomobject]@{
            Name   = $env:COMPUTERNAME
            Newest = (Get-HotFix | Where-Object InstalledOn | Sort-Object InstalledOn -Descending | Select-Object -First 1).InstalledOn.ToString('yyyy-MM-dd')
            Cbs    = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
            Wu     = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
        }
    }
    $agree = foreach ($x in $direct) {
        $m = $run.Results | Where-Object ComputerName -EQ $x.Name
        [pscustomobject]@{ Name = $x.Name; Ok = ($m -and $m.LastOsUpdate -eq $x.Newest -and [bool]$m.RebootPending -eq [bool]($x.Cbs -or $x.Wu)); Detail = "$($x.Name): newest hotfix $($x.Newest), CBS key $($x.Cbs), WU key $($x.Wu)" }
    }
    Record '1.4' 'Report agrees with a separate direct read of the same facts' (@($agree).Count -eq 2 -and -not @($agree | Where-Object { -not $_.Ok }).Count) (($agree.Detail) -join '; ')

    # --- 2. Online scan ---
    Say ''
    Say '--- 2. Both servers, -OnlineScan (asks the update service now; nothing is downloaded) ---'
    $run2 = Invoke-Report @{ ComputerName = $hv, $dc; Credential = $cred; OnlineScan = $true; OutputPath = (Join-Path $outDir 'online.csv') }
    Say "  run took $($run2.Seconds) s"
    $run2.Results | ForEach-Object { Show $_ }
    Record '2.1' 'Online scan on both servers, every fact collected' ($run2.Results.Count -eq 2 -and -not @($run2.Results | Where-Object { -not (Test-Collected $_) -or $_.ScanSource -ne 'Online (this run)' }).Count) `
        "statuses: $(($run2.Results | ForEach-Object { "$($_.ComputerName)=$($_.Status), required pending $($_.PendingRequired)" }) -join ', ')"
    Record '2.2' 'Online scan: reasons backed by facts' (-not @($run2.Results | Where-Object { -not (Test-ReasonsMatchFacts $_) }).Count) 'checked both servers'

    # --- 3. Failures ---
    Say ''
    Say '--- 3. Failure reasons ---'
    $run3 = Invoke-Report @{ ComputerName = 'lark-nohost.ad.larkspur.home.arpa'; Credential = $cred; OutputPath = (Join-Path $outDir 'nohost.csv') }
    $r = $run3.Results[0]
    Record '3.1' 'Host that does not exist: Unreachable with the reason' ($r.Status -eq 'Unreachable' -and (@($r.Reasons) -join ' ') -match 'cannot be resolved') "$(@($r.Reasons) -join ' ') ($($run3.Seconds) s)"

    $nobody = [pscredential]::new('LARKSPUR\m10-no-such-user', (New-ToolkitPassword -Length 24))
    $run4 = Invoke-Report @{ ComputerName = $dc; Credential = $nobody; OutputPath = (Join-Path $outDir 'baduser.csv') }
    $r = $run4.Results[0]
    Record '3.2' 'Account that does not exist: Unreachable with the reason' ($r.Status -eq 'Unreachable' -and @($r.Reasons).Count -eq 1 -and $r.Reasons[0]) "$(@($r.Reasons) -join ' ') ($($run4.Seconds) s)"

    $run5 = Invoke-Report @{ ComputerName = 'lark-nohost.ad.larkspur.home.arpa', $dc; Credential = $cred; OutputPath = (Join-Path $outDir 'mixed.csv') }
    Record '3.3' 'Bad host first does not stop the good one' ($run5.Results.Count -eq 2 -and $run5.Results[0].Status -eq 'Unreachable' -and (Test-Collected $run5.Results[1])) `
        "statuses: $(($run5.Results | ForEach-Object { "$($_.ComputerName)=$($_.Status)" }) -join ', ')"

    # --- 4. Inputs and output ---
    Say ''
    Say '--- 4. Inputs and output ---'
    $list = Join-Path $outDir 'computers.txt'
    Set-Content -LiteralPath $list -Value @('# Larkspur servers', $hv, '', "  $dc  ", $hv.ToUpper())
    $csv = Join-Path $outDir 'list.csv'
    $run6 = Invoke-Report @{ ComputerListPath = $list; Credential = $cred; OutputPath = $csv }
    Record '4.1' 'List file: comment, blank line and duplicate skipped' ($run6.Results.Count -eq 2) "$($run6.Results.Count) computers from 5 lines"
    $rows = @(Import-Csv -LiteralPath $csv)
    $json = @(Get-Content -LiteralPath ([IO.Path]::ChangeExtension($csv, '.json')) -Raw | ConvertFrom-Json)
    $same = $rows.Count -eq 2 -and $json.Count -eq 2 -and (($rows.Status -join ',') -eq ($run6.Results.Status -join ',')) -and
        (($json | ForEach-Object { @($_.PendingUpdates).Count }) -join ',') -eq (($run6.Results | ForEach-Object { @($_.PendingUpdates).Count }) -join ',')
    Record '4.2' 'CSV and JSON written and match the results' $same "CSV rows $($rows.Count), JSON entries $($json.Count), CSV columns $(@($rows[0].PSObject.Properties).Count)"

    $csvOld = Join-Path $outDir 'oldstyle.csv'
    $run7 = Invoke-Report @{ ComputerListPath = $list; StaleDaysThreshold = 30; Credential = $cred; OutputPath = $csvOld }
    Record '4.3' 'Command line from before M10 (-StaleDaysThreshold) still works' ($run7.Results.Count -eq 2 -and (Test-Path -LiteralPath $csvOld)) `
        "statuses: $(($run7.Results | ForEach-Object { "$($_.ComputerName)=$($_.Status)" }) -join ', ')"
} catch {
    Say "UNEXPECTED ERROR at line $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message)"
    Record 'X' 'Script error' $false $_.Exception.Message
} finally {
    Say ''
    $fail = @($results | Where-Object Result -EQ 'FAIL')
    Say "SUMMARY: $(@($results).Count - $fail.Count) passed, $($fail.Count) failed"
    Say 'DONE m10-live'
}
