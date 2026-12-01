#Requires -Version 5.1
<#
.SYNOPSIS
Installs AD DS prerequisites and creates the lab forest.
.DESCRIPTION
The script is idempotent and never reboots unless -AllowRestart is present.
A required reboot returns exit code 3010.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$ConfigRoot,
    [securestring]$SafeModeAdministratorPassword,
    [switch]$AllowRestart,
    [string]$LogPath
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
Import-Module (Join-Path $repoRoot 'powershell/modules/ADLab.Common') -Force
Import-Module (Join-Path $repoRoot 'powershell/modules/ADLab.Windows') -Force

if (-not $ConfigRoot) { $ConfigRoot = Join-Path $repoRoot 'config' }
if ($LogPath) { Set-ADLabLogPath -Path $LogPath }

function Complete-ADLabReboot {
    param([string]$Reason)
    if ($AllowRestart -and $PSCmdlet.ShouldProcess($Reason, 'Restart computer')) {
        Restart-Computer -Force
        return
    }
    Write-ADLabLog -Level INFO -Message "Reboot required after $Reason. Re-run with -AllowRestart to restart."
    exit 3010
}

try {
    $plan = Get-ADLabDirectoryPlan -ConfigRoot $ConfigRoot
    $password = $SafeModeAdministratorPassword
    if (-not $password) {
        $password = Get-ADLabSecurePasswordFromEnvironment -Name 'ADLAB_DSRM_PASSWORD' -Purpose 'DSRM password'
    }

    $features = @(Install-ADLabDomainService)
    $installed = @($features | Where-Object { $_.Action -eq 'installed' -and $_.RebootRequired })
    if ($installed.Count -gt 0) {
        Complete-ADLabReboot -Reason 'Windows feature installation'
    }

    $forest = Initialize-ADLabForest -DomainFqdn $plan.Domain.domainFqdn -NetbiosName $plan.Domain.netbiosName -SafeModeAdministratorPassword $password
    if ($forest.Action -eq 'created' -and $forest.RebootRequired) {
        Complete-ADLabReboot -Reason 'forest creation'
    }
    Write-ADLabLog -Level INFO -Message "Forest state for $($plan.Domain.domainFqdn): $($forest.Action)."
}
catch {
    Write-ADLabLog -Level ERROR -Message $_.Exception.Message
    throw
}
