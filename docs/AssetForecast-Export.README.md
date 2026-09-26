# AssetForecast-Export.ps1

Companion script to the asset lifecycle Power Query workbook. Forecasts how
many assets will be due for refresh in each of the next N years, with
estimated cost.

## Why this exists
Turns raw asset data into a budget-planning artifact for capacity and refresh
conversations, without needing a dedicated ITAM platform.

## Usage
```powershell
.\AssetForecast-Export.ps1 -InputPath ".\AssetInventory_Processed.csv" -ForecastYears 3
```

## Parameters
- `-InputPath` (string, required): processed asset CSV (output of the Power Query workbook)
- `-ForecastYears` (int, default 3): years ahead to forecast
- `-OutputPath` (string): CSV export location

## Requirements
- PowerShell 5.1+
- Asset CSV must include `PurchaseDate` and `Cost` columns
