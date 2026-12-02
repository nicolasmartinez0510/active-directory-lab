Set-StrictMode -Version 3.0

function Assert-ADLabConfirmation {
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string]$Provided,
        [Parameter(Mandatory = $true)]
        [string]$Expected
    )

    if ($Provided -ne $Expected) {
        throw "ADLAB_CONFIRMATION_REQUIRED: re-run with confirmation '$Expected'."
    }
}

function Read-ADLabConfigHashtable {
    param([string]$Path)
    $raw = [System.IO.File]::ReadAllText($Path)
    return (ConvertTo-ADLabHashtable (ConvertFrom-Json -InputObject $raw))
}

function Write-ADLabConfigHashtable {
    param([string]$Path, $Value)
    # ConvertTo-Json unwraps a one-element array. The canonical writer keeps arrays intact.
    $json = (ConvertTo-ADLabCanonicalJson $Value) + "`n"
    $encoding = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($Path, $json, $encoding)
}

function Invoke-ADLabDesiredMutation {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigRoot,
        [Parameter(Mandatory = $true)]
        [scriptblock]$Mutation
    )

    $configFileNames = @('domain.json', 'organizational-units.json', 'groups.json', 'users.json', 'policies.json', 'computers.json', 'retirements.json')
    $configBackup = @{}
    foreach ($configFileName in $configFileNames) {
        $configFilePath = Join-Path $ConfigRoot $configFileName
        if (Test-Path -LiteralPath $configFilePath) {
            $configBackup[$configFileName] = [System.IO.File]::ReadAllText($configFilePath)
        }
    }
    try {
        & $Mutation
        $validation = Test-ADLabFunctionalConfiguration -ConfigRoot $ConfigRoot
        if (-not $validation.IsValid) {
            throw ($validation.Errors -join [Environment]::NewLine)
        }
    }
    catch {
        $restoreEncoding = New-Object System.Text.UTF8Encoding $false
        foreach ($configFileName in @($configBackup.Keys)) {
            [System.IO.File]::WriteAllText((Join-Path $ConfigRoot $configFileName), [string]$configBackup[$configFileName], $restoreEncoding)
        }
        foreach ($configFileName in $configFileNames) {
            if (-not $configBackup.ContainsKey($configFileName)) {
                $createdDuringMutation = Join-Path $ConfigRoot $configFileName
                if (Test-Path -LiteralPath $createdDuringMutation) { Remove-Item -LiteralPath $createdDuringMutation -Force }
            }
        }
        throw
    }
}

function Get-ADLabIdentityKey {
    param([string]$Identity, [string]$Prefix)
    $value = $Identity.Trim()
    if ($value.StartsWith($Prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $value.Substring($Prefix.Length).ToLowerInvariant()
    }
    return $value.ToLowerInvariant()
}

function Add-ADLabListItem {
    param($Items, $Item)
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($existing in @(ConvertTo-ADLabArray $Items)) { $list.Add($existing) }
    $list.Add($Item)
    return @($list.ToArray())
}

function Remove-ADLabNamedItem {
    param($Items, [string]$Name, [string]$Property)
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($existing in @(ConvertTo-ADLabArray $Items)) {
        $candidate = [string](Get-ADLabMapValue $existing $Property '')
        if (-not $candidate.Equals($Name, [System.StringComparison]::OrdinalIgnoreCase)) {
            $list.Add($existing)
        }
    }
    return @($list.ToArray())
}

function Add-ADLabDesiredUser {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigRoot,
        [Parameter(Mandatory = $true)][string]$SamAccountName,
        [Parameter(Mandatory = $true)][string]$GivenName,
        [Parameter(Mandatory = $true)][string]$Surname,
        [Parameter(Mandatory = $true)][string]$DisplayName,
        [Parameter(Mandatory = $true)][string]$Description,
        [Parameter(Mandatory = $true)][string]$OrganizationalUnit,
        [Parameter(Mandatory = $true)][string[]]$Groups,
        [ValidateSet('administrative', 'standard', 'service')]
        [string]$AccountType = 'standard',
        [bool]$Enabled = $true,
        [string]$Department
    )

    Invoke-ADLabDesiredMutation -ConfigRoot $ConfigRoot -Mutation {
        $domain = Read-ADLabConfigHashtable (Join-Path $ConfigRoot 'domain.json')
        $usersPath = Join-Path $ConfigRoot 'users.json'
        $document = Read-ADLabConfigHashtable $usersPath
        $user = @{
            samAccountName        = $SamAccountName
            userPrincipalName     = $SamAccountName + '@' + [string]$domain.domainFqdn
            givenName             = $GivenName
            surname               = $Surname
            displayName           = $DisplayName
            description           = $Description
            organizationalUnit    = $OrganizationalUnit
            groups                = @($Groups)
            enabled               = [bool]$Enabled
            changePasswordAtLogon = $true
            passwordNeverExpires  = $false
            accountType           = $AccountType
        }
        if (-not [string]::IsNullOrWhiteSpace($Department)) { $user.department = $Department }
        $document.users = @(Add-ADLabListItem $document.users $user)
        Write-ADLabConfigHashtable $usersPath $document
    }}

function Update-ADLabDesiredUser {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigRoot,
        [Parameter(Mandatory = $true)][string]$Identity,
        [string]$GivenName,
        [string]$Surname,
        [string]$DisplayName,
        [string]$Description,
        [string]$Department
    )

    $sam = Get-ADLabIdentityKey $Identity 'user:'
    Invoke-ADLabDesiredMutation -ConfigRoot $ConfigRoot -Mutation {
        $path = Join-Path $ConfigRoot 'users.json'
        $document = Read-ADLabConfigHashtable $path
        $found = $false
        foreach ($user in @($document.users)) {
            if ([string]$user.samAccountName -eq $sam) { $found = $true }
            else { continue }
            if ($PSBoundParameters.ContainsKey('GivenName')) { $user.givenName = $GivenName }
            if ($PSBoundParameters.ContainsKey('Surname')) { $user.surname = $Surname }
            if ($PSBoundParameters.ContainsKey('DisplayName')) { $user.displayName = $DisplayName }
            if ($PSBoundParameters.ContainsKey('Description')) { $user.description = $Description }
            if ($PSBoundParameters.ContainsKey('Department')) { $user.department = $Department }
        }
        if (-not $found) { throw "ADLAB_NOT_FOUND: user '$Identity' is not in the desired state." }
        Write-ADLabConfigHashtable $path $document
    }}

function Set-ADLabDesiredUserEnabled {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigRoot,
        [Parameter(Mandatory = $true)][string]$Identity,
        [Parameter(Mandatory = $true)][bool]$Enabled,
        [switch]$MoveToDisabledUsers,
        [string]$Group
    )

    $sam = Get-ADLabIdentityKey $Identity 'user:'
    Invoke-ADLabDesiredMutation -ConfigRoot $ConfigRoot -Mutation {
        $path = Join-Path $ConfigRoot 'users.json'
        $document = Read-ADLabConfigHashtable $path
        $found = $false
        foreach ($user in @($document.users)) {
            if (-not ([string]$user.samAccountName).Equals($sam, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            $found = $true
            if (-not $Enabled) {
                $mapped = Get-ADLabDepartmentForOu ([string]$user.organizationalUnit)
                if ($mapped -and -not $user.ContainsKey('department')) { $user.department = $mapped }
                $user.enabled = $false
                $user.groups = @()
                if ($MoveToDisabledUsers) { $user.organizationalUnit = 'DisabledUsers' }
            }
            else {
                $user.enabled = $true
                $groups = New-Object System.Collections.Generic.List[string]
                foreach ($name in @(ConvertTo-ADLabArray $user.groups)) { $groups.Add([string]$name) }
                if ([string]$user.accountType -eq 'standard' -and -not $groups.Contains('Standard-Users')) {
                    $groups.Add('Standard-Users')
                }
                if ([string]$user.accountType -eq 'administrative') {
                    $groups = New-Object System.Collections.Generic.List[string]
                    $groups.Add('IT-Administrators')
                    $user.organizationalUnit = 'Users/Administration'
                }
                if ([string]$user.accountType -eq 'service' -and -not [string]::IsNullOrWhiteSpace($Group)) {
                    $groups = New-Object System.Collections.Generic.List[string]
                    $groups.Add($Group)
                }
                $user.groups = @($groups.ToArray())
            }
        }
        if (-not $found) { throw "ADLAB_NOT_FOUND: user '$Identity' is not in the desired state." }
        Write-ADLabConfigHashtable $path $document
    }}

function Move-ADLabDesiredUser {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigRoot,
        [Parameter(Mandatory = $true)][string]$Identity,
        [Parameter(Mandatory = $true)][string]$OrganizationalUnit
    )

    $sam = Get-ADLabIdentityKey $Identity 'user:'
    Invoke-ADLabDesiredMutation -ConfigRoot $ConfigRoot -Mutation {
        $path = Join-Path $ConfigRoot 'users.json'
        $document = Read-ADLabConfigHashtable $path
        $found = $false
        foreach ($user in @($document.users)) {
            if (-not ([string]$user.samAccountName).Equals($sam, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            $found = $true
            $user.organizationalUnit = $OrganizationalUnit
            $mapped = Get-ADLabDepartmentForOu $OrganizationalUnit
            if ($mapped) { $user.department = $mapped }
        }
        if (-not $found) { throw "ADLAB_NOT_FOUND: user '$Identity' is not in the desired state." }
        Write-ADLabConfigHashtable $path $document
    }}

function Add-ADLabDesiredGroup {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigRoot,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Description,
        [ValidateSet('Global', 'DomainLocal', 'Universal')][string]$Scope = 'Global',
        [ValidateSet('Security', 'Distribution')][string]$Category = 'Security',
        [ValidateSet('none', 'role', 'resource')][string]$AccessModel = 'none',
        [string]$OrganizationalUnit = 'SecurityGroups',
        [string[]]$Members = @()
    )

    Invoke-ADLabDesiredMutation -ConfigRoot $ConfigRoot -Mutation {
        $path = Join-Path $ConfigRoot 'groups.json'
        $document = Read-ADLabConfigHashtable $path
        $group = @{
            name               = $Name
            scope              = $Scope
            category           = $Category
            accessModel        = $AccessModel
            organizationalUnit = $OrganizationalUnit
            description        = $Description
        }
        if (@($Members).Count -gt 0) { $group.members = @($Members) }
        $document.groups = @(Add-ADLabListItem $document.groups $group)
        Write-ADLabConfigHashtable $path $document
    }}

function Set-ADLabDesiredMembership {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigRoot,
        [Parameter(Mandatory = $true)][string]$GroupName,
        [Parameter(Mandatory = $true)][string]$Member,
        [switch]$Remove
    )

    Invoke-ADLabDesiredMutation -ConfigRoot $ConfigRoot -Mutation {
        $usersPath = Join-Path $ConfigRoot 'users.json'
        $groupsPath = Join-Path $ConfigRoot 'groups.json'
        $users = Read-ADLabConfigHashtable $usersPath
        $groups = Read-ADLabConfigHashtable $groupsPath
        $container = $null
        foreach ($group in @($groups.groups)) {
            if ([string]$group.name -eq $GroupName) { $container = $group }
        }
        if ($null -eq $container) { throw "ADLAB_NOT_FOUND: group '$GroupName' is not in the desired state." }
        $user = $null
        foreach ($candidate in @($users.users)) {
            if (([string]$candidate.samAccountName).Equals($Member, [System.StringComparison]::OrdinalIgnoreCase)) { $user = $candidate }
        }
        $nested = $null
        foreach ($candidate in @($groups.groups)) {
            if (([string]$candidate.name).Equals($Member, [System.StringComparison]::OrdinalIgnoreCase)) { $nested = $candidate }
        }
        if ($null -eq $user -and $null -eq $nested) { throw "ADLAB_NOT_FOUND: member '$Member' is not in the desired state." }
        if ($null -ne $user) {
            $names = New-Object System.Collections.Generic.List[string]
            foreach ($name in @(ConvertTo-ADLabArray $user.groups)) {
                if (-not ([string]$name).Equals($GroupName, [System.StringComparison]::OrdinalIgnoreCase) -or -not $Remove) {
                    if (-not ([string]$name).Equals($GroupName, [System.StringComparison]::OrdinalIgnoreCase)) { $names.Add([string]$name) }
                }
            }
            if (-not $Remove -and -not $names.Contains($GroupName)) { $names.Add($GroupName) }
            $user.groups = @($names.ToArray())
            Write-ADLabConfigHashtable $usersPath $users
        }
        else {
            $names = New-Object System.Collections.Generic.List[string]
            foreach ($name in @(ConvertTo-ADLabArray (Get-ADLabMapValue $container 'members' @()))) {
                if (-not ([string]$name).Equals($Member, [System.StringComparison]::OrdinalIgnoreCase)) { $names.Add([string]$name) }
            }
            if (-not $Remove) { $names.Add($Member) }
            $container.members = @($names.ToArray())
            Write-ADLabConfigHashtable $groupsPath $groups
        }
    }}

function Add-ADLabDesiredOrganizationalUnit {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigRoot,
        [Parameter(Mandatory = $true)][string]$Name,
        [AllowEmptyString()][string]$Parent = '',
        [Parameter(Mandatory = $true)][string]$Description
    )

    Invoke-ADLabDesiredMutation -ConfigRoot $ConfigRoot -Mutation {
        $path = Join-Path $ConfigRoot 'organizational-units.json'
        $document = Read-ADLabConfigHashtable $path
        $document.organizationalUnits = @(Add-ADLabListItem $document.organizationalUnits @{
            name = $Name; parent = $Parent; description = $Description
        })
        Write-ADLabConfigHashtable $path $document
    }}

function Add-ADLabDesiredComputer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigRoot,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][ValidateSet('workstation', 'server', 'testing')][string]$Class,
        [Parameter(Mandatory = $true)][string]$OrganizationalUnit,
        [Parameter(Mandatory = $true)][string]$Description,
        [bool]$Enabled = $true
    )

    Invoke-ADLabDesiredMutation -ConfigRoot $ConfigRoot -Mutation {
        $path = Join-Path $ConfigRoot 'computers.json'
        if (-not (Test-Path -LiteralPath $path)) { Write-ADLabConfigHashtable $path @{ computers = @() } }
        $document = Read-ADLabConfigHashtable $path
        $document.computers = @(Add-ADLabListItem $document.computers @{
            name = $Name; class = $Class; organizationalUnit = $OrganizationalUnit; description = $Description; enabled = [bool]$Enabled
        })
        Write-ADLabConfigHashtable $path $document
    }}

function Move-ADLabDesiredComputer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigRoot,
        [Parameter(Mandatory = $true)][string]$Identity,
        [Parameter(Mandatory = $true)][string]$OrganizationalUnit
    )

    $name = Get-ADLabIdentityKey $Identity 'computer:'
    $className = switch ($OrganizationalUnit) {
        'Computers/Workstations' { 'workstation' }
        'Computers/Notebooks' { 'workstation' }
        'Servers' { 'server' }
        'Computers/Testing' { 'testing' }
        default { $null }
    }
    if ($null -eq $className) { throw "ADLAB_INVALID_REFERENCE: computers can move to Workstations, Notebooks, Servers, or Testing." }
    Invoke-ADLabDesiredMutation -ConfigRoot $ConfigRoot -Mutation {
        $path = Join-Path $ConfigRoot 'computers.json'
        $document = Read-ADLabConfigHashtable $path
        $found = $false
        foreach ($computer in @($document.computers)) {
            if (-not ([string]$computer.name).Equals($name, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            $found = $true
            $computer.organizationalUnit = $OrganizationalUnit
            $computer.class = $className
        }
        if (-not $found) { throw "ADLAB_NOT_FOUND: computer '$Identity' is not in the desired state." }
        Write-ADLabConfigHashtable $path $document
    }}

function Set-ADLabDesiredComputerEnabled {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigRoot,
        [Parameter(Mandatory = $true)][string]$Identity,
        [Parameter(Mandatory = $true)][bool]$Enabled
    )

    $name = Get-ADLabIdentityKey $Identity 'computer:'
    Invoke-ADLabDesiredMutation -ConfigRoot $ConfigRoot -Mutation {
        $path = Join-Path $ConfigRoot 'computers.json'
        $document = Read-ADLabConfigHashtable $path
        $found = $false
        foreach ($computer in @($document.computers)) {
            if (-not ([string]$computer.name).Equals($name, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            $found = $true
            $computer.enabled = [bool]$Enabled
        }
        if (-not $found) { throw "ADLAB_NOT_FOUND: computer '$Identity' is not in the desired state." }
        Write-ADLabConfigHashtable $path $document
    }}

function Add-ADLabDesiredPolicy {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigRoot,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Responsibility,
        [Parameter(Mandatory = $true)][string]$Notes,
        [int]$Order = 11
    )

    Invoke-ADLabDesiredMutation -ConfigRoot $ConfigRoot -Mutation {
        $path = Join-Path $ConfigRoot 'policies.json'
        $document = Read-ADLabConfigHashtable $path
        $policy = @{
            name           = $Name
            responsibility = $Responsibility
            status         = 'shell-pending-validation'
            enabled        = $true
            link           = @{ organizationalUnit = 'Computers/Testing'; enabled = $true; order = $Order }
            registry       = @()
            notes          = $Notes
        }
        $document.groupPolicies = @(Add-ADLabListItem $document.groupPolicies $policy)
        Write-ADLabConfigHashtable $path $document
    }}

function Set-ADLabDesiredPolicyLink {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigRoot,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][bool]$Enabled,
        [string]$OrganizationalUnit = 'Computers/Testing',
        [int]$Order = 0
    )

    Invoke-ADLabDesiredMutation -ConfigRoot $ConfigRoot -Mutation {
        $path = Join-Path $ConfigRoot 'policies.json'
        $document = Read-ADLabConfigHashtable $path
        $found = $false
        foreach ($policy in @($document.groupPolicies)) {
            if ([string]$policy.name -ne $Name) { continue }
            $found = $true
            $link = Get-ADLabMapValue $policy 'link' $null
            $linkOrder = $Order
            if ($linkOrder -le 0 -and $null -ne $link) { $linkOrder = [int](Get-ADLabMapValue $link 'order' 1) }
            if ($linkOrder -le 0) { throw "ADLAB_INVALID_REFERENCE: policy '$Name' needs a link order." }
            $policy.link = @{
                organizationalUnit = $OrganizationalUnit
                enabled            = [bool]$Enabled
                order              = $linkOrder
            }
        }
        if (-not $found) { throw "ADLAB_NOT_FOUND: policy '$Name' is not in the desired state." }
        Write-ADLabConfigHashtable $path $document
    }}

function Add-ADLabDesiredRetirement {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigRoot,
        [Parameter(Mandatory = $true)][string]$ObjectId,
        [Parameter(Mandatory = $true)][ValidateSet('organizationalUnit', 'user', 'group', 'computer', 'policy')][string]$ObjectType,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Confirm
    )

    Assert-ADLabConfirmation -Provided $Confirm -Expected 'delete'
    $id = $ObjectId.ToLowerInvariant()
    if (@(Get-ADLabProtectedObjectIds) -contains $id) {
        throw "ADLAB_PROTECTED_OBJECT: '$id' is part of the lab baseline and cannot be deleted."
    }
    $model = Get-ADLabDesiredModel -ConfigRoot $ConfigRoot
    $mapName = switch ($ObjectType) {
        'organizationalUnit' { 'organizationalUnits' }
        'user' { 'users' }
        'group' { 'groups' }
        'computer' { 'computers' }
        'policy' { 'policies' }
    }
    $collection = Get-ADLabMapValue $model $mapName @{}
    if (-not $collection.ContainsKey($id)) { throw "ADLAB_NOT_FOUND: $ObjectType '$ObjectId' is not in the desired state." }
    if ($ObjectType -eq 'organizationalUnit') {
        $path = [string]$collection[$id].path
        foreach ($user in @($model.users.Values)) {
            if ([string]$user.organizationalUnit -eq $path) { throw "ADLAB_DEPENDENT_OBJECTS: organizational unit '$path' still contains objects." }
        }
        foreach ($computer in @($model.computers.Values)) {
            if ([string]$computer.organizationalUnit -eq $path) { throw "ADLAB_DEPENDENT_OBJECTS: organizational unit '$path' still contains objects." }
        }
        foreach ($group in @($model.groups.Values)) {
            if ([string]$group.organizationalUnit -eq $path) { throw "ADLAB_DEPENDENT_OBJECTS: organizational unit '$path' still contains objects." }
        }
        foreach ($ou in @($model.organizationalUnits.Values)) {
            if ([string]$ou.parentPath -eq $path) { throw "ADLAB_DEPENDENT_OBJECTS: organizational unit '$path' still contains objects." }
        }
    }
    Invoke-ADLabDesiredMutation -ConfigRoot $ConfigRoot -Mutation {
        switch ($ObjectType) {
            'user' {
                $path = Join-Path $ConfigRoot 'users.json'
                $document = Read-ADLabConfigHashtable $path
                $document.users = @(Remove-ADLabNamedItem $document.users ($id.Substring(5)) 'samAccountName')
                Write-ADLabConfigHashtable $path $document
            }
            'computer' {
                $path = Join-Path $ConfigRoot 'computers.json'
                $document = Read-ADLabConfigHashtable $path
                $document.computers = @(Remove-ADLabNamedItem $document.computers ($id.Substring('computer:'.Length)) 'name')
                Write-ADLabConfigHashtable $path $document
            }
            'group' {
                $path = Join-Path $ConfigRoot 'groups.json'
                $document = Read-ADLabConfigHashtable $path
                $document.groups = @(Remove-ADLabNamedItem $document.groups ($id.Substring('group:'.Length)) 'name')
                Write-ADLabConfigHashtable $path $document
            }
            'organizationalUnit' {
                $path = Join-Path $ConfigRoot 'organizational-units.json'
                $document = Read-ADLabConfigHashtable $path
                $ouPath = [string]$collection[$id].path
                $kept = New-Object System.Collections.Generic.List[object]
                foreach ($ou in @($document.organizationalUnits)) {
                    $candidate = Get-ADLabOuPath $ou
                    if (-not $candidate.Equals($ouPath, [System.StringComparison]::OrdinalIgnoreCase)) { $kept.Add($ou) }
                }
                $document.organizationalUnits = @($kept.ToArray())
                Write-ADLabConfigHashtable $path $document
            }
            'policy' {
                $path = Join-Path $ConfigRoot 'policies.json'
                $document = Read-ADLabConfigHashtable $path
                $document.groupPolicies = @(Remove-ADLabNamedItem $document.groupPolicies ($id.Substring('policy:'.Length)) 'name')
                Write-ADLabConfigHashtable $path $document
            }
        }
        $retirementPath = Join-Path $ConfigRoot 'retirements.json'
        if (-not (Test-Path -LiteralPath $retirementPath)) { Write-ADLabConfigHashtable $retirementPath @{ retirements = @() } }
        $retirements = Read-ADLabConfigHashtable $retirementPath
        $retirements.retirements = @(Add-ADLabListItem $retirements.retirements @{
            objectId = $id; objectType = $ObjectType; action = 'delete'
        })
        Write-ADLabConfigHashtable $retirementPath $retirements
    }}

function Merge-ADLabDemoProfile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigRoot,
        [Parameter(Mandatory = $true)][string]$ProfileRoot
    )

    $marker = Join-Path $ConfigRoot '.demo-profile'
    if (Test-Path -LiteralPath $marker) {
        return [pscustomobject]@{ Action = 'unchanged' }
    }
    Invoke-ADLabDesiredMutation -ConfigRoot $ConfigRoot -Mutation {
        $ouPath = Join-Path $ConfigRoot 'organizational-units.json'
        $ouDocument = Read-ADLabConfigHashtable $ouPath
        $profileOus = Read-ADLabConfigHashtable (Join-Path $ProfileRoot 'organizational-units.json')
        foreach ($ou in @($profileOus.organizationalUnits)) {
            $candidate = (Get-ADLabOuPath $ou).ToLowerInvariant()
            $exists = $false
            foreach ($current in @($ouDocument.organizationalUnits)) {
                if ((Get-ADLabOuPath $current).ToLowerInvariant() -eq $candidate) { $exists = $true }
            }
            if (-not $exists) { $ouDocument.organizationalUnits = @(Add-ADLabListItem $ouDocument.organizationalUnits $ou) }
        }
        Write-ADLabConfigHashtable $ouPath $ouDocument

        $groupPath = Join-Path $ConfigRoot 'groups.json'
        $groupDocument = Read-ADLabConfigHashtable $groupPath
        $profileGroups = Read-ADLabConfigHashtable (Join-Path $ProfileRoot 'groups.json')
        foreach ($group in @($profileGroups.groups)) {
            $exists = $false
            foreach ($current in @($groupDocument.groups)) {
                if (([string]$current.name).Equals([string]$group.name, [System.StringComparison]::OrdinalIgnoreCase)) { $exists = $true }
            }
            if (-not $exists) { $groupDocument.groups = @(Add-ADLabListItem $groupDocument.groups $group) }
        }
        Write-ADLabConfigHashtable $groupPath $groupDocument

        $userPath = Join-Path $ConfigRoot 'users.json'
        $userDocument = Read-ADLabConfigHashtable $userPath
        $profileUsers = Read-ADLabConfigHashtable (Join-Path $ProfileRoot 'users.json')
        foreach ($user in @($profileUsers.users)) {
            $exists = $false
            foreach ($current in @($userDocument.users)) {
                if (([string]$current.samAccountName).Equals([string]$user.samAccountName, [System.StringComparison]::OrdinalIgnoreCase)) { $exists = $true }
            }
            if (-not $exists) { $userDocument.users = @(Add-ADLabListItem $userDocument.users $user) }
        }
        Write-ADLabConfigHashtable $userPath $userDocument

        $computerPath = Join-Path $ConfigRoot 'computers.json'
        if (-not (Test-Path -LiteralPath $computerPath)) { Write-ADLabConfigHashtable $computerPath @{ computers = @() } }
        $computerDocument = Read-ADLabConfigHashtable $computerPath
        $profileComputers = Read-ADLabConfigHashtable (Join-Path $ProfileRoot 'computers.json')
        foreach ($computer in @($profileComputers.computers)) {
            $exists = $false
            foreach ($current in @($computerDocument.computers)) {
                if (([string]$current.name).Equals([string]$computer.name, [System.StringComparison]::OrdinalIgnoreCase)) { $exists = $true }
            }
            if (-not $exists) { $computerDocument.computers = @(Add-ADLabListItem $computerDocument.computers $computer) }
        }
        Write-ADLabConfigHashtable -Path $computerPath -Value $computerDocument
    }
    $encoding = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($marker, "empresa-demo`n", $encoding)
    return [pscustomobject]@{ Action = 'merged' }
}
