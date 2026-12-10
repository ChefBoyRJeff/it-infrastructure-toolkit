#Requires -Version 7.2
<#
.SYNOPSIS
    Forecasts how many assets are due for refresh in each of the next few years, and what they originally cost.
.DESCRIPTION
    Reads an asset inventory CSV (the raw inventory, or the table from AssetLifecycle_PowerQuery.pq) and puts every
    asset in one refresh period:
      Overdue   its refresh date was in an earlier calendar year: the backlog, still waiting to be replaced
      <year>    its refresh date falls in this calendar year or one of the next -ForecastYears years
      (later)   after the forecast; not in the report, only counted in the log
    An asset is due -RefreshYears after its purchase date. Assets whose Status is in -ExcludeStatus (retired or
    disposed of, by default) are left out.

    The report has one row per period, including periods with nothing due, so a year with 0 is visibly 0 and not
    missing. Cost is the sum of the original purchase cost, not what the replacements will cost.

    Fails loudly: a missing file, a missing column, an empty file or a row whose date or cost can't be read stops
    the script with an error, and no report is written. An all-zero forecast must mean "nothing due", never "the
    input couldn't be read". -SkipInvalidRows writes the report anyway and lists the skipped rows in the log.

    Results are written to the pipeline and to a CSV file.
.PARAMETER InputPath
    Asset inventory CSV. Needs PurchaseDate and Cost columns; AssetTag and Status are used when present.
    PurchaseDate: yyyy-MM-dd, or M/d/yyyy. Cost: a number, with or without $ and thousands separators.
.PARAMETER ForecastYears
    Years after the current one to forecast. 1 to 10. Default 3, which gives this year plus 3 more.
.PARAMETER RefreshYears
    Years from purchase to refresh. 1 to 15. Default 5.
.PARAMETER ExcludeStatus
    Status values to leave out (case-insensitive). Default: Retired, Disposed. Pass @() to include every asset.
.PARAMETER AsOf
    The date the forecast is calculated from. Default: today. Useful to reproduce an earlier report.
.PARAMETER SkipInvalidRows
    Write the report even if some rows can't be read. The skipped rows are logged as warnings.
.PARAMETER OutputPath
    CSV file. Its folder must exist. Default: .\AssetRefreshForecast_<yyyyMMdd>.csv
.PARAMETER LogPath
    JSON-lines log file. Default: <temp>\it-toolkit-logs\AssetForecast-Export_<yyyyMMdd>.log
.EXAMPLE
    .\AssetForecast-Export.ps1 -InputPath .\AssetInventory.csv -ForecastYears 3
.EXAMPLE
    .\AssetForecast-Export.ps1 -InputPath .\AssetInventory.csv -RefreshYears 4 -ExcludeStatus @() -OutputPath .\output\forecast.csv
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$InputPath,
    [ValidateRange(1, 10)][int]$ForecastYears = 3,
    [ValidateRange(1, 15)][int]$RefreshYears = 5,
    [string[]]$ExcludeStatus = @('Retired', 'Disposed'),
    [datetime]$AsOf = (Get-Date),
    [switch]$SkipInvalidRows,
    [ValidateNotNullOrEmpty()][string]$OutputPath = ".\AssetRefreshForecast_$(Get-Date -Format 'yyyyMMdd').csv",
    [string]$LogPath
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'modules/ToolkitCommon/ToolkitCommon.psd1') -Force
$scriptName = 'AssetForecast-Export'
if (-not $LogPath) { $LogPath = Get-ToolkitLogPath -Script $scriptName }
# Progress is shown by default; -InformationAction Ignore hides it.
if (-not $PSBoundParameters.ContainsKey('InformationAction')) { $InformationPreference = 'Continue' }
function Log([string]$Message, [string]$Level = 'Info') {
    Write-ToolkitLog -Message $Message -Level $Level -Script $scriptName -Path $LogPath -InformationAction $InformationPreference -WarningAction $WarningPreference
}

if (-not (Test-Path -LiteralPath $InputPath -PathType Leaf)) {
    throw "Input file not found: $InputPath"
}
$outDir = Split-Path -Path $OutputPath -Parent
if ($outDir -and -not (Test-Path -LiteralPath $outDir -PathType Container)) {
    throw "The folder for -OutputPath does not exist: $outDir"
}

$thisYear = $AsOf.Year
$lastYear = $thisYear + $ForecastYears
Log "Start: InputPath=$InputPath RefreshYears=$RefreshYears forecast $thisYear to $lastYear ExcludeStatus=$($ExcludeStatus -join ',')"

$rows = @(Import-Csv -LiteralPath $InputPath)
if (-not $rows.Count) { throw "No assets in $InputPath; no report written" }
$columns = @($rows[0].PSObject.Properties.Name)
$missing = @('PurchaseDate', 'Cost' | Where-Object { $columns -notcontains $_ })
if ($missing) { throw "Missing column(s) in ${InputPath}: $($missing -join ', '). Found: $($columns -join ', ')" }
$hasTag = $columns -contains 'AssetTag'
$hasStatus = $columns -contains 'Status'

$invariant = [Globalization.CultureInfo]::InvariantCulture
$usCulture = [Globalization.CultureInfo]::GetCultureInfo('en-US')
$dateFormats = [string[]]@('yyyy-MM-dd', 'yyyy-MM-ddTHH:mm:ss', 'M/d/yyyy', 'M/d/yyyy H:mm', 'M/d/yyyy h:mm:ss tt')

$periods = [ordered]@{ Overdue = [pscustomobject]@{ Period = 'Overdue'; Year = $null; AssetsDue = 0; PurchaseCost = [decimal]0 } }
foreach ($y in $thisYear..$lastYear) {
    $periods["$y"] = [pscustomobject]@{ Period = "$y"; Year = $y; AssetsDue = 0; PurchaseCost = [decimal]0 }
}
$invalid = [Collections.Generic.List[string]]::new()
$excluded = 0
$later = 0
$line = 1   # the header is line 1
foreach ($r in $rows) {
    $line++
    $label = if ($hasTag -and $r.AssetTag) { "line $line ($($r.AssetTag))" } else { "line $line" }
    if ($hasStatus -and $r.Status -and ($ExcludeStatus | Where-Object { $_ -ieq $r.Status.Trim() })) {
        $excluded++
        continue
    }
    $purchased = [datetime]::MinValue
    $cost = [decimal]0
    $problems = @()
    if (-not [datetime]::TryParseExact(([string]$r.PurchaseDate).Trim(), $dateFormats, $invariant, [Globalization.DateTimeStyles]::None, [ref]$purchased)) {
        $problems += "PurchaseDate '$($r.PurchaseDate)'"
    }
    if (-not [decimal]::TryParse(([string]$r.Cost).Trim(), [Globalization.NumberStyles]::Currency, $usCulture, [ref]$cost)) {
        $problems += "Cost '$($r.Cost)'"
    }
    if ($problems) { $invalid.Add("${label}: can't read $($problems -join ' and ')"); continue }

    $due = $purchased.AddYears($RefreshYears)
    $key = if ($due.Year -lt $thisYear) { 'Overdue' } elseif ($due.Year -le $lastYear) { "$($due.Year)" } else { $null }
    if (-not $key) { $later++; continue }
    $periods[$key].AssetsDue++
    $periods[$key].PurchaseCost += $cost
}

if ($invalid.Count) {
    foreach ($i in $invalid) { Log $i 'Warning' }
    if (-not $SkipInvalidRows) {
        throw "$($invalid.Count) of $($rows.Count) row(s) can't be read (first: $($invalid[0])); no report written. Fix them, or use -SkipInvalidRows."
    }
}

$report = @($periods.Values | ForEach-Object {
        [pscustomobject]@{ Period = $_.Period; Year = $_.Year; AssetsDue = $_.AssetsDue; PurchaseCost = [math]::Round($_.PurchaseCost, 2) }
    })
$counted = ($report | Measure-Object AssetsDue -Sum).Sum
Log "Read $($rows.Count) row(s): $counted in the report ($($periods['Overdue'].AssetsDue) overdue), $later due after $lastYear, $excluded excluded by status, $($invalid.Count) skipped as unreadable"
$report | Export-Csv -LiteralPath $OutputPath -Encoding utf8
Log "Forecast saved to $OutputPath"
$report
