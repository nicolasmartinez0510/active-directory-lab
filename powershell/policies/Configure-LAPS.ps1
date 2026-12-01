#Requires -Version 5.1
<#
.SYNOPSIS
Prepares the Windows LAPS GPO without linking it or updating the schema.
.DESCRIPTION
-UpdateSchema is explicit, prompts through ShouldProcess, and is not used by
the default lab workflow. BitLocker is intentionally not configured here.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    [string]$ConfigRoot,
    [switch]$UpdateSchema,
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
    Set-ADLabGroupPolicy -Plan $plan -Name 'GPO-SEC-WindowsLAPS' | Format-Table -AutoSize
    if ($UpdateSchema) {
        Update-ADLabLapsSchema -AcknowledgeSchemaUpdate
    }
    else {
        Write-ADLabLog -Level INFO -Message 'Windows LAPS schema was not modified. The GPO remains unlinked until that change is validated.'
    }
}
catch {
    Write-ADLabLog -Level ERROR -Message $_.Exception.Message
    throw
}
