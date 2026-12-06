# PSScriptAnalyzer settings (M9). All default rules run; errors and warnings fail the checks.
# Only the hardened scripts are analyzed (the list is in scripts/Invoke-ToolkitChecks.ps1): the other scripts in this
# repository have not been hardened yet and would fail on Write-Host and similar rules.
@{
    Severity = @('Error', 'Warning')
}
