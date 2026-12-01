#Requires -Version 5.1
<#
.SYNOPSIS
Exports, restores, or unlinks a lab GPO.
.DESCRIPTION
Export and restore paths must be outside this repository. Unlink refuses the
domain root. Take an export before changing a GPO, then restore that backup
or unlink the GPO to roll back.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Export', 'Restore', 'Unlink')]
    [string]$Mode,
    [Parameter(Mandatory = $true)]
    [string]$Name,
    [string]$Path,
    [string]$BackupId,
    [string]$TargetDistinguishedName,
    [string]$ConfigRoot
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
Import-Module (Join-Path $repoRoot 'powershell/modules/ADLab.Common') -Force
Import-Module (Join-Path $repoRoot 'powershell/modules/ADLab.Windows') -Force
if (-not $ConfigRoot) { $ConfigRoot = Join-Path $repoRoot 'config' }

$plan = Get-ADLabDirectoryPlan -ConfigRoot $ConfigRoot
$known = @($plan.GroupPolicies | Where-Object { $_.Name -eq $Name })
if ($known.Count -eq 0) {
    throw "GPO '$Name' is not part of the lab plan."
}

switch ($Mode) {
    'Export' {
        if (-not $Path) { throw 'Export requires -Path outside the repository.' }
        Export-ADLabGroupPolicy -Name $Name -Path $Path | Format-List
    }
    'Restore' {
        if (-not $Path -or -not $BackupId) { throw 'Restore requires -Path and -BackupId.' }
        Import-ADLabGroupPolicy -Name $Name -Path $Path -BackupId $BackupId | Format-List
    }
    'Unlink' {
        if (-not $TargetDistinguishedName) { throw 'Unlink requires -TargetDistinguishedName.' }
        Remove-ADLabGroupPolicyLink -Name $Name -TargetDistinguishedName $TargetDistinguishedName -DomainDistinguishedName $plan.DomainDn | Format-List
    }
}
