#Requires -Version 5.1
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

$plan = Get-ADLabDirectoryPlan -ConfigRoot $ConfigRoot
if (-not $InitialPassword) {
    $InitialPassword = Get-ADLabSecurePasswordFromEnvironment -Name 'ADLAB_INITIAL_USER_PASSWORD' -Purpose 'initial lab user password'
}
Add-ADLabDomainUsers -Plan $plan -InitialPassword $InitialPassword | Format-Table -AutoSize
