<#
.SYNOPSIS
    Summarizes IT asset lifecycle data and forecasts upcoming refresh needs.
.DESCRIPTION
    Companion script to the Power Query asset tracker. Reads the processed asset CSV
    and generates a forward-looking refresh forecast by year, useful for budget planning
    and capacity conversations when no centralized asset management platform is available.
.PARAMETER InputPath
    Path to the processed asset inventory CSV (output of the Power Query workbook).
.PARAMETER ForecastYears
    Number of years ahead to forecast refresh needs. Default: 3.
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$InputPath,
    [int]$ForecastYears = 3,
    [string]$OutputPath = ".\AssetRefreshForecast_$(Get-Date -Format 'yyyyMMdd').csv"
)

$assets = Import-Csv -Path $InputPath

$forecast = @()
$currentYear = (Get-Date).Year

for ($i = 0; $i -le $ForecastYears; $i++) {
    $targetYear = $currentYear + $i
    $dueForRefresh = $assets | Where-Object {
        $purchaseDate = [datetime]$_.PurchaseDate
        ($purchaseDate.AddYears(5)).Year -eq $targetYear
    }

    $forecast += [PSCustomObject]@{
        Year                = $targetYear
        AssetsDueForRefresh = $dueForRefresh.Count
        EstimatedCost       = ($dueForRefresh | Measure-Object -Property Cost -Sum).Sum
    }
}

$forecast | Export-Csv -Path $OutputPath -NoTypeInformation
Write-Host "Forecast exported to $OutputPath" -ForegroundColor Green
$forecast | Format-Table -AutoSize