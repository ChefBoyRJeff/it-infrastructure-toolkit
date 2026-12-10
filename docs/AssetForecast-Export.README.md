# AssetForecast-Export.ps1

Takes the processed asset CSV from the [Power Query workbook](AssetLifecycle_PowerQuery.README.md) and counts how many assets turn five years old in each of the next few years, with their total purchase cost. It's meant for refresh budget conversations when there's no asset management platform.

Status: the original version. It hasn't been rebuilt or tested, and it's one of the next two scripts I plan to rebuild.

## Usage
```powershell
.\AssetForecast-Export.ps1 -InputPath .\AssetInventory_Processed.csv -ForecastYears 3
```
The forecast goes to a CSV and is printed as a table.

## Parameters
| Parameter | Default | Notes |
|---|---|---|
| `-InputPath` | required | The processed asset CSV. It needs `PurchaseDate` and `Cost` columns |
| `-ForecastYears` | 3 | The report covers this year plus this many years, so 3 gives 4 rows |
| `-OutputPath` | `.\AssetRefreshForecast_<yyyyMMdd>.csv` | |

## How it counts
Every asset is due for refresh five years after its purchase date; that's fixed in the code. An asset counts in the calendar year its fifth anniversary falls in. The cost column is the sum of the original purchase cost, not what the replacement would cost.

## Problems I found reading the code
These come from reading the code, not from a test run:
- An asset that passed five years before this year is never counted. The oldest backlog, the part most worth budgeting for, doesn't show up at all.
- Errors don't stop it. A missing input file, a missing `PurchaseDate` column or a blank date prints errors, and then it still writes a forecast, with zeros for whatever it couldn't read. A forecast of all zeros looks like "nothing due".
- `Cost` has to be a plain number. With a value like `$1,200.00`, the cost column comes out empty for that year.

## Requirements
PowerShell 5.1 or later. No modules.
