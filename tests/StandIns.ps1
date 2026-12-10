# Stand-in commands for the tests (M9; Get-HotFix and New-Object -ComObject added in M10; Graph and SharePoint in M12). Every AD, CIM, event log
# and hotfix command the scripts call is replaced by a global function with the same name and the parameters the
# scripts use, so Pester mocks behave the same everywhere: on Linux (GitHub) these commands do not exist at all, and on
# Windows the real AD cmdlets bind -Identity to typed objects, which would make ParameterFilter comparisons differ from
# Linux. A function takes precedence over a cmdlet of the same name, so the real cmdlets are never called. Each
# stand-in throws if a test forgets to mock it, and Remove-StandIns deletes them again.
function Add-StandIn([string]$Name, [string]$ParamBlock) {
    $body = "param($ParamBlock) throw 'stand-in $Name was called without a mock'"
    Set-Item -Path "function:global:$Name" -Value ([scriptblock]::Create($body))
}

function Add-StandIns {
    Add-StandIn 'Get-ADUser' '$Identity, $LDAPFilter, $Filter, $Properties, $SearchBase, $Server, $Credential'
    Add-StandIn 'Get-ADGroup' '$Identity, $LDAPFilter, $Server, $Credential'
    Add-StandIn 'Get-ADObject' '$LDAPFilter, $SearchBase, $SearchScope, $Server, $Credential'
    Add-StandIn 'Get-ADOrganizationalUnit' '$Identity, $Server, $Credential'
    Add-StandIn 'New-ADUser' '$Name, $DisplayName, $GivenName, $Surname, $SamAccountName, $UserPrincipalName, $Department, $Title, $Manager, $Path, $AccountPassword, $Enabled, $ChangePasswordAtLogon, [switch]$PassThru, $Server, $Credential'
    Add-StandIn 'Set-ADUser' '$Identity, $ChangePasswordAtLogon, $Server, $Credential'
    Add-StandIn 'Add-ADGroupMember' '$Identity, $Members, $Server, $Credential'
    Add-StandIn 'Remove-ADUser' '$Identity, [switch]$Confirm, $Server, $Credential'
    Add-StandIn 'Get-CimInstance' '$ClassName, $Filter, $ComputerName'
    Add-StandIn 'Get-WinEvent' '$FilterHashtable, $MaxEvents, $ComputerName'
    Add-StandIn 'Get-HotFix' '$Id, $ComputerName, $Credential'
    # M12: Microsoft Graph and SharePoint Online commands
    Add-StandIn 'Get-MgContext' ''
    Add-StandIn 'Connect-MgGraph' '[string[]]$Scopes, [switch]$NoWelcome'
    Add-StandIn 'Get-MgUser' '[switch]$All, [string[]]$Property'
    Add-StandIn 'Get-MgSubscribedSku' '[switch]$All'
    Add-StandIn 'Get-MgDeviceManagementManagedDevice' '[switch]$All, [string[]]$Property'
    Add-StandIn 'Connect-SPOService' '$Url'
    Add-StandIn 'Get-SPOUser' '$Site, $Limit'
    Add-StandIn 'Get-SPOSiteGroup' '$Site'
}

function Add-NewObjectStandIn {
    # M10: New-Object -ComObject exists only on Windows, so on Linux Pester cannot mock it. This stand-in accepts
    # -ComObject (a test must mock that call) and passes every other call to the real New-Object unchanged.
    $body = 'param([Parameter(Position = 0)][string]$TypeName, [Parameter(Position = 1)][object[]]$ArgumentList, [string]$ComObject)
        if ($ComObject) { throw "stand-in New-Object -ComObject $ComObject was called without a mock" }
        $a = @{ TypeName = $TypeName }
        if ($ArgumentList) { $a.ArgumentList = $ArgumentList }
        $o = Microsoft.PowerShell.Utility\New-Object @a
        , $o   # the comma stops PowerShell unrolling a new (empty) collection into nothing'
    Set-Item -Path 'function:global:New-Object' -Value ([scriptblock]::Create($body))
}

function Remove-StandIns {
    # Removes only functions this file created (their body names them as stand-ins), never a real command.
    $names = 'Get-ADUser', 'Get-ADGroup', 'Get-ADObject', 'Get-ADOrganizationalUnit', 'New-ADUser', 'Set-ADUser',
    'Add-ADGroupMember', 'Remove-ADUser', 'Get-CimInstance', 'Get-WinEvent', 'Get-HotFix', 'New-Object',
    'Get-MgContext', 'Connect-MgGraph', 'Get-MgUser', 'Get-MgSubscribedSku', 'Get-MgDeviceManagementManagedDevice',
    'Connect-SPOService', 'Get-SPOUser', 'Get-SPOSiteGroup'
    foreach ($n in $names) {
        $f = Get-Command -Name $n -CommandType Function -ErrorAction SilentlyContinue
        if ($f -and $f.Definition -like '*stand-in*') { Remove-Item -Path "function:$n" }   # "function:global:x" does not remove
    }
}
