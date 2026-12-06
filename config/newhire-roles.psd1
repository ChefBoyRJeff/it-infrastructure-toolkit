# Role-based access for NewHire-ProvisioningAutomation.ps1 (M9).
# A new hire gets exactly the groups listed for their role: access is decided here, reviewed in pull requests,
# and never copied from another person's account (copying a manager's groups also copies their admin access).
#
# These values match the temporary test OU used for the M9 live tests in the Larkspur home domain.
# For another domain, copy this file to newhire-roles.local.psd1 (gitignored) and pass -RoleConfigPath.
@{
    UpnSuffix = 'ad.larkspur.home.arpa'
    UserOU    = 'OU=Toolkit-Test,DC=ad,DC=larkspur,DC=home,DC=arpa'

    Roles     = @{
        Dispatcher = @{
            Department = 'Operations'
            Title      = 'Dispatcher'
            Groups     = @('GG-Toolkit-AllStaff', 'GG-Toolkit-Dispatch')
        }
        Analyst    = @{
            Department = 'Finance'
            Title      = 'Financial Analyst'
            Groups     = @('GG-Toolkit-AllStaff')
        }
    }
}
