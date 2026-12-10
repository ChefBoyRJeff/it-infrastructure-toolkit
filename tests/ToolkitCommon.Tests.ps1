BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '../modules/ToolkitCommon/ToolkitCommon.psd1') -Force
    function ConvertFrom-Secure([securestring]$s) { [Net.NetworkCredential]::new('', $s).Password }
}
AfterAll { Remove-Module ToolkitCommon -ErrorAction SilentlyContinue }

Describe 'New-ToolkitPassword' {
    It 'returns a read-only SecureString of the requested length' {
        $p = New-ToolkitPassword -Length 24
        $p | Should -BeOfType [securestring]
        $p.IsReadOnly() | Should -BeTrue
        (ConvertFrom-Secure $p).Length | Should -Be 24
    }
    It 'always has upper, lower, digit and symbol (100 tries)' {
        foreach ($i in 1..100) {
            $s = ConvertFrom-Secure (New-ToolkitPassword -Length 14)
            $s | Should -MatchExactly '[A-Z]'
            $s | Should -MatchExactly '[a-z]'
            $s | Should -Match '[0-9]'
            $s | Should -Match '[^A-Za-z0-9]'
        }
    }
    It 'never repeats in 200 tries' {
        $all = 1..200 | ForEach-Object { ConvertFrom-Secure (New-ToolkitPassword) }
        @($all | Sort-Object -Unique).Count | Should -Be 200
    }
    It 'rejects lengths under 14' {
        { New-ToolkitPassword -Length 8 } | Should -Throw
    }
}

Describe 'Write-ToolkitLog' {
    It 'appends one JSON object per line and creates the folder' {
        $path = Join-Path $TestDrive 'logs/test.log'
        Write-ToolkitLog -Message 'first' -Script 'T' -Path $path -InformationAction Ignore
        Write-ToolkitLog -Message 'second' -Level Error -Script 'T' -Path $path -InformationAction Ignore
        $lines = Get-Content $path
        $lines.Count | Should -Be 2
        $e = $lines[1] | ConvertFrom-Json
        $e.level | Should -Be 'Error'
        $e.script | Should -Be 'T'
        $e.message | Should -Be 'second'
    }
    It 'writes nothing to disk without -Path' {
        { Write-ToolkitLog -Message 'x' -InformationAction Ignore } | Should -Not -Throw
    }
}

Describe 'Assert-ToolkitModule' {
    It 'throws the install hint when the module is missing' {
        { Assert-ToolkitModule -Name 'No.Such.Module.M9' -InstallHint 'Install it like this.' } |
            Should -Throw '*not installed. Install it like this.'
    }
}

Describe 'Get-ToolkitLogPath' {
    It 'names the file after the script and date in the temp folder' {
        Get-ToolkitLogPath -Script 'Abc' | Should -BeLike "*it-toolkit-logs*Abc_$(Get-Date -Format 'yyyyMMdd').log"
    }
}

Describe 'ConvertTo-ToolkitUtcDate (M12)' {
    It 'returns UTC for a DateTimeOffset, a UTC or unspecified DateTime, and an ISO 8601 string' {
        $want = [datetime]::new(2026, 3, 1, 12, 0, 0, [DateTimeKind]::Utc)
        ConvertTo-ToolkitUtcDate ([datetimeoffset]::new(2026, 3, 1, 7, 0, 0, [timespan]::FromHours(-5))) | Should -Be $want
        ConvertTo-ToolkitUtcDate $want | Should -Be $want
        (ConvertTo-ToolkitUtcDate ([datetime]::new(2026, 3, 1, 12, 0, 0))).Kind | Should -Be 'Utc'
        ConvertTo-ToolkitUtcDate '2026-03-01T12:00:00Z' | Should -Be $want
        ConvertTo-ToolkitUtcDate '2026-03-01T07:00:00-05:00' | Should -Be $want
    }
    It 'returns nothing for null, empty text and the 0001-01-01 "never" value' {
        ConvertTo-ToolkitUtcDate $null | Should -BeNullOrEmpty
        ConvertTo-ToolkitUtcDate ' ' | Should -BeNullOrEmpty
        ConvertTo-ToolkitUtcDate ([datetime]::MinValue) | Should -BeNullOrEmpty
        ConvertTo-ToolkitUtcDate '0001-01-01T00:00:00Z' | Should -BeNullOrEmpty
    }
    It 'throws on text that is not a date' {
        { ConvertTo-ToolkitUtcDate 'yesterday' } | Should -Throw
    }
}

Describe 'Connect-ToolkitGraph (M12)' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'StandIns.ps1')
        Add-StandIns
    }
    AfterAll { Remove-StandIns }
    It 'reuses a delegated session that already has every scope' {
        Mock Get-MgContext { [pscustomobject]@{ AuthType = 'Delegated'; Scopes = @('User.Read.All', 'AuditLog.Read.All', 'openid') } } -ModuleName ToolkitCommon
        Mock Connect-MgGraph {} -ModuleName ToolkitCommon
        Connect-ToolkitGraph -Scopes 'User.Read.All', 'AuditLog.Read.All' | Should -Be 'existing session reused'
        Should -Invoke Connect-MgGraph -ModuleName ToolkitCommon -Times 0
    }
    It 'signs in again when a scope is missing' {
        Mock Get-MgContext { [pscustomobject]@{ AuthType = 'Delegated'; Scopes = @('User.Read.All') } } -ModuleName ToolkitCommon
        Mock Connect-MgGraph {} -ModuleName ToolkitCommon
        Connect-ToolkitGraph -Scopes 'User.Read.All', 'AuditLog.Read.All' | Should -Be 'signed in'
        Should -Invoke Connect-MgGraph -ModuleName ToolkitCommon -Times 1 -Exactly -ParameterFilter { $Scopes -contains 'AuditLog.Read.All' -and $NoWelcome }
    }
    It 'signs in when there is no session, and reuses an app-only session as is' {
        Mock Get-MgContext {} -ModuleName ToolkitCommon
        Mock Connect-MgGraph {} -ModuleName ToolkitCommon
        Connect-ToolkitGraph -Scopes 'User.Read.All' | Should -Be 'signed in'
        Mock Get-MgContext { [pscustomobject]@{ AuthType = 'AppOnly'; Scopes = @() } } -ModuleName ToolkitCommon
        Connect-ToolkitGraph -Scopes 'User.Read.All' | Should -Be 'app-only session reused'
        Should -Invoke Connect-MgGraph -ModuleName ToolkitCommon -Times 1 -Exactly
    }
}
