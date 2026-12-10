# M12: Microsoft Graph is mocked (tests/StandIns.ps1); these tests never reach a tenant.
BeforeAll {
    # Values the mocks read live in one global table: a mock body runs in the script under test, where $script: means
    # that script, not this file. AfterAll removes it.
    $global:TkM12 = @{}
    . (Join-Path $PSScriptRoot 'StandIns.ps1')
    Add-StandIns
    Import-Module (Join-Path $PSScriptRoot '../modules/ToolkitCommon/ToolkitCommon.psd1') -Force
    $script:sut = Join-Path $PSScriptRoot '../Intune-DeviceComplianceReport.ps1'
    $global:TkM12.now = (Get-Date).ToUniversalTime()
    function D($name, $state, $syncDaysAgo) {
        [pscustomobject]@{
            DeviceName = $name; UserPrincipalName = "$name@example.test"; ComplianceState = $state
            OperatingSystem = 'Windows'; OsVersion = '10.0.26100.1'; ManagementAgent = 'mdm'
            LastSyncDateTime = if ($null -ne $syncDaysAgo) { [datetime]::SpecifyKind($global:TkM12.now.AddDays(-$syncDaysAgo), 'Utc') } else { [datetime]::MinValue }
        }
    }
}
AfterAll { Remove-StandIns; Remove-Module ToolkitCommon -ErrorAction SilentlyContinue; Remove-Variable TkM12 -Scope Global -ErrorAction SilentlyContinue }

Describe 'Intune-DeviceComplianceReport' {
    BeforeEach {
        Mock Assert-ToolkitModule {}
        Mock Connect-ToolkitGraph { 'existing session reused' }
        $script:csv = Join-Path $TestDrive 'devices.csv'
        $script:log = Join-Path $TestDrive 'run.log'
        Remove-Item $script:csv -ErrorAction SilentlyContinue
        $script:run = @{ OutputPath = $script:csv; LogPath = $script:log; InformationAction = 'Ignore' }
    }

    It 'maps every documented compliance state and does not call grace period non-compliant' {
        Mock Get-MgDeviceManagementManagedDevice {
            D 'ok' 'compliant' 1
            D 'bad' 'noncompliant' 1
            D 'grace' 'inGracePeriod' 1
            D 'sccm' 'configManager' 1
            D 'clash' 'conflict' 1
            D 'broke' 'error' 1
            D 'new' 'unknown' 1
        }
        & $script:sut @script:run | Out-Null
        $rows = Import-Csv $script:csv
        $map = @{}; $rows | ForEach-Object { $map[$_.DeviceName] = $_.Status }
        $map.ok | Should -Be 'Compliant'
        $map.bad | Should -Be 'NonCompliant'
        $map.grace | Should -Be 'InGracePeriod'
        $map.sccm | Should -Be 'ConfigMgr'
        $map.clash | Should -Be 'NeedsReview'
        $map.broke | Should -Be 'NeedsReview'
        $map.new | Should -Be 'Unknown'
    }

    It 'flags stale and never-synced devices even when they last reported compliant' {
        Mock Get-MgDeviceManagementManagedDevice {
            D 'fresh' 'compliant' 2
            D 'old' 'compliant' 45
            D 'never' 'compliant' $null
        }
        $r = & $script:sut -StaleDays 30 @script:run
        @($r).DeviceName | Sort-Object | Should -Be @('never', 'old')
        ($r | Where-Object DeviceName -EQ 'old').DaysSinceSync | Should -Be 45
        ($r | Where-Object DeviceName -EQ 'never').LastSyncUtc | Should -BeNullOrEmpty
        Get-Content $script:log -Raw | Should -Match 'Read 3 device\(s\): Compliant=3; 2 stale; 2 need attention'
    }

    It 'returns only devices that need attention but writes all of them to the CSV' {
        Mock Get-MgDeviceManagementManagedDevice {
            D 'ok' 'compliant' 1
            D 'grace' 'inGracePeriod' 1
            D 'bad' 'noncompliant' 1
            D 'clash' 'conflict' 1
        }
        $r = & $script:sut @script:run
        @($r).DeviceName | Sort-Object | Should -Be @('bad', 'clash')
        @(Import-Csv $script:csv).Count | Should -Be 4
        (Import-Csv $script:csv)[0].NeedsAttention | Should -Be 'True'
    }

    It 'counts an undocumented state as Unknown and warns instead of dropping the device' {
        Mock Get-MgDeviceManagementManagedDevice { D 'odd' 'somethingNew' 1 }
        $r = & $script:sut @script:run -WarningAction SilentlyContinue
        (Import-Csv $script:csv).Status | Should -Be 'Unknown'
        Get-Content $script:log -Raw | Should -Match 'does not know, counted as Unknown: somethingNew'
    }

    It 'asks Graph for every device with only the properties it uses' {
        Mock Get-MgDeviceManagementManagedDevice {}
        & $script:sut @script:run -WarningAction SilentlyContinue | Out-Null
        Should -Invoke Connect-ToolkitGraph -ParameterFilter { $Scopes -contains 'DeviceManagementManagedDevices.Read.All' }
        Should -Invoke Get-MgDeviceManagementManagedDevice -Times 1 -Exactly -ParameterFilter {
            $All -and $Property -contains 'complianceState' -and $Property -contains 'lastSyncDateTime'
        }
        Test-Path $script:csv | Should -BeFalse
    }

    It 'stops and writes nothing when Graph refuses the request' {
        Mock Get-MgDeviceManagementManagedDevice { throw 'Forbidden: no Intune license' }
        { & $script:sut @script:run } | Should -Throw '*Reading managed devices failed, no report written: Forbidden*'
        Test-Path $script:csv | Should -BeFalse
        Get-Content $script:log -Raw | Should -Match '"level":"Error"'
    }

    It 'rejects -StaleDays outside 1 to 365' {
        { & $script:sut -StaleDays 0 @script:run } | Should -Throw
        { & $script:sut -StaleDays 400 @script:run } | Should -Throw
    }
}
