Set-StrictMode -Version 3.0

function Resolve-ADLabProfile {
    [CmdletBinding()]
    param(
        [string]$Profile,
        [string]$EnvironmentProfile,
        [string]$DataRoot,
        [string]$StoreRoot
    )

    $explicitStore = -not [string]::IsNullOrWhiteSpace($StoreRoot)
    $explicitProfile = -not [string]::IsNullOrWhiteSpace($Profile)
    if ($explicitStore -and $explicitProfile) {
        throw 'ADLAB_PROFILE: StoreRoot and Profile select different directories and cannot be combined.'
    }

    if ($explicitStore) {
        $full = [System.IO.Path]::GetFullPath($StoreRoot)
        return [pscustomobject]@{
            Name        = 'explicit'
            Source      = 'store'
            StoreRoot   = $full
            DesiredRoot = (Join-Path $full 'desired')
            StatePath   = (Join-Path $full 'state.json')
            PlansRoot   = (Join-Path $full 'plans')
            InitCommand = $null
        }
    }

    $selected = $Profile
    $source = 'command'
    if ([string]::IsNullOrWhiteSpace($selected)) {
        $selected = $EnvironmentProfile
        $source = 'environment'
    }
    if ([string]::IsNullOrWhiteSpace($selected)) {
        $selected = 'base'
        $source = 'default'
    }

    $selected = $selected.Trim().ToLowerInvariant()
    if ($selected -notmatch '^[a-z0-9-]+$') {
        throw "ADLAB_PROFILE: unknown profile '$selected'. Use base or demo."
    }

    $folder = switch ($selected) {
        'base' { 'adlab' }
        'demo' { 'adlab-demo' }
        default { $null }
    }
    if ($null -eq $folder) {
        throw "ADLAB_PROFILE: unknown profile '$selected'. Use base or demo."
    }
    if ([string]::IsNullOrWhiteSpace($DataRoot)) {
        throw 'ADLAB_PROFILE: DataRoot is required to resolve a profile directory.'
    }

    $store = [System.IO.Path]::GetFullPath((Join-Path $DataRoot $folder))
    $init = $(if ($selected -eq 'demo') { 'make ad-demo' } else { 'make ad-init PROFILE=base' })
    return [pscustomobject]@{
        Name        = $selected
        Source      = $source
        StoreRoot   = $store
        DesiredRoot = (Join-Path $store 'desired')
        StatePath   = (Join-Path $store 'state.json')
        PlansRoot   = (Join-Path $store 'plans')
        InitCommand = $init
    }
}
