# AssetLifecycle_PowerQuery.pq

A Power Query (M) script for Excel that reads an asset inventory CSV and adds each asset's age, a lifecycle stage and a warranty status. I built it as a lightweight alternative to an asset management platform, using Excel, which most offices already have. Its output is the input for [AssetForecast-Export.ps1](AssetForecast-Export.README.md).

Status: the original version, kept as a reference. Not rebuilt or tested: the PC I test on doesn't have Excel desktop.

## Usage
1. In Excel, go to Data > Get Data > Launch Power Query Editor.
2. Open the Advanced Editor and paste in the script.
3. Change the `File.Contents("AssetInventory.csv")` line to the path of your inventory CSV.
4. Load the query as a table.

## Input
The CSV needs exactly these 8 columns, in this order: `AssetTag, AssetType, PurchaseDate, WarrantyExpiration, AssignedUser, Location, Status, Cost`. The script reads it as Windows-1252 text.

## What it adds
| Column | Rule |
|---|---|
| `AgeYears` | Days since the purchase date, divided by 365 |
| `LifecycleStage` | Year 0-1 (New), Year 1-3 (Active), Year 3-5 (Aging), Year 5+ (Refresh Due) |
| `WarrantyStatus` | Expired, Expiring Soon (under 90 days) or Active |

## Problems I found reading the code
I haven't run it in Excel, so these come from reading it against Microsoft's Power Query M documentation:
- `AgeYears` subtracts a date (`PurchaseDate`) from a datetime (`DateTime.LocalNow()`). M doesn't allow subtracting different date and time types; it raises an error. The same goes for the warranty comparison, because M's comparison operators need both sides to be the same kind of value. So as written, these columns most likely show errors. The fix would be `Date.From(DateTime.LocalNow())` in both places.
- The column count is fixed at 8, so a CSV with an extra column loses it.

## Requirements
Excel with Power Query (Excel 2016 or later, or Microsoft 365).
