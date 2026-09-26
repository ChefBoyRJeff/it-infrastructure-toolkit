# AssetLifecycle_PowerQuery.pq

A Power Query M script for Excel that ingests an asset inventory CSV and
calculates age, lifecycle stage, and warranty status for each asset.

## Why this exists
Built as a lightweight alternative to a centralized asset management platform,
providing 5-year lifecycle visibility using tools already available in most
organizations (Excel).

## Usage
1. In Excel, go to Data > Get Data > Launch Power Query Editor
2. Open Advanced Editor and paste in the script
3. Point the `File.Contents` line at your asset inventory CSV
4. Load the query as a table

## Expected input columns
`AssetTag, AssetType, PurchaseDate, WarrantyExpiration, AssignedUser, Location, Status, Cost`

## Requirements
- Excel with Power Query (Excel 2016+ or Microsoft 365)
