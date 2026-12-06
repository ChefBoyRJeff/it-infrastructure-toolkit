BeforeAll {
    . (Join-Path $PSScriptRoot 'StandIns.ps1')
    Add-StandIns
    Import-Module (Join-Path $PSScriptRoot '../modules/ToolkitCommon/ToolkitCommon.psd1') -Force
    $script:sut = Join-Path $PSScriptRoot '../Get-EndpointDiagnosticSnapshot.ps1'
    $script:here = if ($env:COMPUTERNAME) { $env:COMPUTERNAME } else { 'TESTHOST' }
}
AfterAll { Remove-StandIns; Remove-Module ToolkitCommon -ErrorAction SilentlyContinue }

Describe 'Get-EndpointDiagnosticSnapshot' {
    BeforeEach {
        $script:savedName = $env:COMPUTERNAME
        $env:COMPUTERNAME = $script:here
        $script:out = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:out | Out-Null
        $script:log = Join-Path $TestDrive 'run.log'
        $script:common = @{ OutputDirectory = $script:out; LogPath = $script:log; InformationAction = 'Ignore'; WarningAction = 'SilentlyContinue' }

        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_OperatingSystem' } {
            [pscustomobject]@{ LastBootUpTime = (Get-Date).AddHours(-50); TotalVisibleMemorySize = 16777216; FreePhysicalMemory = 4194304 }
        }
        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_LogicalDisk' } {
            [pscustomobject]@{ DeviceID = 'C:'; Size = 100GB; FreeSpace = 25GB }
        }
        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_Service' } {
            [pscustomobject]@{ Name = 'Spooler'; DisplayName = 'Print Spooler'; State = 'Stopped'; ExitCode = 1067 }
            [pscustomobject]@{ Name = 'TrigSvc'; DisplayName = 'Trigger service'; State = 'Stopped'; ExitCode = 0 }
        }
        Mock Test-Path -ParameterFilter { $LiteralPath -like 'HKLM:*' } { $LiteralPath -like '*\TrigSvc\TriggerInfo' }
        Mock Invoke-Command { throw 'Invoke-Command must not be called for this computer' }
        Mock Get-WinEvent {
            [pscustomobject]@{ TimeCreated = (Get-Date).AddHours(-1); Id = 7031; ProviderName = 'Service Control Manager'; LevelDisplayName = 'Error'; Message = "The Print Spooler service terminated unexpectedly.`r`nMore detail" }
        }
    }
    AfterEach { $env:COMPUTERNAME = $script:savedName }

    It 'collects every section locally and writes JSON' {
        $r = & $script:sut @common
        $r.Reachable | Should -BeTrue
        $r.UptimeHours | Should -BeGreaterOrEqual 49.9
        $r.Memory.FreePercent | Should -Be 25
        $r.Disks[0].FreePercent | Should -Be 25
        $r.StoppedAutoServices.Count | Should -Be 2
        ($r.StoppedAutoServices | Where-Object Name -EQ 'TrigSvc').TriggerStart | Should -BeTrue
        ($r.StoppedAutoServices | Where-Object Name -EQ 'Spooler').TriggerStart | Should -BeFalse
        $r.SystemErrors[0].Message | Should -Be 'The Print Spooler service terminated unexpectedly.'
        @($r.Errors).Count | Should -Be 0
        $json = Get-ChildItem $script:out -Filter 'DiagnosticSnapshot_*.json'
        @($json).Count | Should -Be 1
        (Get-Content $json.FullName -Raw | ConvertFrom-Json).Memory.TotalGB | Should -Be 16
        Should -Invoke Invoke-Command -Times 0 -Exactly
    }

    It 'asks for automatic services that are not running and System errors in the window' {
        & $script:sut @common -EventHours 6 -MaxEvents 3 | Out-Null
        Should -Invoke Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_Service' -and $Filter -eq "StartMode='Auto' AND State<>'Running'" } -Times 1 -Exactly
        Should -Invoke Get-WinEvent -Times 1 -Exactly -ParameterFilter {
            $FilterHashtable.LogName -eq 'System' -and ($FilterHashtable.Level -join ',') -eq '1,2' -and $MaxEvents -eq 3 -and
            $FilterHashtable.StartTime -gt (Get-Date).AddHours(-6.1) -and $FilterHashtable.StartTime -lt (Get-Date).AddHours(-5.9)
        }
    }

    It 'treats "no events found" as an empty list, not an error' {
        Mock Get-WinEvent {
            $e = [Management.Automation.ErrorRecord]::new([Exception]::new('No events were found that match the specified selection criteria.'),
                'NoMatchingEventsFound,Microsoft.PowerShell.Commands.GetWinEventCommand', 'ObjectNotFound', $null)
            throw $e
        }
        $r = & $script:sut @common
        $r.SystemErrors.Count | Should -Be 0
        @($r.Errors).Count | Should -Be 0
    }

    It 'keeps the other sections when one fails, and records why' {
        Mock Get-WinEvent { throw 'Access is denied.' }
        $r = & $script:sut @common
        $r.Disks.Count | Should -Be 1
        $r.StoppedAutoServices.Count | Should -Be 2
        @($r.Errors) | Should -Be @('events: Access is denied.')
    }

    It 'runs remote computers through one WinRM call with the credential' {
        Mock Invoke-Command {
            [pscustomobject]@{ ComputerName = 'HV01'; Reachable = $true; Disks = @(); StoppedAutoServices = @(); SystemErrors = @(); Errors = @(); PSComputerName = 'hv01'; RunspaceId = [guid]::NewGuid() }
        }
        $cred = [pscredential]::new('LARK\t', (New-Object securestring))
        $r = & $script:sut @common -ComputerName 'lark-hv01.example.test' -Credential $cred
        Should -Invoke Invoke-Command -Times 1 -Exactly -ParameterFilter {
            $ComputerName -eq 'lark-hv01.example.test' -and $Credential.UserName -eq 'LARK\t' -and $ArgumentList[0] -eq 24
        }
        $r.Reachable | Should -BeTrue
        $r.PSObject.Properties.Name | Should -Not -Contain 'RunspaceId'
        Should -Invoke Get-CimInstance -Times 0 -Exactly
    }

    It 'reports an unreachable computer with the reason and carries on with the next one' {
        Mock Invoke-Command { throw 'WinRM cannot complete the operation.' }
        $r = & $script:sut @common -ComputerName 'down.example.test', $script:here
        $r.Count | Should -Be 2
        $r[0].Reachable | Should -BeFalse
        $r[0].Errors[0] | Should -Be 'connect: WinRM cannot complete the operation.'
        $r[1].Reachable | Should -BeTrue
        @(Get-ChildItem $script:out -Filter '*.json').Count | Should -Be 2
        Get-Content $script:log -Raw | Should -Match 'down.example.test unreachable'
    }

    It 'rejects an output folder that does not exist' {
        { & $script:sut -OutputDirectory (Join-Path $TestDrive 'missing') -LogPath $script:log } | Should -Throw '*does not exist*'
    }
}
