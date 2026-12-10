# M12: SharePoint Online is mocked (tests/StandIns.ps1); these tests never reach a tenant. The module check and
# import are mocked too, so the -UseWindowsPowerShell import is checked without the module being installed.
BeforeAll {
    # Values the mocks read live in one global table: a mock body runs in the script under test, where $script: means
    # that script, not this file. AfterAll removes it.
    $global:TkM12 = @{}
    . (Join-Path $PSScriptRoot 'StandIns.ps1')
    Add-StandIns
    Import-Module (Join-Path $PSScriptRoot '../modules/ToolkitCommon/ToolkitCommon.psd1') -Force
    $script:sut = Join-Path $PSScriptRoot '../SharePoint-BulkPermissionAudit.ps1'
    $global:TkM12.hr = 'https://contoso.sharepoint.com/sites/HR'
    $global:TkM12.fin = 'https://contoso.sharepoint.com/sites/Finance'
    function SU($login, $name, [bool]$admin = $false, [bool]$group = $false) {
        [pscustomobject]@{ LoginName = $login; DisplayName = $name; IsSiteAdmin = $admin; IsGroup = $group }
    }
    function SG($title, $roles, $users) { [pscustomobject]@{ Title = $title; Roles = $roles; Users = $users } }
}
AfterAll { Remove-StandIns; Remove-Module ToolkitCommon -ErrorAction SilentlyContinue; Remove-Variable TkM12 -Scope Global -ErrorAction SilentlyContinue }

Describe 'SharePoint-BulkPermissionAudit' {
    BeforeEach {
        $spo = 'Microsoft.Online.SharePoint.PowerShell'
        Mock Get-Module { [pscustomobject]@{ Name = $spo } } -ParameterFilter { $Name -eq $spo -and $ListAvailable }
        Mock Import-Module {} -ParameterFilter { $Name -eq $spo }
        Mock Connect-SPOService {}
        $script:csv = Join-Path $TestDrive 'audit.csv'
        $script:log = Join-Path $TestDrive 'run.log'
        Remove-Item $script:csv -ErrorAction SilentlyContinue
        $script:run = @{ OutputPath = $script:csv; LogPath = $script:log; InformationAction = 'Ignore' }
        Mock Get-SPOUser {
            SU 'i:0#.f|membership|admin@contoso.com' 'Site Admin' $true
            SU 'i:0#.f|membership|ann@contoso.com' 'Ann'
            SU 'i:0#.f|membership|guest_fabrikam.com#ext#@contoso.onmicrosoft.com' 'Guest Gary'
            SU 'c:0-.f|rolemanager|spo-grid-all-users/11111111-2222-3333-4444-555555555555' 'Everyone except external users' $false $true
            SU 'i:0#.f|membership|bob@contoso.com' 'Bob'
        } -ParameterFilter { $Site -eq $global:TkM12.hr }
        Mock Get-SPOSiteGroup {
            SG 'HR Owners' @('Full Control') @('i:0#.f|membership|ann@contoso.com')
            SG 'HR Members' @('Edit') @('i:0#.f|membership|guest_fabrikam.com#ext#@contoso.onmicrosoft.com', 'c:0-.f|rolemanager|spo-grid-all-users/11111111-2222-3333-4444-555555555555')
            SG 'HR Visitors' @('Read') @()
        } -ParameterFilter { $Site -eq $global:TkM12.hr }
    }

    It 'lists admins, group members with permission levels, and users in no group' {
        & $script:sut -SiteUrls $global:TkM12.hr @script:run | Out-Null
        $rows = Import-Csv $script:csv
        $rows.Count | Should -Be 5
        ($rows | Where-Object DisplayName -EQ 'Site Admin').Via | Should -Be 'SiteCollectionAdmin'
        ($rows | Where-Object DisplayName -EQ 'Ann').Access | Should -Be 'Full Control'
        ($rows | Where-Object DisplayName -EQ 'Ann').Via | Should -Be 'Group: HR Owners'
        ($rows | Where-Object DisplayName -EQ 'Bob').Via | Should -Be 'NotInAnyGroup'
    }

    It 'flags the everyone claim, guests and Full Control' {
        $r = & $script:sut -SiteUrls $global:TkM12.hr @script:run
        ($r | Where-Object Kind -EQ 'EveryoneExceptExternal').Broad | Should -BeTrue
        ($r | Where-Object Kind -EQ 'EveryoneExceptExternal').Access | Should -Be 'Edit'
        ($r | Where-Object DisplayName -EQ 'Guest Gary').External | Should -BeTrue
        ($r | Where-Object DisplayName -EQ 'Ann').HighPrivilege | Should -BeTrue
        ($r | Where-Object DisplayName -EQ 'Site Admin').HighPrivilege | Should -BeTrue
        $r.DisplayName | Should -Not -Contain 'Bob'
    }

    It 'recognizes the Everyone claim and SharePoint-only external users by login' {
        Mock Get-SPOUser { SU 'c:0(.s|true' 'Everyone' $false $true; SU 'i:0#.f|membership|urn:spo:guest#pat@example.org' 'Pat' }
        Mock Get-SPOSiteGroup { SG 'Visitors' @('Read') @('c:0(.s|true', 'i:0#.f|membership|urn:spo:guest#pat@example.org') }
        $r = & $script:sut -SiteUrls 'https://contoso.sharepoint.com/sites/Open' @script:run
        ($r | Where-Object Principal -EQ 'c:0(.s|true').Kind | Should -Be 'Everyone'
        ($r | Where-Object DisplayName -EQ 'Pat').Kind | Should -Be 'External'
    }

    It 'keeps going when one site fails and logs which one' {
        Mock Get-SPOUser { throw 'Access denied. You do not have permission to perform this action.' } -ParameterFilter { $Site -eq $global:TkM12.fin }
        & $script:sut -SiteUrls $global:TkM12.hr, $global:TkM12.fin @script:run -WarningAction SilentlyContinue | Out-Null
        (Import-Csv $script:csv).SiteUrl | Sort-Object -Unique | Should -Be $global:TkM12.hr
        $log = Get-Content $script:log -Raw
        $log | Should -Match 'Skipped https://contoso.sharepoint.com/sites/Finance : Access denied'
        $log | Should -Match '1 of 2 site\(s\) failed'
    }

    It 'stops without a report when every site fails' {
        Mock Get-SPOUser { throw 'No connection available.' } -ParameterFilter { $Site -eq $global:TkM12.fin }
        { & $script:sut -SiteUrls $global:TkM12.fin @script:run } | Should -Throw '*No site could be audited*Connect-SPOService*'
        Test-Path $script:csv | Should -BeFalse
    }

    It 'signs in only when -AdminUrl is given, and loads the module the way PowerShell 7 needs' {
        & $script:sut -SiteUrls $global:TkM12.hr @script:run | Out-Null
        Should -Invoke Connect-SPOService -Times 0
        & $script:sut -SiteUrls $global:TkM12.hr -AdminUrl 'https://contoso-admin.sharepoint.com' @script:run | Out-Null
        Should -Invoke Connect-SPOService -Times 1 -Exactly -ParameterFilter { $Url -eq 'https://contoso-admin.sharepoint.com' }
        Should -Invoke Import-Module -ParameterFilter { $Name -eq 'Microsoft.Online.SharePoint.PowerShell' -and $UseWindowsPowerShell }
    }

    It 'treats the same site with and without a trailing slash as one site' {
        & $script:sut -SiteUrls $global:TkM12.hr, "$($global:TkM12.hr)/" @script:run | Out-Null
        Should -Invoke Get-SPOUser -Times 1 -Exactly
        Should -Invoke Get-SPOUser -ParameterFilter { $Limit -eq 'All' }
    }

    It 'rejects a non-https site URL and an admin URL that is not the admin site' {
        { & $script:sut -SiteUrls 'http://contoso.sharepoint.com/sites/HR' @script:run } | Should -Throw '*absolute https*'
        { & $script:sut -SiteUrls $global:TkM12.hr -AdminUrl 'https://contoso.sharepoint.com' @script:run } | Should -Throw '*-admin.sharepoint*'
    }

    It 'stops when the module is not installed' {
        Mock Get-Module {} -ParameterFilter { $Name -eq 'Microsoft.Online.SharePoint.PowerShell' -and $ListAvailable }
        { & $script:sut -SiteUrls $global:TkM12.hr @script:run } | Should -Throw '*module is not installed*'
        Should -Invoke Get-SPOUser -Times 0
    }
}
