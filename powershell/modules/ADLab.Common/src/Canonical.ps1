Set-StrictMode -Version 3.0

function ConvertTo-ADLabHashtable {
    [CmdletBinding()]
    param($Value)

    if ($null -eq $Value) {
        return $null
    }
    if ($Value -is [datetime]) {
        return ([datetime]$Value).ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [System.Globalization.CultureInfo]::InvariantCulture)
    }
    if ($Value -is [string] -or $Value -is [bool] -or $Value -is [ValueType]) {
        return $Value
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $mapped = @{}
        foreach ($key in @($Value.Keys)) {
            $mapped[[string]$key] = ConvertTo-ADLabHashtable $Value[$key]
        }
        return $mapped
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $items = New-Object System.Collections.Generic.List[object]
        foreach ($item in $Value) {
            $items.Add((ConvertTo-ADLabHashtable $item))
        }
        return ,$items.ToArray()
    }

    $mappedObject = @{}
    foreach ($property in @($Value.PSObject.Properties)) {
        $mappedObject[$property.Name] = ConvertTo-ADLabHashtable $property.Value
    }
    return $mappedObject
}

function Format-ADLabNumber {
    param($Value)

    $decimalValue = [decimal]$Value
    if ($decimalValue -eq [decimal]::Truncate($decimalValue)) {
        return ([decimal]::Truncate($decimalValue)).ToString([System.Globalization.CultureInfo]::InvariantCulture)
    }
    return $decimalValue.ToString([System.Globalization.CultureInfo]::InvariantCulture)
}

function Format-ADLabCanonical {
    param($Value)

    if ($null -eq $Value) {
        return 'null'
    }
    if ($Value -is [datetime]) {
        $dateText = ([datetime]$Value).ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [System.Globalization.CultureInfo]::InvariantCulture)
        return (ConvertTo-Json -InputObject $dateText -Compress)
    }
    if ($Value -is [string]) {
        return (ConvertTo-Json -InputObject ([string]$Value) -Compress)
    }
    if ($Value -is [bool]) {
        if ($Value) { return 'true' }
        return 'false'
    }
    if ($Value -is [sbyte] -or $Value -is [byte] -or $Value -is [int16] -or $Value -is [uint16] -or
        $Value -is [int32] -or $Value -is [uint32] -or $Value -is [int64] -or $Value -is [uint64] -or
        $Value -is [single] -or $Value -is [double] -or $Value -is [decimal]) {
        return (Format-ADLabNumber $Value)
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $names = @($Value.Keys | ForEach-Object { [string]$_ } | Sort-Object)
        $properties = New-Object System.Collections.Generic.List[string]
        foreach ($name in $names) {
            $properties.Add(((ConvertTo-Json -InputObject $name -Compress) + ':' + (Format-ADLabCanonical $Value[$name])))
        }
        return '{' + ($properties -join ',') + '}'
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $items = New-Object System.Collections.Generic.List[string]
        foreach ($item in $Value) {
            $items.Add((Format-ADLabCanonical $item))
        }
        return '[' + ($items -join ',') + ']'
    }
    $noteProperties = @($Value.PSObject.Properties)
    if ($noteProperties.Length -gt 0) {
        return (Format-ADLabCanonical (ConvertTo-ADLabHashtable $Value))
    }
    throw "ADLAB_CANONICAL: unsupported type $($Value.GetType().FullName)"
}

function ConvertTo-ADLabCanonicalJson {
    [CmdletBinding()]
    param($Value)

    return (Format-ADLabCanonical $Value)
}

function Copy-ADLabData {
    [CmdletBinding()]
    param($Value)

    if ($null -eq $Value) {
        return $null
    }
    return (ConvertTo-ADLabHashtable (ConvertFrom-Json -InputObject (ConvertTo-ADLabCanonicalJson $Value)))
}

function Get-ADLabSha256 {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Text
    )

    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $algorithm = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $algorithm.ComputeHash($bytes)
    }
    finally {
        $algorithm.Dispose()
    }
    return (([System.BitConverter]::ToString($hash)).Replace('-', '').ToLowerInvariant())
}

function Get-ADLabContentFingerprint {
    [CmdletBinding()]
    param($Value)

    return (Get-ADLabSha256 (ConvertTo-ADLabCanonicalJson $Value))
}

function ConvertTo-ADLabEscapedRdn {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Value
    )

    $builder = New-Object System.Text.StringBuilder
    $chars = $Value.ToCharArray()
    for ($index = 0; $index -lt $chars.Length; $index++) {
        $char = $chars[$index]
        $special = @(',', '+', '"', '\', '<', '>', ';', '=') -contains $char
        $leading = $index -eq 0 -and ($char -eq ' ' -or $char -eq '#')
        $trailing = $index -eq ($chars.Length - 1) -and $char -eq ' '
        if ($special -or $leading -or $trailing) {
            [void]$builder.Append('\')
        }
        [void]$builder.Append($char)
    }
    return $builder.ToString()
}

function Get-ADLabDnFromOuPath {
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$DomainDistinguishedName
    )

    if ([string]::IsNullOrEmpty($Path)) {
        return $DomainDistinguishedName
    }

    $parts = @($Path.Split('/'))
    [array]::Reverse($parts)
    $units = @($parts | ForEach-Object { 'OU=' + (ConvertTo-ADLabEscapedRdn $_) }) -join ','
    return "$units,$DomainDistinguishedName"
}

function New-ADLabEmptyDirectoryState {
    [CmdletBinding()]
    param()

    return @{
        formatVersion = 1
        simulated     = $true
        directoryKind = 'mock'
        domain        = $null
        objects       = @{
            organizationalUnits = @{}
            users               = @{}
            groups              = @{}
            computers           = @{}
            policies            = @{}
        }
    }
}

function Get-ADLabStateFingerprint {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $State
    )

    $payload = @{
        formatVersion = 1
        simulated     = $true
        directoryKind = 'mock'
        domain        = $State.domain
        objects       = $State.objects
    }
    return (Get-ADLabContentFingerprint $payload)
}

function Get-ADLabDesiredFingerprint {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $Model
    )

    $payload = @{
        formatVersion       = 1
        domain              = $Model.domain
        organizationalUnits = $Model.organizationalUnits
        groups              = $Model.groups
        users               = $Model.users
        computers           = $Model.computers
        policies            = $Model.policies
        retirements         = $Model.retirements
    }
    return (Get-ADLabContentFingerprint $payload)
}

function Get-ADLabDirectoryAdapterContract {
    [CmdletBinding()]
    param()

    return [pscustomobject]@{
        Version = '0.1.2'
        Operations = @(
            'read-state', 'create', 'update', 'move', 'enable', 'disable',
            'membership', 'policy-definition', 'policy-link', 'audit', 'persist'
        )
        Mock = 'ADLab.Mock implements the contract against a local JSON directory.'
        Windows = 'ADLab.Windows keeps its existing cmdlet adapters. This iteration does not execute or certify them.'
    }
}
