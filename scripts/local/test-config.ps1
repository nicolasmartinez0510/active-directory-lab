# Validate the declarative directory configuration.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

$Root = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
Import-Module (Join-Path $Root 'powershell/modules/ADLab.Common') -Force
$result = Test-ADLabConfiguration -ConfigRoot (Join-Path $Root 'config')
if (-not $result.IsValid) {
    $result.Errors | ForEach-Object { Write-Error $_ }
    exit 1
}

Write-Output 'Configuration is valid.'
