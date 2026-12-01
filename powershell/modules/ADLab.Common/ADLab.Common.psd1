@{
    RootModule        = 'ADLab.Common.psm1'
    ModuleVersion     = '0.1.0'
    GUID              = '7c1a9e2d-4b6f-4e1a-9c3d-2f8a6b1e4d70'
    Author            = 'active-directory-lab'
    Description       = 'Portable planning and validation for the Active Directory lab.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-ADLabRepositoryRoot',
        'Set-ADLabLogPath',
        'Write-ADLabLog',
        'Get-ADLabRegistryAllowList',
        'Get-ADLabDomainDistinguishedName',
        'Resolve-ADLabDistinguishedName',
        'Test-ADLabConfiguration',
        'Get-ADLabDirectoryPlan'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
