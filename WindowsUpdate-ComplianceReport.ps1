#Requires -Version 7.2
<#
.SYNOPSIS
    Reports Windows Update compliance for one or more Windows computers, with the reason for every finding.
.DESCRIPTION
    For each computer, one WinRM (PowerShell remoting) call collects facts on the computer, and the rules are applied
    here, so the rules can be tested without a server. Read only: nothing is downloaded, installed or changed.

    Facts collected (sources chosen from what was measured on Windows Server 2025 over WinRM, see M10 in README):
      - Pending updates: Windows Update Agent (WUA) search for software updates that are not installed and not hidden.
        By default it reads the result of the computer's last scan (fast, no network); -OnlineScan asks the update
        service now. Definition updates (Microsoft Defender, several a day) and optional updates are listed but do not
        count against compliance.
      - Last OS update: newest Get-HotFix date. Get-HotFix only lists updates installed by Component Based Servicing,
        which is exactly the operating system updates, without the daily Defender definitions.
      - Last successful update scan: Automatic Updates LastSearchSuccessDate (UTC).
      - Reboot pending: the Component Based Servicing RebootPending key and the Windows Update RebootRequired key.
        (Microsoft.Update.SystemInfo is not used: it returns access denied over WinRM, incident m10-01.)
      - Failed installs: WUA history. A failure only counts if the same update did not install successfully later.

    Status per computer:
      Compliant     every rule passed.
      NonCompliant  at least one rule failed; Reasons says which.
      Incomplete    no rule failed, but a fact could not be collected, so compliance cannot be confirmed; see Errors.
      Unreachable   the WinRM connection failed; Reasons has the error (name not resolved, access denied, ...).
      Error         the connection worked but the collection failed as a whole; Reasons has the error.

    Results go to the pipeline, to a CSV file and to a JSON file with the full details next to it.
.PARAMETER ComputerName
    One or more computers. Default: this computer.
.PARAMETER ComputerListPath
    Text file with one computer name per line. Blank lines and lines starting with # are skipped; duplicates removed.
.PARAMETER Credential
    Account for remote computers (an administrator on them: WUA requires it for remote callers). Not used for this computer.
.PARAMETER MaxPatchAgeDays
    NonCompliant if the newest OS update is older than this. 1 to 365. Default 35 (monthly updates plus a buffer).
    Alias: StaleDaysThreshold (the parameter name before M10).
.PARAMETER MaxScanAgeDays
    NonCompliant if the last successful update scan is older than this (cached results would be stale). 1 to 90.
    Default 7. Not applied with -OnlineScan, which scans during the run.
.PARAMETER FailureLookbackDays
    How far back failed installs are checked. 1 to 365. Default 30.
.PARAMETER OnlineScan
    Search the update service now instead of reading the last scan's result. Slower (seconds to minutes per computer).
.PARAMETER OutputPath
    CSV file. The JSON file gets the same name with .json. The folder must exist.
    Default: .\PatchCompliance_<yyyyMMdd_HHmm>.csv
.PARAMETER LogPath
    JSON-lines log file. Default: <temp>\it-toolkit-logs\WindowsUpdate-ComplianceReport_<yyyyMMdd>.log
.EXAMPLE
    .\WindowsUpdate-ComplianceReport.ps1
.EXAMPLE
    .\WindowsUpdate-ComplianceReport.ps1 -ComputerName lark-hv01.ad.larkspur.home.arpa, lark-dc01.ad.larkspur.home.arpa -Credential (Get-Credential)
.EXAMPLE
    .\WindowsUpdate-ComplianceReport.ps1 -ComputerListPath .\computers.txt -OnlineScan
#>
[CmdletBinding(DefaultParameterSetName = 'Names')]
param(
    [Parameter(ParameterSetName = 'Names')][ValidateNotNullOrEmpty()][string[]]$ComputerName = @($env:COMPUTERNAME),
    [Parameter(ParameterSetName = 'File', Mandatory)][ValidateNotNullOrEmpty()][string]$ComputerListPath,
    [pscredential]$Credential,
    [Alias('StaleDaysThreshold')][ValidateRange(1, 365)][int]$MaxPatchAgeDays = 35,
    [ValidateRange(1, 90)][int]$MaxScanAgeDays = 7,
    [ValidateRange(1, 365)][int]$FailureLookbackDays = 30,
    [switch]$OnlineScan,
    [ValidateNotNullOrEmpty()][string]$OutputPath = ".\PatchCompliance_$(Get-Date -Format 'yyyyMMdd_HHmm').csv",
    [string]$LogPath
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'modules/ToolkitCommon/ToolkitCommon.psd1') -Force
$scriptName = 'WindowsUpdate-ComplianceReport'
if (-not $LogPath) { $LogPath = Get-ToolkitLogPath -Script $scriptName }
# Progress is shown by default; -InformationAction Ignore hides it.
if (-not $PSBoundParameters.ContainsKey('InformationAction')) { $InformationPreference = 'Continue' }
function Log([string]$Message, [string]$Level = 'Info') {
    Write-ToolkitLog -Message $Message -Level $Level -Script $scriptName -Path $LogPath -InformationAction $InformationPreference -WarningAction $WarningPreference
}

# --- Inputs -------------------------------------------------------------------------------------------------------
if ($PSCmdlet.ParameterSetName -eq 'File') {
    if (-not (Test-Path -LiteralPath $ComputerListPath -PathType Leaf)) { throw "-ComputerListPath not found: $ComputerListPath" }
    $names = [Collections.Generic.List[string]]::new()
    foreach ($line in Get-Content -LiteralPath $ComputerListPath) {
        $n = $line.Trim()
        if ($n -and -not $n.StartsWith('#') -and -not ($names -contains $n)) { $names.Add($n) }   # -contains ignores case
    }
    if ($names.Count -eq 0) { throw "-ComputerListPath has no computer names: $ComputerListPath" }
    $targets = @($names)
} else {
    $targets = @($ComputerName | Select-Object -Unique)
}
$outDir = Split-Path -Path $OutputPath -Parent
if ($outDir -and -not (Test-Path -LiteralPath $outDir -PathType Container)) { throw "-OutputPath folder does not exist: $outDir" }
$jsonPath = [IO.Path]::ChangeExtension($OutputPath, '.json')

# --- Collection: runs on the target ---------------------------------------------------------------------------------
# Must work in Windows PowerShell 5.1 (what a server runs remote commands in): no ternary, no ??, no 7-only cmdlets.
# Facts only, no rules. Every section is independent; a failure is recorded in Errors and the rest still comes back.
$collect = {
    param([bool]$Online, [int]$HistoryCount)
    $ErrorActionPreference = 'Stop'
    $errors = [System.Collections.Generic.List[string]]::new()
    function Msg($e) { 'HRESULT 0x{0:X8}: {1}' -f $e.Exception.HResult, (($e.Exception.Message -split "`r?`n")[0]) }
    # WUA returns COM dates without a kind. LastSearchSuccessDate is documented as UTC; history dates were observed
    # to be UTC (M10 probe, compared with boot times). 1601-01-01 is the empty value.
    function Utc($d) {
        if ($null -eq $d) { return $null }
        $t = [datetime]$d
        if ($t.Year -lt 2000) { return $null }
        $t.ToString('yyyy-MM-ddTHH:mm:ss') + 'Z'
    }
    $r = [ordered]@{
        ComputerName       = $env:COMPUTERNAME
        CollectedAt        = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss') + 'Z'
        OsVersion          = $null
        LastOsUpdate       = $null
        LastOsUpdateId     = $null
        SearchOnline       = $Online
        PendingUpdates     = $null
        LastScanSuccessUtc = $null
        History            = $null
        CbsRebootPending   = $null
        WuRebootRequired   = $null
        PendingFileRenames = $null
        Errors             = $null
    }

    try {
        $cv = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        $r.OsVersion = '{0} {1} build {2}.{3}' -f $cv.ProductName, $cv.DisplayVersion, $cv.CurrentBuild, $cv.UBR
    } catch { $errors.Add("os: $(Msg $_)") }

    try {
        $newest = Get-HotFix | Where-Object { $_.InstalledOn } | Sort-Object -Property InstalledOn -Descending | Select-Object -First 1
        if ($newest) {
            $r.LastOsUpdate = $newest.InstalledOn.ToString('yyyy-MM-dd')
            $r.LastOsUpdateId = $newest.HotFixID
        }
    } catch { $errors.Add("hotfix: $(Msg $_)") }

    $searcher = $null
    try {
        $searcher = (New-Object -ComObject 'Microsoft.Update.Session').CreateUpdateSearcher()
    } catch { $errors.Add("wua: $(Msg $_)") }

    if ($searcher) {
        try {
            $searcher.Online = $Online
            $res = $searcher.Search("IsInstalled=0 and IsHidden=0 and Type='Software'")
            # OperationResultCode: 2 succeeded, 3 succeeded with errors, 4 failed, 5 aborted
            if ($res.ResultCode -ne 2 -and $res.ResultCode -ne 3) { throw "search ResultCode $($res.ResultCode)" }
            $list = @()
            foreach ($u in $res.Updates) {
                $cats = @(); foreach ($c in $u.Categories) { $cats += [string]$c.Name }
                $kbs = @(); foreach ($k in $u.KBArticleIDs) { $kbs += "KB$k" }
                $list += [pscustomobject]@{
                    Title      = [string]$u.Title
                    KB         = ($kbs -join ',')
                    Categories = $cats
                    Severity   = [string]$u.MsrcSeverity
                    BrowseOnly = [bool]$u.BrowseOnly
                }
            }
            $r.PendingUpdates = $list
        } catch { $errors.Add("search: $(Msg $_)") }

        try {
            $n = $searcher.GetTotalHistoryCount()
            $hist = @()
            if ($n -gt 0) {
                foreach ($e in $searcher.QueryHistory(0, [Math]::Min($n, $HistoryCount))) {
                    # Operation: 1 installation, 2 uninstallation. Installations only.
                    if ($e.Operation -eq 1) {
                        $hist += [pscustomobject]@{
                            DateUtc    = Utc $e.Date
                            Title      = [string]$e.Title
                            ResultCode = [int]$e.ResultCode
                            HResult    = '0x{0:X8}' -f $e.HResult
                        }
                    }
                }
            }
            $r.History = $hist
        } catch { $errors.Add("history: $(Msg $_)") }
    }

    try {
        $r.LastScanSuccessUtc = Utc (New-Object -ComObject 'Microsoft.Update.AutoUpdate').Results.LastSearchSuccessDate
    } catch { $errors.Add("scan date: $(Msg $_)") }

    try {
        $r.CbsRebootPending = [bool](Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
        $r.WuRebootRequired = [bool](Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
        $pfr = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue).PendingFileRenameOperations
        # Pairs of source and target; an empty target means delete. Counted for information, not a rule: many
        # programs leave entries here without needing a restart for updates.
        $r.PendingFileRenames = @($pfr | Where-Object { $_ }).Count
    } catch { $errors.Add("reboot: $(Msg $_)") }

    $r.Errors = @($errors)
    [pscustomobject]$r
}

# --- Rules: run here -------------------------------------------------------------------------------------------------
function Get-Verdict($f) {
    $now = (Get-Date).ToUniversalTime()
    $reasons = [Collections.Generic.List[string]]::new()
    $unknown = [Collections.Generic.List[string]]::new()

    # Pending updates (definition and optional updates are reported, not counted)
    $pending = @($f.PendingUpdates)
    $definition = @($pending | Where-Object { @($_.Categories) -contains 'Definition Updates' })
    $optional = @($pending | Where-Object { $_.BrowseOnly -and @($_.Categories) -notcontains 'Definition Updates' })
    $required = @($pending | Where-Object { -not $_.BrowseOnly -and @($_.Categories) -notcontains 'Definition Updates' })
    if ($null -eq $f.PendingUpdates) { $unknown.Add('pending updates') }
    elseif ($required.Count) {
        $reasons.Add("$($required.Count) required update(s) pending: $(($required | ForEach-Object { if ($_.KB) { $_.KB } else { $_.Title } }) -join ', ')")
    }

    # OS patch age
    $patchAge = $null
    if ($f.LastOsUpdate) {
        $patchAge = [int][Math]::Floor(($now.Date - [datetime]::ParseExact($f.LastOsUpdate, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)).TotalDays)
        if ($patchAge -gt $MaxPatchAgeDays) { $reasons.Add("newest OS update $($f.LastOsUpdateId) is $patchAge days old (limit $MaxPatchAgeDays)") }
    } else { $unknown.Add('last OS update date') }

    # Scan freshness: the cached result is only as current as the last scan. An online search is current by definition.
    $scanAge = $null
    if ($f.LastScanSuccessUtc) {
        $scanAge = [int][Math]::Floor(($now - [datetime]::Parse($f.LastScanSuccessUtc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal)).TotalDays)
    }
    if (-not $f.SearchOnline) {
        if ($null -ne $scanAge) {
            if ($scanAge -gt $MaxScanAgeDays) { $reasons.Add("last successful update scan $scanAge days ago (limit $MaxScanAgeDays)") }
        } elseif (@($f.Errors) -like 'scan date:*') { $unknown.Add('last scan date') }
        else { $reasons.Add('no successful update scan recorded') }
    }

    # Reboot pending
    $reboot = $null
    if ($null -ne $f.CbsRebootPending -and $null -ne $f.WuRebootRequired) {
        $reboot = [bool]($f.CbsRebootPending -or $f.WuRebootRequired)
        if ($reboot) {
            $keys = @(); if ($f.CbsRebootPending) { $keys += 'Component Based Servicing' }; if ($f.WuRebootRequired) { $keys += 'Windows Update' }
            $reasons.Add("reboot pending ($($keys -join ' and '))")
        }
    } else { $unknown.Add('reboot state') }

    # Failed installs not followed by a successful install of the same update
    $unresolved = @()
    if ($null -ne $f.History) {
        $since = $now.AddDays(-$FailureLookbackDays)
        $parse = { param($d) [datetime]::Parse($d, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal) }
        $hist = @($f.History | Where-Object { $_.DateUtc })
        foreach ($x in $hist | Where-Object { $_.ResultCode -in 4, 5 -and (& $parse $_.DateUtc) -ge $since }) {
            $failedAt = & $parse $x.DateUtc
            $later = @($hist | Where-Object { $_.Title -eq $x.Title -and $_.ResultCode -in 2, 3 -and (& $parse $_.DateUtc) -gt $failedAt })
            if (-not $later.Count -and -not (@($unresolved.Title) -contains $x.Title)) { $unresolved += $x }
        }
        if ($unresolved.Count) {
            $reasons.Add("$($unresolved.Count) failed install(s) not resolved: $(($unresolved | ForEach-Object { "$($_.Title) ($($_.HResult))" }) -join '; ')")
        }
    } else { $unknown.Add('install history') }

    $status = if ($reasons.Count) { 'NonCompliant' } elseif ($unknown.Count) { 'Incomplete' } else { 'Compliant' }
    if ($status -eq 'Incomplete') { $reasons.Add("could not check: $($unknown -join ', ')") }
    [pscustomobject][ordered]@{
        ComputerName       = $f.ComputerName
        Status             = $status
        Reasons            = @($reasons)
        PendingRequired    = $required.Count
        PendingDefinition  = $definition.Count
        PendingOptional    = $optional.Count
        LastOsUpdate       = $f.LastOsUpdate
        LastOsUpdateId     = $f.LastOsUpdateId
        PatchAgeDays       = $patchAge
        LastScanSuccessUtc = $f.LastScanSuccessUtc
        ScanAgeDays        = $scanAge
        ScanSource         = if ($f.SearchOnline) { 'Online (this run)' } else { 'Cached (last scan)' }
        RebootPending      = $reboot
        PendingFileRenames = $f.PendingFileRenames
        UnresolvedFailures = $unresolved.Count
        OsVersion          = $f.OsVersion
        CollectedAt        = $f.CollectedAt
        Errors             = @($f.Errors)
        PendingUpdates     = $pending
        FailedInstalls     = $unresolved
    }
}

function Get-FailedResult([string]$Computer, [string]$Status, [string]$Reason) {
    [pscustomobject][ordered]@{
        ComputerName = $Computer; Status = $Status; Reasons = @($Reason)
        PendingRequired = $null; PendingDefinition = $null; PendingOptional = $null
        LastOsUpdate = $null; LastOsUpdateId = $null; PatchAgeDays = $null; LastScanSuccessUtc = $null; ScanAgeDays = $null
        ScanSource = $null; RebootPending = $null; PendingFileRenames = $null; UnresolvedFailures = $null; OsVersion = $null
        CollectedAt = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss') + 'Z'; Errors = @(); PendingUpdates = @(); FailedInstalls = @()
    }
}

# --- Run -------------------------------------------------------------------------------------------------------------
Log "Checking $($targets.Count) computer(s); $(if ($OnlineScan) { 'online scan' } else { 'cached scan results' }); patch age limit $MaxPatchAgeDays days"
$localNames = @('localhost', '.', '127.0.0.1', $env:COMPUTERNAME)
$results = foreach ($computer in $targets) {
    $isLocal = $localNames -contains $computer -or $computer -like "$env:COMPUTERNAME.*"
    Log "Collecting from $computer ($(if ($isLocal) { 'local' } else { 'WinRM' }))"
    $facts = $null
    try {
        if ($isLocal) {
            $facts = & $collect ([bool]$OnlineScan) 200
        } else {
            $remote = @{ ComputerName = $computer; ScriptBlock = $collect; ArgumentList = @([bool]$OnlineScan, 200); ErrorAction = 'Stop' }
            if ($Credential) { $remote.Credential = $Credential }
            $facts = Invoke-Command @remote
        }
    } catch {
        # A connection failure (name not resolved, access denied, WinRM off) is a PSRemotingTransportException;
        # anything else means the connection worked and the collection itself failed.
        $msg = ($_.Exception.Message -split "`r?`n")[0]
        if ($_.Exception -is [System.Management.Automation.Remoting.PSRemotingTransportException]) {
            Log "$computer unreachable: $msg" 'Error'
            Get-FailedResult $computer 'Unreachable' $msg
        } else {
            Log "$($computer): collection failed: $msg" 'Error'
            Get-FailedResult $computer 'Error' $msg
        }
        continue
    }
    if (-not $facts) {
        Log "$($computer): no data returned" 'Error'
        Get-FailedResult $computer 'Error' 'the collection returned no data'
        continue
    }
    foreach ($e in @($facts.Errors)) { Log "$($computer): $e" 'Warning' }
    $v = Get-Verdict $facts
    Log "$($computer): $($v.Status)$(if ($v.Reasons.Count) { ' - ' + ($v.Reasons -join '; ') })" $(if ($v.Status -eq 'Compliant') { 'Info' } else { 'Warning' })
    $v
}
$results = @($results)

# CSV: one row per computer, lists joined. JSON: everything, including each pending update and failed install.
$results | ForEach-Object {
    $row = [ordered]@{}
    foreach ($p in $_.PSObject.Properties) {
        if ($p.Name -in 'PendingUpdates', 'FailedInstalls') { continue }
        $row[$p.Name] = if ($p.Name -in 'Reasons', 'Errors') { @($p.Value) -join '; ' } else { $p.Value }
    }
    [pscustomobject]$row
} | Export-Csv -LiteralPath $OutputPath -NoTypeInformation -Encoding utf8
$results | ConvertTo-Json -Depth 6 -AsArray | Set-Content -LiteralPath $jsonPath -Encoding utf8

$count = { param($s) @($results | Where-Object Status -EQ $s).Count }
Log ("Done: {0} compliant, {1} non-compliant, {2} incomplete, {3} unreachable, {4} error -> {5}, {6}" -f
    (& $count 'Compliant'), (& $count 'NonCompliant'), (& $count 'Incomplete'), (& $count 'Unreachable'), (& $count 'Error'), $OutputPath, $jsonPath)
$results
