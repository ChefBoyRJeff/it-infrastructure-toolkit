// Power Query M script for IT Asset Lifecycle Tracking
// Import into Excel via Data > Get Data > Launch Power Query Editor > Advanced Editor

let
    Source = Csv.Document(File.Contents("AssetInventory.csv"), [Delimiter=",", Columns=8, Encoding=1252]),
    PromotedHeaders = Table.PromoteHeaders(Source, [PromoteAllScalars=true]),
    ChangedTypes = Table.TransformColumnTypes(PromotedHeaders, {
        {"AssetTag", type text},
        {"AssetType", type text},
        {"PurchaseDate", type date},
        {"WarrantyExpiration", type date},
        {"AssignedUser", type text},
        {"Location", type text},
        {"Status", type text},
        {"Cost", Currency.Type}
    }),

    // Calculate age in years from purchase date
    AddAgeColumn = Table.AddColumn(ChangedTypes, "AgeYears",
        each Duration.TotalDays(DateTime.LocalNow() - [PurchaseDate]) / 365, type number),

    // Bucket assets into 5-year lifecycle stages
    AddLifecycleStage = Table.AddColumn(AddAgeColumn, "LifecycleStage",
        each if [AgeYears] < 1 then "Year 0-1 (New)"
        else if [AgeYears] < 3 then "Year 1-3 (Active)"
        else if [AgeYears] < 5 then "Year 3-5 (Aging)"
        else "Year 5+ (Refresh Due)", type text),

    // Flag assets nearing or past warranty expiration
    AddWarrantyFlag = Table.AddColumn(AddLifecycleStage, "WarrantyStatus",
        each if [WarrantyExpiration] < DateTime.LocalNow() then "Expired"
        else if Duration.TotalDays([WarrantyExpiration] - DateTime.LocalNow()) < 90 then "Expiring Soon"
        else "Active", type text),

    SortedRows = Table.Sort(AddWarrantyFlag, {{"LifecycleStage", Order.Ascending}})
in
    SortedRows