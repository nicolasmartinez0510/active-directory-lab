#Requires -Version 5.1
<#
.SYNOPSIS
Creates and links the reviewed lab GPOs. Restrictive links stay on Computers/Testing.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$ConfigRoot,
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
    Set-ADLabGroupPolicy -Plan $plan | Format-Table -AutoSize
}
catch {
    Write-ADLabLog -Level ERROR -Message $_.Exception.Message
    throw
}
