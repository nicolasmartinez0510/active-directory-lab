#Requires -Version 5.1
<#
.SYNOPSIS
Creates the lab OUs, groups, users, and domain password policy.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$ConfigRoot,
    [securestring]$InitialPassword,
    [string]$LogPath
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
Import-Module (Join-Path $repoRoot 'powershell/modules/ADLab.Common') -Force
Import-Module (Join-Path $repoRoot 'powershell/modules/ADLab.Windows') -Force

if (-not $ConfigRoot) { $ConfigRoot = Join-Path $repoRoot 'config' }
if ($LogPath) { Set-ADLabLogPath -Path $LogPath }

try {
    $plan = Get-ADLabDirectoryPlan -ConfigRoot $ConfigRoot
    $password = $InitialPassword
    if (-not $password) {
        $password = Get-ADLabSecurePasswordFromEnvironment -Name 'ADLAB_INITIAL_USER_PASSWORD' -Purpose 'initial lab user password'
    }
    Add-ADLabOrganizationalUnits -Plan $plan | Out-Null
    Add-ADLabSecurityGroups -Plan $plan | Out-Null
    Add-ADLabDomainUsers -Plan $plan -InitialPassword $password | Out-Null
    Set-ADLabDomainPasswordPolicy -Plan $plan | Out-Null
    Write-ADLabLog -Level INFO -Message 'Directory objects and the domain password policy were reconciled.'
}
catch {
    Write-ADLabLog -Level ERROR -Message $_.Exception.Message
    throw
}
