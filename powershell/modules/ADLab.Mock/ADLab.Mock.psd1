@{
    RootModule        = 'ADLab.Mock.psm1'
    ModuleVersion     = '0.1.2'
    GUID              = 'b4e2c8a1-6d45-4f0e-9a77-1c5d8e3b7f20'
    Author            = 'active-directory-lab'
    Description       = 'Simulated directory adapter for macOS, Linux, and Windows. It does not implement Active Directory.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Initialize-ADLabMockStore',
        'Initialize-ADLabDemoStore',
        'Get-ADLabMockState',
        'Reset-ADLabMockStore',
        'Restore-ADLabMockState',
        'Invoke-ADLabMockApply',
        'Get-ADLabMockAudit',
        'Set-ADLabMockDrift',
        'Add-ADLabMockUnmanagedObject',
        'Get-ADLabMockMembers',
        'Save-ADLabReconciliationPlan',
        'Get-ADLabSavedReconciliationPlan'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
