BeforeAll {
    . (Join-Path $PSScriptRoot 'StandIns.ps1')
    Add-StandIns
    Import-Module (Join-Path $PSScriptRoot '../modules/ToolkitCommon/ToolkitCommon.psd1') -Force
    $script:sut = Join-Path $PSScriptRoot '../NewHire-ProvisioningAutomation.ps1'
    $script:cfg = Join-Path $TestDrive 'roles.psd1'
    Set-Content -Path $script:cfg -Value @'
@{
    UpnSuffix = 'example.test'
    UserOU    = 'OU=New,DC=example,DC=test'
    Roles     = @{
        Dispatcher = @{ Department = 'Operations'; Title = 'Dispatcher'; Groups = @('GG-All', 'GG-Dispatch') }
    }
}
'@
}
AfterAll { Remove-StandIns; Remove-Module ToolkitCommon -ErrorAction SilentlyContinue }

Describe 'NewHire-ProvisioningAutomation' {
    BeforeEach {
        $script:log = Join-Path $TestDrive 'run.log'
        Remove-Item $script:log -ErrorAction SilentlyContinue
        $script:base = @{
            FirstName = 'Ana'; LastName = 'Reyes'; Role = 'Dispatcher'; Manager = 'boss'
            RoleConfigPath = $script:cfg; LogPath = $script:log; InformationAction = 'Ignore'; WarningAction = 'SilentlyContinue'
        }
        Mock Assert-ToolkitModule {}
        Mock Get-ADUser -ParameterFilter { $LDAPFilter -eq '(sAMAccountName=boss)' } {
            [pscustomobject]@{ SamAccountName = 'boss'; DistinguishedName = 'CN=Boss,OU=Staff,DC=example,DC=test' }
        }
        Mock Get-ADUser -ParameterFilter { $Identity -and $Properties -contains 'pwdLastSet' } { [pscustomobject]@{ pwdLastSet = 0 } }
        Mock Get-ADUser -ParameterFilter { -not $Identity -and $LDAPFilter -ne '(sAMAccountName=boss)' } {}   # no such account
        Mock Set-ADUser {}
        Mock Get-ADGroup { [pscustomobject]@{ Name = 'g' } }
        Mock Get-ADOrganizationalUnit { [pscustomobject]@{ Name = 'New' } }
        Mock Get-ADObject {}
        Mock New-ADUser { [pscustomobject]@{ DistinguishedName = "CN=$Name,$Path" } }
        Mock Add-ADGroupMember {}
        Mock Remove-ADUser {}
        Mock Invoke-Command {}
    }

    It 'creates a disabled user with the role''s groups and a random password' {
        $r = & $script:sut @base
        $r.SamAccountName | Should -Be 'ana.reyes'
        $r.UserPrincipalName | Should -Be 'ana.reyes@example.test'
        $r.Groups | Should -Be @('GG-All', 'GG-Dispatch')
        $r.Enabled | Should -BeFalse
        $r.PasswordShown | Should -BeFalse
        Should -Invoke New-ADUser -Times 1 -Exactly -ParameterFilter {
            $Enabled -eq $false -and $ChangePasswordAtLogon -eq $true -and $AccountPassword -is [securestring] -and
            $AccountPassword.Length -eq 24 -and $Path -eq 'OU=New,DC=example,DC=test' -and $Department -eq 'Operations' -and
            $Manager -eq 'CN=Boss,OU=Staff,DC=example,DC=test'
        }
        Should -Invoke Add-ADGroupMember -Times 2 -Exactly
        Should -Invoke Remove-ADUser -Times 0 -Exactly
    }

    It 'sets must-change-password again and reads it back (m9-01)' {
        & $script:sut @base | Out-Null
        Should -Invoke Set-ADUser -Times 1 -Exactly -ParameterFilter { $Identity -eq 'CN=Ana Reyes,OU=New,DC=example,DC=test' -and $ChangePasswordAtLogon -eq $true }
        Should -Invoke Get-ADUser -Times 1 -Exactly -ParameterFilter { $Identity -eq 'CN=Ana Reyes,OU=New,DC=example,DC=test' -and $Properties -contains 'pwdLastSet' }
        Get-Content $script:log -Raw | Should -Match 'pwdLastSet 0'
    }

    It 'rolls back when must-change-password does not stick, before adding any group' {
        Mock Get-ADUser -ParameterFilter { $Identity -and $Properties -contains 'pwdLastSet' } { [pscustomobject]@{ pwdLastSet = 134410522135518731 } }
        { & $script:sut @base } | Should -Throw "*account rolled back: 'must change password at next logon' did not stick (pwdLastSet is 134410522135518731, expected 0)*"
        Should -Invoke Add-ADGroupMember -Times 0 -Exactly
        Should -Invoke Remove-ADUser -Times 1 -Exactly
    }

    It 'never looks at the manager''s group memberships' {
        & $script:sut @base | Out-Null
        Should -Invoke Get-ADUser -Times 0 -Exactly -ParameterFilter { $Properties -contains 'MemberOf' }
    }

    It 'creates the account enabled only with -Enable' {
        (& $script:sut @base -Enable).Enabled | Should -BeTrue
        Should -Invoke New-ADUser -Times 1 -Exactly -ParameterFilter { $Enabled -eq $true }
    }

    It 'never writes the password to the log or the output' {
        $r = & $script:sut @base
        ($r | ConvertTo-Json) | Should -Not -Match 'Password"\s*:\s*"'
        Get-Content $script:log -Raw | Should -Not -Match 'AccountPassword|System.Security.SecureString'
    }

    It 'changes nothing with -WhatIf, after running the real pre-flight' {
        $r = & $script:sut @base -WhatIf
        $r | Should -BeNullOrEmpty
        Should -Invoke Get-ADGroup -Times 2 -Exactly
        Should -Invoke New-ADUser -Times 0 -Exactly
        Should -Invoke Add-ADGroupMember -Times 0 -Exactly
    }

    It 'stops before creating anything when the account already exists' {
        Mock Get-ADUser -ParameterFilter { $LDAPFilter -eq '(sAMAccountName=ana.reyes)' } { [pscustomobject]@{ SamAccountName = 'ana.reyes' } }
        { & $script:sut @base } | Should -Throw "*nothing was created*sAMAccountName 'ana.reyes' already exists*"
        Should -Invoke New-ADUser -Times 0 -Exactly
    }

    It 'reports every pre-flight problem at once: manager and group missing' {
        Mock Get-ADUser -ParameterFilter { $LDAPFilter -eq '(sAMAccountName=boss)' } {}
        Mock Get-ADGroup -ParameterFilter { $LDAPFilter -eq '(sAMAccountName=GG-Dispatch)' } {}
        { & $script:sut @base } | Should -Throw "*manager 'boss' not found; group 'GG-Dispatch' not found*"
        Should -Invoke New-ADUser -Times 0 -Exactly
    }

    It 'stops when the OU cannot be read' {
        Mock Get-ADOrganizationalUnit { throw 'Directory object not found' }
        { & $script:sut @base } | Should -Throw "*OU 'OU=New,DC=example,DC=test' not found or not readable*"
        Should -Invoke New-ADUser -Times 0 -Exactly
    }

    It 'rejects an unknown role and lists the valid ones' {
        { & $script:sut @base -Role 'Pilot' } | Should -Throw "*Unknown role 'Pilot'*Dispatcher*"
    }

    It 'rolls the account back when a group add fails' {
        Mock Add-ADGroupMember -ParameterFilter { $Identity -eq 'GG-Dispatch' } { throw 'Insufficient access rights' }
        { & $script:sut @base } | Should -Throw '*Provisioning failed, account rolled back: Insufficient access rights*'
        Should -Invoke Remove-ADUser -Times 1 -Exactly -ParameterFilter { $Identity -eq 'CN=Ana Reyes,OU=New,DC=example,DC=test' }
        Get-Content $script:log -Raw | Should -Match 'Rollback: deleted'
    }

    It 'says to delete by hand when the rollback also fails' {
        Mock Add-ADGroupMember { throw 'Insufficient access rights' }
        Mock Remove-ADUser { throw 'Access is denied' }
        { & $script:sut @base } | Should -Throw '*rollback also failed: delete CN=Ana Reyes,OU=New,DC=example,DC=test by hand*'
    }

    It 'builds a plain 20-character-max name from accented and long names' {
        $r = & $script:sut @base -FirstName 'José' -LastName "O'Connor-Vandermeer"
        $r.SamAccountName | Should -Be 'jose.oconnorvanderme'
        $r.SamAccountName.Length | Should -BeLessOrEqual 20
    }

    It 'escapes LDAP special characters from the role file in lookups' {
        $odd = Join-Path $TestDrive 'odd.psd1'
        (Get-Content $script:cfg -Raw) -replace "'GG-Dispatch'", "'GG-D*(x)'" | Set-Content $odd
        & $script:sut @base -RoleConfigPath $odd -WhatIf | Out-Null
        Should -Invoke Get-ADGroup -Times 1 -Exactly -ParameterFilter { $LDAPFilter -eq '(sAMAccountName=GG-D\2a\28x\29)' }
    }

    It 'uses -SamAccountName when the generated name is taken' {
        $r = & $script:sut @base -SamAccountName 'ana.reyes2'
        $r.SamAccountName | Should -Be 'ana.reyes2'
        $r.UserPrincipalName | Should -Be 'ana.reyes2@example.test'
    }

    It 'rejects names with characters that are not letters' {
        { & $script:sut @base -FirstName 'Ana*' } | Should -Throw
        { & $script:sut @base -LastName 'Reyes)(' } | Should -Throw
    }

    It 'passes -Server and -Credential to every AD call' {
        $cred = [pscredential]::new('LARK\t', (New-Object securestring))
        & $script:sut @base -Server 'dc1' -Credential $cred | Out-Null
        foreach ($c in 'Get-ADUser', 'Get-ADGroup', 'Get-ADOrganizationalUnit', 'New-ADUser', 'Set-ADUser', 'Add-ADGroupMember') {
            Should -Invoke $c -Times 0 -Exactly -ParameterFilter { $Server -ne 'dc1' -or $Credential.UserName -ne 'LARK\t' }
        }
    }

    It 'starts a delta sync only when -SyncServer is given, and a sync failure does not undo the account' {
        & $script:sut @base | Out-Null
        Should -Invoke Invoke-Command -Times 0 -Exactly
        Mock Invoke-Command { throw 'cannot connect' }
        $r = & $script:sut @base -SyncServer 'sync01'
        $r.SyncStarted | Should -BeFalse
        Should -Invoke Remove-ADUser -Times 0 -Exactly
    }
}
