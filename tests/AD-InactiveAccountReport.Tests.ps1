BeforeAll {
    . (Join-Path $PSScriptRoot 'StandIns.ps1')
    Add-StandIns
    Import-Module (Join-Path $PSScriptRoot '../modules/ToolkitCommon/ToolkitCommon.psd1') -Force
    $script:sut = Join-Path $PSScriptRoot '../AD-InactiveAccountReport.ps1'
    $script:now = Get-Date
    function U($sam, $lastLogonDaysAgo, $createdDaysAgo) {
        [pscustomobject]@{
            Name              = $sam
            SamAccountName    = $sam
            mail              = $null
            LastLogonDate     = if ($null -ne $lastLogonDaysAgo) { $script:now.AddDays(-$lastLogonDaysAgo) } else { $null }
            whenCreated       = $script:now.AddDays(-$createdDaysAgo)
            PasswordLastSet   = $null
            DistinguishedName = "CN=$sam,OU=Test,DC=example,DC=test"
        }
    }
}
AfterAll { Remove-StandIns; Remove-Module ToolkitCommon -ErrorAction SilentlyContinue }

Describe 'AD-InactiveAccountReport' {
    BeforeEach {
        Mock Assert-ToolkitModule {}
        $script:csv = Join-Path $TestDrive 'out.csv'
        $script:log = Join-Path $TestDrive 'run.log'
        Remove-Item $script:csv -ErrorAction SilentlyContinue
    }

    It 'classifies inactive, never-logged-on and new accounts' {
        Mock Get-ADUser {
            U 'active' 5 400
            U 'stale' 120 400
            U 'never.old' $null 200
            U 'never.new' $null 3
        }
        $r = & $script:sut -DaysInactive 90 -OutputPath $script:csv -LogPath $script:log -InformationAction Ignore
        @($r).Count | Should -Be 2
        ($r | Where-Object SamAccountName -EQ 'stale').Status | Should -Be 'Inactive'
        ($r | Where-Object SamAccountName -EQ 'stale').DaysSinceLogon | Should -Be 120
        ($r | Where-Object SamAccountName -EQ 'never.old').Status | Should -Be 'NeverLoggedOn'
        $r.SamAccountName | Should -Not -Contain 'active'
        $r.SamAccountName | Should -Not -Contain 'never.new'
        @(Import-Csv $script:csv).Count | Should -Be 2
        Get-Content $script:log -Raw | Should -Match '4 enabled user\(s\): 1 inactive, 1 never logged on, 1 created after the cutoff'
    }

    It 'asks the DC for enabled users only and passes Server, Credential and SearchBase' {
        Mock Get-ADUser {}
        $cred = [pscredential]::new('LARK\t', (New-Object securestring))
        & $script:sut -Server 'dc1' -Credential $cred -SearchBase 'OU=X,DC=e,DC=t' -OutputPath $script:csv -LogPath $script:log -InformationAction Ignore
        Should -Invoke Get-ADUser -Times 1 -Exactly -ParameterFilter {
            $LDAPFilter -like '*!(userAccountControl:1.2.840.113556.1.4.803:=2)*' -and
            $Server -eq 'dc1' -and $Credential.UserName -eq 'LARK\t' -and $SearchBase -eq 'OU=X,DC=e,DC=t' -and
            $Properties -contains 'LastLogonDate' -and $Properties -contains 'whenCreated'
        }
    }

    It 'writes no CSV when nothing is stale' {
        Mock Get-ADUser { U 'active' 1 400 }
        $r = & $script:sut -OutputPath $script:csv -LogPath $script:log -InformationAction Ignore
        $r | Should -BeNullOrEmpty
        Test-Path $script:csv | Should -BeFalse
    }

    It 'fails instead of reporting nothing when AD cannot be queried' {
        Mock Get-ADUser { throw 'Unable to contact the server.' }
        { & $script:sut -OutputPath $script:csv -LogPath $script:log -InformationAction Ignore } |
            Should -Throw '*AD query failed, no report written: Unable to contact the server.*'
        Test-Path $script:csv | Should -BeFalse
        Get-Content $script:log -Raw | Should -Match '"level":"Error"'
    }

    It 'rejects a threshold under 15 days (LastLogonDate can lag 9 to 14 days)' {
        { & $script:sut -DaysInactive 14 -OutputPath $script:csv -LogPath $script:log } | Should -Throw '*14*'
    }

    It 'rejects an output folder that does not exist, before querying AD' {
        Mock Get-ADUser {}
        { & $script:sut -OutputPath (Join-Path $TestDrive 'nope/out.csv') -LogPath $script:log } | Should -Throw '*does not exist*'
        Should -Invoke Get-ADUser -Times 0
    }
}
