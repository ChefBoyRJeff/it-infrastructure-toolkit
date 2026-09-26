# NewHire-ProvisioningAutomation.ps1

Automates new-hire AD account creation, copies group memberships from a
specified manager as a baseline, and triggers Azure AD sync so the account
propagates to Microsoft 365/Intune.

## Why this exists
Manual onboarding is slow and error-prone. This reduces account setup to a
single parameterized command and ensures consistent group assignment.

## Usage
```powershell
.\NewHire-ProvisioningAutomation.ps1 -FirstName "Jane" -LastName "Smith" -Department "Finance" -Title "Analyst" -Manager "jdoe"
```

## Parameters
- `-FirstName`, `-LastName`, `-Department`, `-Title` (string, required)
- `-Manager` (string, required): SamAccountName used as the group-membership template
- `-OUPath` (string): target AD organizational unit

## Requirements
- ActiveDirectory PowerShell module
- Azure AD Connect sync server access (for the delta sync trigger)

## Note
Generates a temporary random password; adjust the password policy logic to
match your organization's standards before production use.
