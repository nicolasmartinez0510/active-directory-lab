#Requires -Version 5.1
<#
.SYNOPSIS
Configures DNS forwarders when the caller supplies addresses.
.DESCRIPTION
An empty list is valid and does not change the server. This lab does not
implicitly use a public resolver.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$ConfigRoot,
    [string[]]$IPAddress,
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
    if (-not $PSBoundParameters.ContainsKey('IPAddress')) {
        $IPAddress = @($plan.Domain.dnsForwarders)
    }
    $result = Set-ADLabDnsForwarder -IPAddress $IPAddress
    Write-ADLabLog -Level INFO -Message "DNS forwarder action: $($result.Action)."
}
catch {
    Write-ADLabLog -Level ERROR -Message $_.Exception.Message
    throw
}
