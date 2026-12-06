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
