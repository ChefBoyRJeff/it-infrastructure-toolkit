@{
    RootModule        = 'ToolkitCommon.psm1'
    ModuleVersion     = '1.1.0'
    GUID              = 'b6d7a0f2-3c4e-4f5a-9b1c-2d8e7f6a5b40'
    Author            = 'Jeffrey Jones'
    Description       = 'Shared logging, module check, password, date and Graph sign-in helpers for the it-infrastructure-toolkit scripts.'
    PowerShellVersion = '7.2'
    FunctionsToExport = @('Write-ToolkitLog', 'Get-ToolkitLogPath', 'Assert-ToolkitModule', 'New-ToolkitPassword', 'ConvertTo-ToolkitUtcDate', 'Connect-ToolkitGraph')
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
