# M12: Microsoft Graph is mocked (tests/StandIns.ps1); these tests never reach a tenant.
BeforeAll {
    # Values the mocks read live in one global table: a mock body runs in the script under test, where $script: means
    # that script, not this file. AfterAll removes it.
    $global:TkM12 = @{}
    . (Join-Path $PSScriptRoot 'StandIns.ps1')
    Add-StandIns
    Import-Module (Join-Path $PSScriptRoot '../modules/ToolkitCommon/ToolkitCommon.psd1') -Force
    $script:sut = Join-Path $PSScriptRoot '../M365-LicenseUsageReport.ps1'
    $global:TkM12.now = (Get-Date).ToUniversalTime()
    $global:TkM12.e3 = '00000000-0000-0000-0000-0000000000e3'
    $global:TkM12.p1 = '00000000-0000-0000-0000-0000000000a1'
    function Sku($id, $name, $enabled, $consumed) {
        [pscustomobject]@{ SkuId = $id; SkuPartNumber = $name; ConsumedUnits = $consumed; CapabilityStatus = 'Enabled'
            PrepaidUnits = [pscustomobject]@{ Enabled = $enabled } }
    }
    # Graph returns UTC timestamps; days are counted back from now.
    function U($upn, [bool]$enabled, $skus, $successDaysAgo, $createdDaysAgo, $attemptDaysAgo, $nonInteractiveDaysAgo) {
        $d = { param($n) if ($null -ne $n) { [datetime]::SpecifyKind($global:TkM12.now.AddDays(-$n), 'Utc') } else { $null } }
        [pscustomobject]@{
            DisplayName = $upn; UserPrincipalName = "$upn@example.test"; AccountEnabled = $enabled; UserType = 'Member'
            CreatedDateTime  = & $d $createdDaysAgo
            AssignedLicenses = @($skus | ForEach-Object { [pscustomobject]@{ SkuId = $_ } })
            SignInActivity   = [pscustomobject]@{
                LastSuccessfulSignInDateTime     = & $d $successDaysAgo
                LastSignInDateTime               = & $d $attemptDaysAgo
                LastNonInteractiveSignInDateTime = & $d $nonInteractiveDaysAgo
            }
        }
    }
}
AfterAll { Remove-StandIns; Remove-Module ToolkitCommon -ErrorAction SilentlyContinue; Remove-Variable TkM12 -Scope Global -ErrorAction SilentlyContinue }

Describe 'M365-LicenseUsageReport' {
    BeforeEach {
        Mock Assert-ToolkitModule {}
        Mock Connect-ToolkitGraph { 'existing session reused' }
        Mock Get-MgSubscribedSku { Sku $global:TkM12.e3 'ENTERPRISEPACK' 10 7; Sku $global:TkM12.p1 'AAD_PREMIUM' 5 5 }
        $script:csv = Join-Path $TestDrive 'users.csv'
        $script:sum = Join-Path $TestDrive 'summary.csv'
        $script:log = Join-Path $TestDrive 'run.log'
        Remove-Item $script:csv, $script:sum -ErrorAction SilentlyContinue
        $script:run = @{ OutputPath = $script:csv; SummaryPath = $script:sum; LogPath = $script:log; InformationAction = 'Ignore' }
    }

    It 'gives every licensed user a status and skips unlicensed users' {
        Mock Get-MgUser {
            U 'active' $true @($global:TkM12.e3) 3 400
            U 'stale' $true @($global:TkM12.e3, $global:TkM12.p1) 120 400
            U 'disabled' $false @($global:TkM12.e3) 2 400
            U 'never.old' $true @($global:TkM12.e3) $null 200
            U 'never.new' $true @($global:TkM12.e3) $null 5
            U 'nolicense' $true @() 200 400
        }
        $r = & $script:sut -InactiveDays 60 @script:run
        @($r).Count | Should -Be 5
        ($r | Where-Object DisplayName -EQ 'active').Status | Should -Be 'Active'
        ($r | Where-Object DisplayName -EQ 'stale').Status | Should -Be 'Inactive'
        ($r | Where-Object DisplayName -EQ 'stale').DaysSinceSignIn | Should -Be 120
        ($r | Where-Object DisplayName -EQ 'stale').Licenses | Should -Be 'AAD_PREMIUM;ENTERPRISEPACK'
        ($r | Where-Object DisplayName -EQ 'disabled').Status | Should -Be 'Disabled'
        ($r | Where-Object DisplayName -EQ 'never.old').Status | Should -Be 'NeverSignedIn'
        ($r | Where-Object DisplayName -EQ 'never.new').Status | Should -Be 'New'
        @($r | Where-Object Flagged).DisplayName | Sort-Object | Should -Be @('disabled', 'never.old', 'stale')
        $r.DisplayName | Should -Not -Contain 'nolicense'
        @(Import-Csv $script:csv).Count | Should -Be 5
    }

    It 'counts purchased, unassigned and flagged licenses per SKU' {
        Mock Get-MgUser {
            U 'stale' $true @($global:TkM12.e3, $global:TkM12.p1) 120 400
            U 'disabled' $false @($global:TkM12.e3) 2 400
            U 'active' $true @($global:TkM12.e3) 1 400
        }
        & $script:sut @script:run | Out-Null
        $s = Import-Csv $script:sum
        $e3row = $s | Where-Object Sku -EQ 'ENTERPRISEPACK'
        $e3row.Purchased | Should -Be 10
        $e3row.Assigned | Should -Be 7
        $e3row.Unassigned | Should -Be 3
        $e3row.OnFlaggedAccounts | Should -Be 2
        ($s | Where-Object Sku -EQ 'AAD_PREMIUM').OnFlaggedAccounts | Should -Be 1
        Get-Content $script:log -Raw | Should -Match 'SKU ENTERPRISEPACK: purchased 10, assigned 7, unassigned 3, on flagged accounts 2'
    }

    It 'falls back to the latest sign-in attempt when there is no successful sign-in on record' {
        Mock Get-MgUser {
            U 'attempts.recent' $true @($global:TkM12.e3) $null 400 90 10
            U 'attempts.old' $true @($global:TkM12.e3) $null 400 200 100
        }
        $r = & $script:sut -InactiveDays 60 @script:run
        $recent = $r | Where-Object DisplayName -EQ 'attempts.recent'
        $recent.Status | Should -Be 'Active'
        $recent.LastSignInSource | Should -Be 'LastAttempt'
        $recent.DaysSinceSignIn | Should -Be 10
        ($r | Where-Object DisplayName -EQ 'attempts.old').Status | Should -Be 'Inactive'
    }

    It 'reads timestamps that arrive as ISO 8601 strings' {
        Mock Get-MgUser {
            $u = U 'text.dates' $true @($global:TkM12.e3) $null 400
            $u.SignInActivity.LastSuccessfulSignInDateTime = $global:TkM12.now.AddDays(-75).ToString('yyyy-MM-ddTHH:mm:ssZ')
            $u
        }
        $r = & $script:sut -InactiveDays 60 @script:run
        $r.Status | Should -Be 'Inactive'
        $r.DaysSinceSignIn | Should -Be 75
    }

    It 'asks for AuditLog.Read.All and signInActivity only when sign-in data is used' {
        Mock Get-MgUser {}
        & $script:sut @script:run | Out-Null
        Should -Invoke Connect-ToolkitGraph -Times 1 -Exactly -ParameterFilter { $Scopes -contains 'AuditLog.Read.All' -and $Scopes -contains 'LicenseAssignment.Read.All' }
        Should -Invoke Get-MgUser -Times 1 -Exactly -ParameterFilter { $All -and $Property -contains 'signInActivity' }
    }

    It 'with -NoSignInActivity flags disabled accounts only and does not ask for sign-in data' {
        Mock Get-MgUser {
            U 'disabled' $false @($global:TkM12.e3) $null 400
            U 'unknown' $true @($global:TkM12.e3) $null 400
        }
        $r = & $script:sut -NoSignInActivity @script:run
        ($r | Where-Object DisplayName -EQ 'disabled').Status | Should -Be 'Disabled'
        ($r | Where-Object DisplayName -EQ 'unknown').Status | Should -Be 'NotChecked'
        ($r | Where-Object DisplayName -EQ 'unknown').Flagged | Should -BeFalse
        Should -Invoke Connect-ToolkitGraph -ParameterFilter { $Scopes -notcontains 'AuditLog.Read.All' }
        Should -Invoke Get-MgUser -ParameterFilter { $Property -notcontains 'signInActivity' }
    }

    It 'stops with a -NoSignInActivity hint and writes nothing when Graph refuses sign-in data' {
        Mock Get-MgUser { throw 'Neither tenant is B2C or tenant does not have premium license' }
        { & $script:sut @script:run } | Should -Throw '*Reading users failed, no report written*rerun with -NoSignInActivity*'
        Test-Path $script:csv | Should -BeFalse
        Test-Path $script:sum | Should -BeFalse
        Get-Content $script:log -Raw | Should -Match '"level":"Error"'
    }

    It 'stops and writes nothing when the license SKUs cannot be read' {
        Mock Get-MgSubscribedSku { throw 'Insufficient privileges to complete the operation.' }
        Mock Get-MgUser {}
        { & $script:sut @script:run } | Should -Throw '*Reading license SKUs failed, no report written*'
        Should -Invoke Get-MgUser -Times 0
        Test-Path $script:sum | Should -BeFalse
    }

    It 'stops when the Graph sign-in fails' {
        Mock Connect-ToolkitGraph { throw 'User canceled authentication.' }
        { & $script:sut @script:run } | Should -Throw '*Graph sign-in failed, no report written: User canceled authentication.*'
    }

    It 'rejects a threshold under 7 days and an output folder that does not exist' {
        { & $script:sut -InactiveDays 3 @script:run } | Should -Throw '*3*'
        Mock Get-MgUser {}
        { & $script:sut -OutputPath (Join-Path $TestDrive 'nope/u.csv') -SummaryPath $script:sum -LogPath $script:log } | Should -Throw '*does not exist*'
        Should -Invoke Connect-ToolkitGraph -Times 0
    }
}
