BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '../modules/ToolkitCommon/ToolkitCommon.psd1') -Force
    $script:sut = Join-Path $PSScriptRoot '../AssetForecast-Export.ps1'
    # Every test runs as of 06-15-2026, so the forecast years are 2026 to 2029 with the default -ForecastYears 3.
    $script:asOf = [datetime]::new(2026, 6, 15)
    function New-Inventory([string[]]$Lines, [string]$Header = 'AssetTag,AssetType,PurchaseDate,WarrantyExpiration,AssignedUser,Location,Status,Cost') {
        $path = Join-Path $TestDrive ("inv{0}.csv" -f [guid]::NewGuid().ToString('N').Substring(0, 8))
        Set-Content -LiteralPath $path -Value (@($Header) + $Lines) -Encoding utf8
        $path
    }
    function Invoke-Forecast([string]$InputPath, [hashtable]$Extra = @{}) {
        & $script:sut -InputPath $InputPath -AsOf $script:asOf -OutputPath $script:csv -LogPath $script:log -InformationAction Ignore -WarningAction SilentlyContinue @Extra
    }
}
AfterAll { Remove-Module ToolkitCommon -ErrorAction SilentlyContinue }

Describe 'AssetForecast-Export' {
    BeforeEach {
        $script:csv = Join-Path $TestDrive 'out.csv'
        $script:log = Join-Path $TestDrive 'run.log'
        Remove-Item $script:csv, $script:log -ErrorAction SilentlyContinue
    }

    It 'puts each asset in the year its refresh falls in, with one row per year even when nothing is due' {
        $inv = New-Inventory @(
            'A1,Laptop,2021-01-10,,u,HQ,Active,1000'
            'A2,Laptop,2021-12-31,,u,HQ,Active,500'
            'A3,Desktop,2023-03-01,,u,HQ,Active,800'
            'A4,Server,2024-07-04,,u,HQ,Active,9000'
        )
        $r = Invoke-Forecast $inv
        $r.Period | Should -Be @('Overdue', '2026', '2027', '2028', '2029')
        ($r | Where-Object Period -EQ '2026').AssetsDue | Should -Be 2
        ($r | Where-Object Period -EQ '2026').PurchaseCost | Should -Be 1500
        ($r | Where-Object Period -EQ '2027').AssetsDue | Should -Be 0
        ($r | Where-Object Period -EQ '2027').PurchaseCost | Should -Be 0
        ($r | Where-Object Period -EQ '2028').AssetsDue | Should -Be 1
        ($r | Where-Object Period -EQ '2029').PurchaseCost | Should -Be 9000
        @(Import-Csv $script:csv).Count | Should -Be 5
    }

    It 'counts assets already past their refresh date as Overdue instead of dropping them' {
        $inv = New-Inventory @(
            'OLD1,Laptop,2019-05-01,,u,HQ,Active,700'
            'OLD2,Laptop,2020-12-31,,u,HQ,Active,300'
            'NEW1,Laptop,2026-01-01,,u,HQ,Active,1200'
        )
        $r = Invoke-Forecast $inv
        ($r | Where-Object Period -EQ 'Overdue').AssetsDue | Should -Be 2
        ($r | Where-Object Period -EQ 'Overdue').PurchaseCost | Should -Be 1000
        ($r | Measure-Object AssetsDue -Sum).Sum | Should -Be 2
        Get-Content $script:log -Raw | Should -Match '2 in the report \(2 overdue\), 1 due after 2029'
    }

    It 'reads costs with a dollar sign and thousands separators' {
        $inv = New-Inventory @('A1,Laptop,2021-02-01,,u,HQ,Active,"$1,200.50"', 'A2,Laptop,2021-03-01,,u,HQ,Active,"2,000"')
        $r = Invoke-Forecast $inv
        ($r | Where-Object Period -EQ '2026').PurchaseCost | Should -Be 3200.50
    }

    It 'reads month/day/year dates the way Excel usually saves them' {
        $inv = New-Inventory @('A1,Laptop,3/1/2022,,u,HQ,Active,100', 'A2,Laptop,12/31/2022 0:00,,u,HQ,Active,100')
        $r = Invoke-Forecast $inv
        ($r | Where-Object Period -EQ '2027').AssetsDue | Should -Be 2
    }

    It 'leaves out retired and disposed assets, matching status case-insensitively' {
        $inv = New-Inventory @(
            'A1,Laptop,2021-02-01,,u,HQ,Active,100'
            'A2,Laptop,2021-02-01,,u,HQ,retired,100'
            'A3,Laptop,2021-02-01,,u,HQ,Disposed,100'
        )
        $r = Invoke-Forecast $inv
        ($r | Where-Object Period -EQ '2026').AssetsDue | Should -Be 1
        Get-Content $script:log -Raw | Should -Match '2 excluded by status'
    }

    It 'includes every status when -ExcludeStatus is empty' {
        $inv = New-Inventory @('A1,Laptop,2021-02-01,,u,HQ,Retired,100', 'A2,Laptop,2021-02-01,,u,HQ,Active,100')
        $r = Invoke-Forecast $inv @{ ExcludeStatus = @() }
        ($r | Where-Object Period -EQ '2026').AssetsDue | Should -Be 2
    }

    It 'uses -RefreshYears and -ForecastYears' {
        $inv = New-Inventory @('A1,Laptop,2022-02-01,,u,HQ,Active,100')
        $r = Invoke-Forecast $inv @{ RefreshYears = 4; ForecastYears = 1 }
        $r.Period | Should -Be @('Overdue', '2026', '2027')
        ($r | Where-Object Period -EQ '2026').AssetsDue | Should -Be 1
    }

    It 'works without AssetTag and Status columns' {
        $inv = New-Inventory -Header 'PurchaseDate,Cost' -Lines @('2021-02-01,100')
        $r = Invoke-Forecast $inv
        ($r | Where-Object Period -EQ '2026').AssetsDue | Should -Be 1
    }

    It 'stops with no report when the input file does not exist' {
        { Invoke-Forecast (Join-Path $TestDrive 'nope.csv') } | Should -Throw '*Input file not found*'
        Test-Path $script:csv | Should -BeFalse
    }

    It 'stops with no report and names the column when PurchaseDate or Cost is missing' {
        $inv = New-Inventory -Header 'AssetTag,PurchaseDt,Cost' -Lines @('A1,2021-02-01,100')
        { Invoke-Forecast $inv } | Should -Throw '*Missing column(s)*PurchaseDate*'
        Test-Path $script:csv | Should -BeFalse
    }

    It 'stops with no report when the file has no assets' {
        $inv = New-Inventory -Lines @()
        { Invoke-Forecast $inv } | Should -Throw '*No assets*'
        Test-Path $script:csv | Should -BeFalse
    }

    It 'stops with no report on a row it cannot read, naming the line and asset' {
        $inv = New-Inventory @('A1,Laptop,2021-02-01,,u,HQ,Active,100', 'A2,Laptop,,,u,HQ,Active,100', 'A3,Laptop,2021-02-01,,u,HQ,Active,n/a')
        { Invoke-Forecast $inv } | Should -Throw "*2 of 3 row(s)*line 3 (A2)*PurchaseDate ''*"
        Test-Path $script:csv | Should -BeFalse
        Get-Content $script:log -Raw | Should -Match "line 4 \(A3\): can't read Cost 'n/a'"
    }

    It 'writes the report without the unreadable rows when -SkipInvalidRows is set' {
        $inv = New-Inventory @('A1,Laptop,2021-02-01,,u,HQ,Active,100', 'A2,Laptop,31/12/2021,,u,HQ,Active,100')
        $r = Invoke-Forecast $inv @{ SkipInvalidRows = $true }
        ($r | Where-Object Period -EQ '2026').AssetsDue | Should -Be 1
        Get-Content $script:log -Raw | Should -Match '1 skipped as unreadable'
        Test-Path $script:csv | Should -BeTrue
    }

    It 'refuses an output folder that does not exist' {
        $inv = New-Inventory @('A1,Laptop,2021-02-01,,u,HQ,Active,100')
        { & $script:sut -InputPath $inv -AsOf $script:asOf -OutputPath (Join-Path $TestDrive 'missing/out.csv') -LogPath $script:log -InformationAction Ignore } |
            Should -Throw '*folder for -OutputPath does not exist*'
    }
}
