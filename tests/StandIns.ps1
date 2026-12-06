# Stand-in commands for the tests (M9). Every AD, CIM and event log command the scripts call is replaced by a global
# function with the same name and the parameters the scripts use, so Pester mocks behave the same everywhere:
# on Linux (GitHub) these commands do not exist at all, and on Windows the real AD cmdlets bind -Identity to typed
# objects, which would make ParameterFilter comparisons differ from Linux. A function takes precedence over a cmdlet
# of the same name, so the real cmdlets are never called. Each stand-in throws if a test forgets to mock it, and
# Remove-StandIns deletes them again.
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
}

function Remove-StandIns {
    # Removes only functions this file created (their body names them as stand-ins), never a real command.
    $names = 'Get-ADUser', 'Get-ADGroup', 'Get-ADObject', 'Get-ADOrganizationalUnit', 'New-ADUser', 'Set-ADUser',
    'Add-ADGroupMember', 'Remove-ADUser', 'Get-CimInstance', 'Get-WinEvent'
    foreach ($n in $names) {
        $f = Get-Command -Name $n -CommandType Function -ErrorAction SilentlyContinue
        if ($f -and $f.Definition -like '*stand-in*') { Remove-Item -Path "function:$n" }   # "function:global:x" does not remove
    }
}
