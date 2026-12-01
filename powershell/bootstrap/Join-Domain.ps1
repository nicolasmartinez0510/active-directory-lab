#Requires -Version 5.1
<#
.SYNOPSIS
Renames CLIENT01 if needed and joins it to the lab domain.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$ConfigRoot,
    [Parameter(Mandatory = $true)]
    [pscredential]$Credential,
    [Parameter(Mandatory = $true)]
    [string]$InterfaceAlias,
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

try {
    $plan = Get-ADLabDirectoryPlan -ConfigRoot $ConfigRoot
    $ouDn = Resolve-ADLabDistinguishedName -RelativePath $plan.Domain.memberOrganizationalUnit -DomainDistinguishedName $plan.DomainDn
    $result = Add-ADLabDomainMember `
        -DomainFqdn $plan.Domain.domainFqdn `
        -ComputerName $plan.Domain.memberServer `
        -OrganizationalUnitDn $ouDn `
        -Credential $Credential `
        -DnsServerAddress $plan.Domain.primaryDomainControllerIp `
        -InterfaceAlias $InterfaceAlias
    if ($result.RebootRequired -and $result.Action -ne 'whatif') {
        if ($AllowRestart -and $PSCmdlet.ShouldProcess($result.Action, 'Restart computer')) {
            Restart-Computer -Force
            return
        }
        Write-ADLabLog -Level INFO -Message "Reboot required after $($result.Action). Re-run with -AllowRestart to restart."
        exit 3010
    }
    Write-ADLabLog -Level INFO -Message "Domain join action: $($result.Action)."
}
catch {
    Write-ADLabLog -Level ERROR -Message $_.Exception.Message
    throw
}
