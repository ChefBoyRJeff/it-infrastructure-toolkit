# AssetForecast-Export.ps1

Counts how many assets are due for refresh in each of the next few years, and what they originally cost, from an asset inventory CSV. It's meant for refresh budget conversations when there's no asset management platform. It reads the raw inventory, or the table from the [Power Query workbook](AssetLifecycle_PowerQuery.README.md). Rebuilt in December 2026 and compared with the original on my Windows PC.

## Usage
```powershell
.\AssetForecast-Export.ps1 -InputPath .\AssetInventory.csv
.\AssetForecast-Export.ps1 -InputPath .\AssetInventory.csv -ForecastYears 5 -RefreshYears 4 -OutputPath .\output\forecast.csv
```
Rows go to the pipeline and to the CSV. Progress goes to the information stream (`-InformationAction Ignore` hides it). A JSON-lines log goes to `<temp>\it-toolkit-logs\` unless `-LogPath` is given.

## How it counts
Every asset is due `-RefreshYears` after its purchase date (5 by default) and lands in one period:

| Period | Rule |
|---|---|
| `Overdue` | Its refresh date was in an earlier year. This is the backlog still waiting to be replaced |
| This year and the next `-ForecastYears` years | Its refresh date falls in that calendar year |
| (not reported) | Due after the forecast; only counted in the log |

There's one row per period, even when nothing is due, so a year with nothing due shows 0 instead of disappearing. `PurchaseCost` is the sum of what the assets originally cost, not what replacing them will cost. Assets whose `Status` is `Retired` or `Disposed` are left out by default.

## Parameters
| Parameter | Default | Notes |
|---|---|---|
| `-InputPath` | required | Needs `PurchaseDate` and `Cost` columns; `AssetTag` and `Status` are used when present |
| `-ForecastYears` | 3 | 1 to 10. This year plus this many years |
| `-RefreshYears` | 5 | 1 to 15. Years from purchase to refresh |
| `-ExcludeStatus` | `Retired`, `Disposed` | Not case-sensitive. `@()` includes every asset |
| `-AsOf` | today | Reproduces an earlier report |
| `-SkipInvalidRows` | off | Writes the report even if some rows can't be read; they're logged as warnings |
| `-OutputPath` | `.\AssetRefreshForecast_<yyyyMMdd>.csv` | Folder must exist |
| `-LogPath` | `<temp>\it-toolkit-logs\AssetForecast-Export_<yyyyMMdd>.log` | JSON lines |

Dates can be `yyyy-MM-dd` or `M/d/yyyy` (with or without a time), and costs can include `$` and thousands separators.

## What changed from the original
| Original | Now | Why |
|---|---|---|
| Assets already past five years were never counted | They're in an `Overdue` row | The backlog is the part most worth budgeting for |
| A missing file or column wrote a forecast of all zeros | It stops with an error and writes nothing | All zeros reads as "nothing due" |
| A blank date reused the previous row's date | It stops, naming the line and asset tag | The asset was counted in the wrong year with no warning |
| `$1,200.00` left the cost empty | Read as 1200.00 | That's how Excel usually saves money |
| Retired and disposed assets were counted | Left out by default | They won't be replaced |
| Refresh age fixed at 5 years | `-RefreshYears` | Servers and laptops usually have different cycles |

## Tested
- 14 mocked Pester tests (`tests/AssetForecast-Export.Tests.ps1`), with synthetic inventories in a temporary folder. The original script fails all 14.
- On my Windows PC on 12-10-2026 ([m11-01](evidence/m11-01-asset-forecast.txt)): the full checks (78 tests passed, PSScriptAnalyzer clean), then the original and the rebuilt script on the same synthetic 11-asset inventory. The original reported 7 assets, including the retired one, and missed the 2 overdue ones; the rebuilt one reported the 2 overdue assets and left out the retired and disposed ones. Then both on four broken inputs: the original wrote a report every time, including all zeros for a missing file and, for a blank date, a 2026 count of 2 when only one row had a date; the rebuilt one stopped on the first three and read the `$1,200.00` cost correctly.
- Not tested: a real inventory. Everything so far is synthetic data.

## Requirements
PowerShell 7.2 or later. No modules.
