@{
    RootModule        = 'ADLab.Common.psm1'
    ModuleVersion     = '0.1.2'
    GUID              = '7c1a9e2d-4b6f-4e1a-9c3d-2f8a6b1e4d70'
    Author            = 'active-directory-lab'
    Description       = 'Portable planning, validation, and reconciliation for the Active Directory lab.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-ADLabRepositoryRoot',
        'Set-ADLabLogPath',
        'Write-ADLabLog',
        'Get-ADLabRegistryAllowList',
        'Get-ADLabDomainDistinguishedName',
        'Resolve-ADLabDistinguishedName',
        'Test-ADLabConfiguration',
        'Get-ADLabDirectoryPlan',
        'ConvertTo-ADLabCanonicalJson',
        'ConvertTo-ADLabHashtable',
        'ConvertTo-ADLabArray',
        'Get-ADLabMapValue',
        'Copy-ADLabData',
        'Get-ADLabContentFingerprint',
        'Get-ADLabStateFingerprint',
        'Get-ADLabDesiredFingerprint',
        'ConvertTo-ADLabEscapedRdn',
        'Get-ADLabDnFromOuPath',
        'New-ADLabEmptyDirectoryState',
        'Get-ADLabDirectoryAdapterContract',
        'Test-ADLabFunctionalConfiguration',
        'Get-ADLabDesiredModel',
        'Get-ADLabApplicablePolicies',
        'New-ADLabReconciliationPlan',
        'Format-ADLabReconciliationPlan',
        'Format-ADLabOrganizationalUnitTree',
        'Assert-ADLabConfirmation',
        'Add-ADLabDesiredUser',
        'Update-ADLabDesiredUser',
        'Set-ADLabDesiredUserEnabled',
        'Move-ADLabDesiredUser',
        'Add-ADLabDesiredGroup',
        'Set-ADLabDesiredMembership',
        'Add-ADLabDesiredOrganizationalUnit',
        'Add-ADLabDesiredComputer',
        'Move-ADLabDesiredComputer',
        'Set-ADLabDesiredComputerEnabled',
        'Add-ADLabDesiredPolicy',
        'Set-ADLabDesiredPolicyLink',
        'Add-ADLabDesiredRetirement',
        'Merge-ADLabDemoProfile',
        'Resolve-ADLabProfile'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
