@{
    RootModule        = 'ADLab.Windows.psm1'
    ModuleVersion     = '0.1.0'
    GUID              = '3e8b1c54-9a27-4d6f-8b15-6c4e2a9f0d31'
    Author            = 'active-directory-lab'
    Description       = 'Windows Server adapters for the Active Directory lab.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Test-ADLabPasswordStrength',
        'Get-ADLabSecurePasswordFromEnvironment',
        'Install-ADLabDomainService',
        'Initialize-ADLabForest',
        'Set-ADLabDnsForwarder',
        'Add-ADLabDomainMember',
        'Add-ADLabOrganizationalUnits',
        'Add-ADLabSecurityGroups',
        'Add-ADLabDomainUsers',
        'Set-ADLabDomainPasswordPolicy',
        'Set-ADLabGroupPolicy',
        'Export-ADLabGroupPolicy',
        'Import-ADLabGroupPolicy',
        'Remove-ADLabGroupPolicyLink',
        'Test-ADLabDomainHealth',
        'Update-ADLabLapsSchema'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
