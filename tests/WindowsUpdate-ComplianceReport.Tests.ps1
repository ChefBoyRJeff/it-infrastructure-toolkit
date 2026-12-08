BeforeAll {
    . (Join-Path $PSScriptRoot 'StandIns.ps1')
    Add-StandIns
    Add-NewObjectStandIn
    Import-Module (Join-Path $PSScriptRoot '../modules/ToolkitCommon/ToolkitCommon.psd1') -Force
    $script:sut = Join-Path $PSScriptRoot '../WindowsUpdate-ComplianceReport.ps1'
    $script:here = if ($env:COMPUTERNAME) { $env:COMPUTERNAME } else { 'TESTHOST' }

    function Get-UtcText([double]$DaysAgo) { (Get-Date).ToUniversalTime().AddDays(-$DaysAgo).ToString('yyyy-MM-ddTHH:mm:ss') + 'Z' }
    function New-Update([string]$Title, [string]$KB, [string[]]$Categories = @('Security Updates'), [bool]$BrowseOnly = $false) {
        [pscustomobject]@{ Title = $Title; KB = $KB; Categories = $Categories; Severity = ''; BrowseOnly = $BrowseOnly }
    }
    $script:wuDefinition = New-Update 'Security Intelligence Update for Microsoft Defender Antivirus - KB2267602' 'KB2267602' @('Definition Updates', 'Microsoft Defender Antivirus')

    # Mock bodies run inside the script under test, where $script: means that script's scope, so they read test data
    # through unqualified names (wu* prefix, never used in the script) found in this file's scope.

    # Facts as the collection returns them, for a computer that passes every rule (what lark-dc01 looked like in the
    # M10 probe: only a Defender definition update pending). Each test changes one thing.
    function New-Facts([hashtable]$Change = @{}) {
        $f = [ordered]@{
            ComputerName       = 'SRV01'
            CollectedAt        = Get-UtcText 0
            OsVersion          = 'Windows Server 2025 Standard 24H2 build 26100.1'
            LastOsUpdate       = (Get-Date).ToUniversalTime().Date.AddDays(-10).ToString('yyyy-MM-dd')
            LastOsUpdateId     = 'KB5000001'
            SearchOnline       = $false
            PendingUpdates     = @($wuDefinition)
            LastScanSuccessUtc = Get-UtcText 1
            History            = @([pscustomobject]@{ DateUtc = Get-UtcText 10; Title = '2026-11 Security Update (KB5000001)'; ResultCode = 2; HResult = '0x00000000' })
            CbsRebootPending   = $false
            WuRebootRequired   = $false
            PendingFileRenames = 0
            Errors             = @()
        }
        foreach ($k in $Change.Keys) { $f[$k] = $Change[$k] }
        [pscustomobject]$f
    }
}
AfterAll { Remove-StandIns; Remove-Module ToolkitCommon -ErrorAction SilentlyContinue }

Describe 'WindowsUpdate-ComplianceReport rules' {
    BeforeEach {
        $script:csv = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N')).csv"
        $script:log = Join-Path $TestDrive 'run.log'
        $script:common = @{ ComputerName = 'srv01.example.test'; OutputPath = $script:csv; LogPath = $script:log; InformationAction = 'Ignore'; WarningAction = 'SilentlyContinue' }
        $script:wuFacts = New-Facts
        Mock Invoke-Command { $wuFacts }
    }

    It 'is Compliant when only a definition update is pending' {
        $r = & $script:sut @common
        $r.Status | Should -Be 'Compliant'
        @($r.Reasons).Count | Should -Be 0
        $r.PendingRequired | Should -Be 0
        $r.PendingDefinition | Should -Be 1
        $r.PatchAgeDays | Should -Be 10
        $r.ScanAgeDays | Should -Be 1
        $r.RebootPending | Should -BeFalse
        $r.ScanSource | Should -Be 'Cached (last scan)'
    }

    It 'is NonCompliant when a required update is pending, and names it' {
        $script:wuFacts = New-Facts @{ PendingUpdates = @($wuDefinition, (New-Update '2026-12 Cumulative Update' 'KB5000002')) }
        $r = & $script:sut @common
        $r.Status | Should -Be 'NonCompliant'
        $r.PendingRequired | Should -Be 1
        $r.Reasons | Should -Be @('1 required update(s) pending: KB5000002')
    }

    It 'does not count optional (browse-only) updates' {
        $script:wuFacts = New-Facts @{ PendingUpdates = @((New-Update 'Preview update' 'KB5000003' @('Updates') $true)) }
        $r = & $script:sut @common
        $r.Status | Should -Be 'Compliant'
        $r.PendingOptional | Should -Be 1
    }

    It 'is NonCompliant when the newest OS update is older than the limit (old parameter name still works)' {
        $script:wuFacts = New-Facts @{ LastOsUpdate = (Get-Date).ToUniversalTime().Date.AddDays(-40).ToString('yyyy-MM-dd') }
        (& $script:sut @common).Status | Should -Be 'NonCompliant'
        $r = & $script:sut @common -StaleDaysThreshold 45
        $r.Status | Should -Be 'Compliant'
        $script:wuFacts = New-Facts @{ LastOsUpdate = (Get-Date).ToUniversalTime().Date.AddDays(-50).ToString('yyyy-MM-dd') }
        (& $script:sut @common -StaleDaysThreshold 45).Reasons | Should -Be @('newest OS update KB5000001 is 50 days old (limit 45)')
    }

    It 'treats an OS update exactly at the limit as current' {
        $script:wuFacts = New-Facts @{ LastOsUpdate = (Get-Date).ToUniversalTime().Date.AddDays(-35).ToString('yyyy-MM-dd') }
        $r = & $script:sut @common
        $r.PatchAgeDays | Should -Be 35
        $r.Status | Should -Be 'Compliant'
    }

    It 'reads facts that came back over WinRM (serialized), including empty lists, the same way' {
        $f = New-Facts @{ PendingUpdates = @(); History = @(); Errors = @() }
        $xml = Join-Path $TestDrive 'facts.xml'
        $f | Export-Clixml -Path $xml   # remoting uses the same serializer
        $script:wuFacts = Import-Clixml -Path $xml
        $r = & $script:sut @common
        $r.Status | Should -Be 'Compliant'
        $r.PendingDefinition | Should -Be 0
    }

    It 'is NonCompliant when the cached scan result is stale or missing' {
        $script:wuFacts = New-Facts @{ LastScanSuccessUtc = Get-UtcText 9 }
        (& $script:sut @common).Reasons | Should -Be @('last successful update scan 9 days ago (limit 7)')
        $script:wuFacts = New-Facts @{ LastScanSuccessUtc = $null }
        (& $script:sut @common).Reasons | Should -Be @('no successful update scan recorded')
    }

    It 'skips the scan-age rule with -OnlineScan and asks the computer to search online' {
        $script:wuFacts = New-Facts @{ LastScanSuccessUtc = Get-UtcText 30; SearchOnline = $true }
        $r = & $script:sut @common -OnlineScan
        $r.Status | Should -Be 'Compliant'
        $r.ScanSource | Should -Be 'Online (this run)'
        Should -Invoke Invoke-Command -Times 1 -Exactly -ParameterFilter { $ArgumentList[0] -eq $true -and $ArgumentList[1] -eq 200 }
    }

    It 'is NonCompliant when a reboot is pending, and says which key' {
        $script:wuFacts = New-Facts @{ CbsRebootPending = $true; PendingFileRenames = 62 }
        $r = & $script:sut @common
        $r.Status | Should -Be 'NonCompliant'
        $r.RebootPending | Should -BeTrue
        $r.Reasons | Should -Be @('reboot pending (Component Based Servicing)')
        $r.PendingFileRenames | Should -Be 62
    }

    It 'ignores a failed install that later succeeded (the lark-hv01 driver case) and old failures' {
        $script:wuFacts = New-Facts @{ History = @(
                [pscustomobject]@{ DateUtc = Get-UtcText 9.99; Title = 'Intel - SoftwareComponent - 1.46'; ResultCode = 2; HResult = '0x00000000' }
                [pscustomobject]@{ DateUtc = Get-UtcText 10; Title = 'Intel - SoftwareComponent - 1.46'; ResultCode = 4; HResult = '0x80240016' }
                [pscustomobject]@{ DateUtc = Get-UtcText 45; Title = 'Old failure'; ResultCode = 4; HResult = '0x80070005' }
            )
        }
        $r = & $script:sut @common
        $r.Status | Should -Be 'Compliant'
        $r.UnresolvedFailures | Should -Be 0
    }

    It 'is NonCompliant for a failed install with no later success, listed once with its HRESULT' {
        $script:wuFacts = New-Facts @{ History = @(
                [pscustomobject]@{ DateUtc = Get-UtcText 2; Title = '2026-12 Cumulative Update (KB5000002)'; ResultCode = 4; HResult = '0x800F0922' }
                [pscustomobject]@{ DateUtc = Get-UtcText 3; Title = '2026-12 Cumulative Update (KB5000002)'; ResultCode = 4; HResult = '0x800F0922' }
                [pscustomobject]@{ DateUtc = Get-UtcText 4; Title = '2026-12 Cumulative Update (KB5000002)'; ResultCode = 2; HResult = '0x00000000' }
            )
        }
        $r = & $script:sut @common
        $r.Status | Should -Be 'NonCompliant'
        $r.UnresolvedFailures | Should -Be 1
        $r.Reasons | Should -Be @('1 failed install(s) not resolved: 2026-12 Cumulative Update (KB5000002) (0x800F0922)')
    }

    It 'is Incomplete, not Compliant, when a fact could not be collected' {
        $script:wuFacts = New-Facts @{ PendingUpdates = $null; Errors = @('search: HRESULT 0x80072EE2: timeout') }
        $r = & $script:sut @common
        $r.Status | Should -Be 'Incomplete'
        $r.Reasons | Should -Be @('could not check: pending updates')
        $r.Errors | Should -Be @('search: HRESULT 0x80072EE2: timeout')
    }

    It 'stays NonCompliant when one rule fails and another fact is missing' {
        $script:wuFacts = New-Facts @{ CbsRebootPending = $true; History = $null; Errors = @('history: HRESULT 0x80070005: denied') }
        (& $script:sut @common).Status | Should -Be 'NonCompliant'
    }

    It 'reports every failed rule' {
        $script:wuFacts = New-Facts @{ CbsRebootPending = $true; LastScanSuccessUtc = Get-UtcText 20; PendingUpdates = @((New-Update 'CU' 'KB5000002')) }
        @((& $script:sut @common).Reasons).Count | Should -Be 3
    }
}

Describe 'WindowsUpdate-ComplianceReport connections, inputs and output' {
    BeforeEach {
        $script:csv = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N')).csv"
        $script:log = Join-Path $TestDrive 'run.log'
        $script:quiet = @{ OutputPath = $script:csv; LogPath = $script:log; InformationAction = 'Ignore'; WarningAction = 'SilentlyContinue' }
        Mock Invoke-Command { New-Facts @{ ComputerName = $ComputerName.Split('.')[0].ToUpper() } }
    }

    It 'makes one WinRM call per computer with the credential' {
        $cred = [pscredential]::new('LARK\t', (New-Object securestring))
        $r = & $script:sut @quiet -ComputerName 'a.example.test', 'b.example.test' -Credential $cred
        $r.Count | Should -Be 2
        Should -Invoke Invoke-Command -Times 2 -Exactly -ParameterFilter { $Credential.UserName -eq 'LARK\t' -and $ArgumentList[0] -eq $false }
    }

    It 'reports an unreachable computer with the WinRM reason and carries on' {
        Mock Invoke-Command -ParameterFilter { $ComputerName -eq 'down.example.test' } {
            throw [System.Management.Automation.Remoting.PSRemotingTransportException]::new('Connecting to remote server down.example.test failed with the following error message : The WinRM client cannot process the request because the server name cannot be resolved.')
        }
        $r = & $script:sut @quiet -ComputerName 'down.example.test', 'up.example.test'
        $r[0].Status | Should -Be 'Unreachable'
        $r[0].Reasons[0] | Should -BeLike '*server name cannot be resolved*'
        $r[1].Status | Should -Be 'Compliant'
        Get-Content $script:log -Raw | Should -Match 'down.example.test unreachable'
    }

    It 'reports Error, not Unreachable, when the connection worked but the collection failed' {
        Mock Invoke-Command { throw 'Exception calling "Search": something broke' }
        $r = & $script:sut @quiet -ComputerName 'x.example.test'
        $r.Status | Should -Be 'Error'
        $r.Reasons[0] | Should -BeLike '*something broke*'
    }

    It 'reads a list file: skips blank lines and comments, removes duplicates' {
        $list = Join-Path $TestDrive 'computers.txt'
        Set-Content -Path $list -Value @('# lab servers', 'a.example.test', '', '  b.example.test  ', 'A.EXAMPLE.TEST')
        $r = & $script:sut @quiet -ComputerListPath $list
        $r.Count | Should -Be 2
        Should -Invoke Invoke-Command -Times 1 -Exactly -ParameterFilter { $ComputerName -eq 'b.example.test' }
    }

    It 'rejects a missing or empty list file and a missing output folder' {
        { & $script:sut @quiet -ComputerListPath (Join-Path $TestDrive 'none.txt') } | Should -Throw '*not found*'
        $empty = Join-Path $TestDrive 'empty.txt'
        Set-Content -Path $empty -Value @('# nothing', '')
        { & $script:sut @quiet -ComputerListPath $empty } | Should -Throw '*has no computer names*'
        { & $script:sut -ComputerName 'a.example.test' -OutputPath (Join-Path $TestDrive 'missing/r.csv') -LogPath $script:log } | Should -Throw '*folder does not exist*'
        Should -Invoke Invoke-Command -Times 0 -Exactly
    }

    It 'writes a CSV row per computer and a JSON file with the update details' {
        Mock Invoke-Command { New-Facts @{ CbsRebootPending = $true; PendingUpdates = @($wuDefinition, (New-Update 'CU' 'KB5000002')) } }
        & $script:sut @quiet -ComputerName 'a.example.test' | Out-Null
        $rows = @(Import-Csv $script:csv)
        $rows.Count | Should -Be 1
        $rows[0].Status | Should -Be 'NonCompliant'
        $rows[0].Reasons | Should -Be '1 required update(s) pending: KB5000002; reboot pending (Component Based Servicing)'
        $rows[0].PSObject.Properties.Name | Should -Not -Contain 'PendingUpdates'
        $json = @(Get-Content ([IO.Path]::ChangeExtension($script:csv, '.json')) -Raw | ConvertFrom-Json)
        $json[0].PendingUpdates.Count | Should -Be 2
        $json[0].PendingUpdates[1].KB | Should -Be 'KB5000002'
    }

    It 'rejects limits outside the allowed range' {
        { & $script:sut @quiet -MaxPatchAgeDays 0 } | Should -Throw '*MaxPatchAgeDays*'
        { & $script:sut @quiet -MaxScanAgeDays 91 } | Should -Throw '*MaxScanAgeDays*'
    }
}

Describe 'WindowsUpdate-ComplianceReport collection on this computer' {
    BeforeEach {
        $script:savedName = $env:COMPUTERNAME
        $env:COMPUTERNAME = $script:here
        $script:csv = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N')).csv"
        $script:quiet = @{ OutputPath = $script:csv; LogPath = (Join-Path $TestDrive 'run.log'); InformationAction = 'Ignore'; WarningAction = 'SilentlyContinue' }
        Mock Invoke-Command { throw 'Invoke-Command must not be called for this computer' }
        Mock Get-ItemProperty -ParameterFilter { $Path -like '*Windows NT\CurrentVersion' } {
            [pscustomobject]@{ ProductName = 'Windows Server 2025 Standard'; DisplayVersion = '24H2'; CurrentBuild = '26100'; UBR = 33822 }
        }
        Mock Get-ItemProperty -ParameterFilter { $Name -eq 'PendingFileRenameOperations' } { [pscustomobject]@{ PendingFileRenameOperations = @('\??\C:\a', '', '\??\C:\b', '') } }
        Mock Test-Path -ParameterFilter { $LiteralPath -like 'HKLM:*' } { $LiteralPath -like '*Component Based Servicing\RebootPending' }
        Mock Get-HotFix {
            [pscustomobject]@{ HotFixID = 'KB5000001'; InstalledOn = (Get-Date).Date.AddDays(-12) }
            [pscustomobject]@{ HotFixID = 'KB5000000'; InstalledOn = (Get-Date).Date.AddDays(-40) }
            [pscustomobject]@{ HotFixID = 'KB4999999'; InstalledOn = $null }
        }
        $script:wuSearcher = [pscustomobject]@{ Online = $true }
        $wuSearcher | Add-Member -MemberType ScriptMethod -Name Search -Value {
            param($Criteria)
            if ($Criteria -ne "IsInstalled=0 and IsHidden=0 and Type='Software'") { throw "unexpected criteria $Criteria" }
            [pscustomobject]@{ ResultCode = 2; Updates = @(
                    [pscustomobject]@{ Title = 'Defender definitions'; Categories = @([pscustomobject]@{ Name = 'Definition Updates' }); KBArticleIDs = @('2267602'); MsrcSeverity = $null; BrowseOnly = $false }
                    [pscustomobject]@{ Title = 'CU'; Categories = @(); KBArticleIDs = @('5000002'); MsrcSeverity = 'Critical'; BrowseOnly = $false }
                )
            }
        }
        $wuSearcher | Add-Member -MemberType ScriptMethod -Name GetTotalHistoryCount -Value { 2 }
        $wuSearcher | Add-Member -MemberType ScriptMethod -Name QueryHistory -Value {
            param($Start, $Count)
            [pscustomobject]@{ Date = (Get-Date).ToUniversalTime().AddDays(-2); Operation = 1; Title = 'CU'; ResultCode = 4; HResult = -2146498530 }
            [pscustomobject]@{ Date = (Get-Date).ToUniversalTime().AddDays(-3); Operation = 2; Title = 'removed'; ResultCode = 2; HResult = 0 }
        }
        $script:wuSession = [pscustomobject]@{}
        $wuSession | Add-Member -MemberType ScriptMethod -Name CreateUpdateSearcher -Value { $wuSearcher }
        Mock New-Object -ParameterFilter { $ComObject -eq 'Microsoft.Update.Session' } { $wuSession }
        Mock New-Object -ParameterFilter { $ComObject -eq 'Microsoft.Update.AutoUpdate' } {
            [pscustomobject]@{ Results = [pscustomobject]@{ LastSearchSuccessDate = (Get-Date).ToUniversalTime().AddHours(-30) } }
        }
    }
    AfterEach { $env:COMPUTERNAME = $script:savedName }

    It 'collects every fact locally, without WinRM, and applies the rules' {
        $r = & $script:sut @quiet
        Should -Invoke Invoke-Command -Times 0 -Exactly
        $r.ComputerName | Should -Be $script:here
        $r.OsVersion | Should -Be 'Windows Server 2025 Standard 24H2 build 26100.33822'
        $r.LastOsUpdateId | Should -Be 'KB5000001'
        $r.PendingDefinition | Should -Be 1
        $r.PendingRequired | Should -Be 1
        $r.ScanAgeDays | Should -Be 1
        $r.RebootPending | Should -BeTrue
        $r.PendingFileRenames | Should -Be 2
        $r.UnresolvedFailures | Should -Be 1
        $r.FailedInstalls[0].HResult | Should -Be '0x800F081E'
        @($r.Errors).Count | Should -Be 0
        $r.Status | Should -Be 'NonCompliant'
        $wuSearcher.Online | Should -BeFalse
    }

    It 'treats the 1601-01-01 empty date as no scan recorded' {
        Mock New-Object -ParameterFilter { $ComObject -eq 'Microsoft.Update.AutoUpdate' } { [pscustomobject]@{ Results = [pscustomobject]@{ LastSearchSuccessDate = [datetime]'1601-01-01' } } }
        $r = & $script:sut @quiet
        $r.LastScanSuccessUtc | Should -BeNullOrEmpty
        $r.Reasons | Should -Contain 'no successful update scan recorded'
    }

    It 'keeps the other facts when Windows Update cannot be reached, and reports Incomplete' {
        Mock New-Object -ParameterFilter { $ComObject -eq 'Microsoft.Update.Session' } { throw [System.UnauthorizedAccessException]::new('Access is denied.') }
        Mock Test-Path -ParameterFilter { $LiteralPath -like 'HKLM:*' } { $false }
        $r = & $script:sut @quiet
        $r.Status | Should -Be 'Incomplete'
        $r.Errors | Should -Be @('wua: HRESULT 0x80070005: Access is denied.')
        $r.Reasons | Should -Be @('could not check: pending updates, install history')
        $r.LastOsUpdateId | Should -Be 'KB5000001'
    }
}
