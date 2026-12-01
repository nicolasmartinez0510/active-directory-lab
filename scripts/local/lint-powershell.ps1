# Parse every PowerShell file without executing Windows-only commands.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

$Root = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
$files = @(Get-ChildItem -LiteralPath (Join-Path $Root 'powershell') -Recurse -Include *.ps1, *.psm1)
if ($files.Count -eq 0) {
    Write-Error 'No PowerShell files were found.'
    exit 1
}

foreach ($file in $files) {
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
    if ($errors) {
        Write-Error ($errors | Out-String)
        exit 1
    }
}

Write-Output "Parsed $($files.Count) PowerShell files."
