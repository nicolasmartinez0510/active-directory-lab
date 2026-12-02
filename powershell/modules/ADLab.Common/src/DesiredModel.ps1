Set-StrictMode -Version 3.0

function Get-ADLabMapValue {
    param($Object, [string]$Name, $Default = $null)

    if ($null -eq $Object) { return $Default }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.ContainsKey($Name)) { return $Object[$Name] }
        return $Default
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $Default }
    return $property.Value
}

function Get-ADLabDepartmentForOu {
    param([string]$Path)

    switch ($Path) {
        'Users/Administration' { return 'IT' }
        'Users/IT' { return 'IT' }
        'Users/Development' { return 'Development' }
        'Users/HumanResources' { return 'Human Resources' }
        'Users/Finance' { return 'Finance' }
        'Users/Management' { return 'Management' }
        default { return $null }
    }
}

function Get-ADLabSortedIds {
    param($Values)

    $items = New-Object System.Collections.Generic.List[string]
    foreach ($value in @(ConvertTo-ADLabArray $Values)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$value)) {
            $items.Add([string]$value)
        }
    }
    return @($items | Sort-Object -Unique)
}

function Test-ADLabGroupNesting {
    param([string]$ContainerScope, [string]$MemberScope)

    switch ($ContainerScope) {
        'Global' { return $MemberScope -eq 'Global' }
        'Universal' { return @('Global', 'Universal') -contains $MemberScope }
        'DomainLocal' { return @('Global', 'Universal', 'DomainLocal') -contains $MemberScope }
        default { return $false }
    }
}

function Get-ADLabSchemaRoot {
    return (Join-Path (Get-ADLabRepositoryRoot) 'config/schemas')
}

function Read-ADLabOptionalJson {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return $null
    }
    return (Read-ADLabJson -Path $Path)
}

function Add-ADLabModelError {
    param($Errors, [string]$Message)
    if (-not [string]::IsNullOrWhiteSpace($Message)) {
        $Errors.Add($Message)
    }
}

function Test-ADLabFunctionalConfiguration {
    <#
    .SYNOPSIS
    Validates a desired-state directory for the simulated functional model.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigRoot
    )

    $errors = New-Object System.Collections.Generic.List[string]
    $root = (Resolve-Path -LiteralPath $ConfigRoot).Path
    $schemaRoot = Get-ADLabSchemaRoot
    $required = @{
        domain = 'domain.json'
        ous    = 'organizational-units.json'
        groups = 'groups.json'
        users  = 'users.json'
        policies = 'policies.json'
    }
    $loaded = @{}
    foreach ($key in @($required.Keys)) {
        $path = Join-Path $root $required[$key]
        if (-not (Test-Path -LiteralPath $path)) {
            Add-ADLabModelError $errors "Missing configuration file $($required[$key])."
            continue
        }
        try {
            $loaded[$key] = Read-ADLabJson -Path $path
        }
        catch {
            Add-ADLabModelError $errors "Invalid JSON in $($required[$key]): $($_.Exception.Message)"
        }
    }

    $computerDocument = $null
    $computerPath = Join-Path $root 'computers.json'
    if (Test-Path -LiteralPath $computerPath) {
        try {
            $computerDocument = Read-ADLabJson -Path $computerPath
        }
        catch {
            Add-ADLabModelError $errors "Invalid JSON in computers.json: $($_.Exception.Message)"
        }
    }
    $retirementDocument = $null
    $retirementPath = Join-Path $root 'retirements.json'
    if (Test-Path -LiteralPath $retirementPath) {
        try {
            $retirementDocument = Read-ADLabJson -Path $retirementPath
        }
        catch {
            Add-ADLabModelError $errors "Invalid JSON in retirements.json: $($_.Exception.Message)"
        }
    }

    if ($loaded.Count -lt $required.Count) {
        return [pscustomobject]@{ IsValid = $false; Errors = @($errors); Model = $null }
    }

    $schemaMap = @{
        domain   = (Join-Path $schemaRoot 'domain.schema.json')
        ous      = (Join-Path $schemaRoot 'organizational-units.schema.json')
        groups   = (Join-Path $schemaRoot 'functional/groups.schema.json')
        users    = (Join-Path $schemaRoot 'functional/users.schema.json')
        policies = (Join-Path $schemaRoot 'policies.schema.json')
    }
    foreach ($key in @($schemaMap.Keys)) {
        foreach ($message in @(Test-ADLabSchemaFile -Json $loaded[$key].Raw -SchemaPath $schemaMap[$key] -Name $required[$key])) {
            Add-ADLabModelError $errors $message
        }
    }
    if ($null -ne $computerDocument) {
        foreach ($message in @(Test-ADLabSchemaFile -Json $computerDocument.Raw -SchemaPath (Join-Path $schemaRoot 'functional/computers.schema.json') -Name 'computers.json')) {
            Add-ADLabModelError $errors $message
        }
    }

    $domainRaw = ConvertTo-ADLabHashtable $loaded.domain.Data
    $domainFqdn = [string](Get-ADLabMapValue $domainRaw 'domainFqdn' '')
    if ($domainFqdn -notmatch '\.test$') {
        Add-ADLabModelError $errors 'The lab domain must use the reserved .test namespace.'
    }
    $future = Get-ADLabMapValue $domainRaw 'futureDomainController' @{}
    if ([bool](Get-ADLabMapValue $future 'deployed' $false)) {
        Add-ADLabModelError $errors 'DC02 is not deployed in this stage.'
    }

    $domainDn = Get-ADLabDomainDistinguishedName -DomainFqdn $domainFqdn
    $ouItems = @(ConvertTo-ADLabArray (Get-ADLabMapValue (ConvertTo-ADLabHashtable $loaded.ous.Data) 'organizationalUnits' @()))
    $ouByPath = @{}
    foreach ($ou in $ouItems) {
        $path = Get-ADLabOuPath $ou
        $key = $path.ToLowerInvariant()
        if ($ouByPath.ContainsKey($key)) {
            Add-ADLabModelError $errors "Duplicate organizational unit path '$path'."
            continue
        }
        $parentPath = [string](Get-ADLabMapValue $ou 'parent' '')
        $parentId = $null
        if (-not [string]::IsNullOrEmpty($parentPath)) {
            $parentId = 'ou:' + $parentPath.ToLowerInvariant()
        }
        $ouByPath[$key] = @{
            id                               = 'ou:' + $key
            objectType                       = 'organizationalUnit'
            name                             = [string]$ou.name
            parentPath                       = $parentPath
            parentId                         = $parentId
            path                             = $path
            description                      = [string]$ou.description
            distinguishedName                = (Get-ADLabDnFromOuPath -Path $path -DomainDistinguishedName $domainDn)
            protectedFromAccidentalDeletion  = $true
            simulated                        = $true
        }
    }
    foreach ($ou in @($ouByPath.Values)) {
        if (-not [string]::IsNullOrEmpty([string]$ou.parentPath) -and -not $ouByPath.ContainsKey([string]$ou.parentPath.ToLowerInvariant())) {
            Add-ADLabModelError $errors "Organizational unit '$($ou.name)' references missing parent '$($ou.parentPath)'."
        }
        $seen = @{}
        $cursor = $ou
        while ($null -ne $cursor) {
            if ($seen.ContainsKey([string]$cursor.id)) {
                Add-ADLabModelError $errors "Organizational unit '$($ou.path)' is part of a circular hierarchy."
                break
            }
            $seen[[string]$cursor.id] = $true
            if ([string]::IsNullOrEmpty([string]$cursor.parentPath)) { break }
            $parentKey = ([string]$cursor.parentPath).ToLowerInvariant()
            if (-not $ouByPath.ContainsKey($parentKey)) { break }
            $cursor = $ouByPath[$parentKey]
        }
    }

    $forbiddenGroups = @('Domain Admins', 'Enterprise Admins', 'Schema Admins', 'Administrators', 'Domain Users')
    $groupItems = @(ConvertTo-ADLabArray (Get-ADLabMapValue (ConvertTo-ADLabHashtable $loaded.groups.Data) 'groups' @()))
    $groupByName = @{}
    foreach ($group in $groupItems) {
        $name = [string]$group.name
        $key = $name.ToLowerInvariant()
        if ($groupByName.ContainsKey($key)) {
            Add-ADLabModelError $errors "Duplicate group '$name'."
            continue
        }
        if (@($forbiddenGroups | Where-Object { $_.Equals($name, [System.StringComparison]::OrdinalIgnoreCase) }).Count -gt 0) {
            Add-ADLabModelError $errors "Refusing to create privileged built-in group '$name'."
        }
        $ouPath = [string]$group.organizationalUnit
        if (-not $ouByPath.ContainsKey($ouPath.ToLowerInvariant())) {
            Add-ADLabModelError $errors "Group '$name' references missing OU '$ouPath'."
        }
        $scope = [string]$group.scope
        $category = [string]$group.category
        $accessModel = [string](Get-ADLabMapValue $group 'accessModel' 'none')
        if ([string]::IsNullOrWhiteSpace($accessModel)) { $accessModel = 'none' }
        if ($accessModel -eq 'role' -and ($scope -ne 'Global' -or $category -ne 'Security')) {
            Add-ADLabModelError $errors "Role group '$name' must be a global security group."
        }
        if ($accessModel -eq 'resource' -and ($scope -ne 'DomainLocal' -or $category -ne 'Security')) {
            Add-ADLabModelError $errors "Resource group '$name' must be a domain local security group."
        }
        $groupByName[$key] = @{
            id                  = 'group:' + $key
            objectType          = 'group'
            name                = $name
            scope               = $scope
            category            = $category
            accessModel         = $accessModel
            organizationalUnit  = $ouPath
            ouId                = $(if ($ouByPath.ContainsKey($ouPath.ToLowerInvariant())) { $ouByPath[$ouPath.ToLowerInvariant()].id } else { $null })
            distinguishedName   = $(if ($ouByPath.ContainsKey($ouPath.ToLowerInvariant())) { 'CN=' + (ConvertTo-ADLabEscapedRdn $name) + ',' + $ouByPath[$ouPath.ToLowerInvariant()].distinguishedName } else { $null })
            description         = [string]$group.description
            memberNames         = @(Get-ADLabSortedIds (Get-ADLabMapValue $group 'members' @()))
            memberIds           = @()
            simulated           = $true
        }
    }

    foreach ($group in @($groupByName.Values)) {
        $resolved = New-Object System.Collections.Generic.List[string]
        foreach ($memberName in @($group.memberNames)) {
            $memberKey = $memberName.ToLowerInvariant()
            if (-not $groupByName.ContainsKey($memberKey)) {
                Add-ADLabModelError $errors "Group '$($group.name)' references missing group '$memberName'."
                continue
            }
            $member = $groupByName[$memberKey]
            if ($member.id -eq $group.id) {
                Add-ADLabModelError $errors "Group '$($group.name)' cannot contain itself."
                continue
            }
            if ($group.category -eq 'Security' -and $member.category -ne 'Security') {
                Add-ADLabModelError $errors "Security group '$($group.name)' cannot contain distribution group '$($member.name)'."
            }
            elseif ($group.category -eq 'Distribution' -and $member.category -ne 'Distribution') {
                Add-ADLabModelError $errors "Distribution group '$($group.name)' cannot contain security group '$($member.name)'."
            }
            if (-not (Test-ADLabGroupNesting -ContainerScope $group.scope -MemberScope $member.scope)) {
                Add-ADLabModelError $errors "Group '$($group.name)' ($($group.scope)) cannot contain '$($member.name)' ($($member.scope))."
            }
            if ($group.accessModel -eq 'resource' -and $member.scope -ne 'Global') {
                Add-ADLabModelError $errors "Resource group '$($group.name)' only accepts global groups in the AGDLP model."
            }
            $resolved.Add([string]$member.id)
        }
        $group.memberIds = @(Get-ADLabSortedIds $resolved)
        $group.Remove('memberNames')
    }

    $groupById = @{}
    foreach ($group in @($groupByName.Values)) { $groupById[[string]$group.id] = $group }
    $visitedGroups = @{}
    foreach ($origin in @($groupById.Keys | Sort-Object)) {
        if ($visitedGroups.ContainsKey([string]$origin)) { continue }
        $frames = New-Object System.Collections.Generic.Stack[object]
        $originTrail = New-Object System.Collections.Generic.List[string]
        $originTrail.Add([string]$origin)
        $frames.Push(@{ id = [string]$origin; index = 0; trail = $originTrail })
        while ($frames.Count -gt 0) {
            $frame = $frames.Pop()
            $groupId = [string]$frame.id
            $members = @()
            if ($groupById.ContainsKey($groupId)) { $members = @($groupById[$groupId].memberIds) }
            if ([int]$frame.index -ge @($members).Count) {
                $visitedGroups[$groupId] = $true
                continue
            }
            $memberId = [string]$members[[int]$frame.index]
            $frames.Push(@{ id = $groupId; index = ([int]$frame.index + 1); trail = $frame.trail })
            $alreadyOnTrail = $false
            foreach ($trailId in @($frame.trail)) {
                if ($trailId -eq $memberId) { $alreadyOnTrail = $true }
            }
            if ($alreadyOnTrail) {
                Add-ADLabModelError $errors "Circular group membership detected at '$memberId'."
                continue
            }
            if ($visitedGroups.ContainsKey($memberId)) { continue }
            $childTrail = New-Object System.Collections.Generic.List[string]
            foreach ($trailId in @($frame.trail)) { $childTrail.Add([string]$trailId) }
            $childTrail.Add($memberId)
            $frames.Push(@{ id = $memberId; index = 0; trail = $childTrail })
        }
    }

    $reservedAccounts = @('administrator', 'guest', 'krbtgt')
    $userItems = @(ConvertTo-ADLabArray (Get-ADLabMapValue (ConvertTo-ADLabHashtable $loaded.users.Data) 'users' @()))
    $userBySam = @{}
    $upnByValue = @{}
    $suffix = '@' + $domainFqdn
    foreach ($user in $userItems) {
        $sam = [string]$user.samAccountName
        $samKey = $sam.ToLowerInvariant()
        if ($userBySam.ContainsKey($samKey)) {
            Add-ADLabModelError $errors "Duplicate account '$sam'."
            continue
        }
        if (@($reservedAccounts | Where-Object { $_.Equals($sam, [System.StringComparison]::OrdinalIgnoreCase) }).Count -gt 0) {
            Add-ADLabModelError $errors "Refusing reserved account name '$sam'."
        }
        $upn = [string]$user.userPrincipalName
        if (-not $upn.EndsWith($suffix, [System.StringComparison]::OrdinalIgnoreCase)) {
            Add-ADLabModelError $errors "Account '$sam' must use the lab UPN suffix."
        }
        if ($upn -ne ($sam + $suffix)) {
            Add-ADLabModelError $errors "Account '$sam' has a UPN that does not match its samAccountName."
        }
        $upnKey = $upn.ToLowerInvariant()
        if ($upnByValue.ContainsKey($upnKey)) {
            Add-ADLabModelError $errors "Duplicate user principal name '$upn'."
        }
        $upnByValue[$upnKey] = $sam
        $ouPath = [string]$user.organizationalUnit
        if (-not $ouByPath.ContainsKey($ouPath.ToLowerInvariant())) {
            Add-ADLabModelError $errors "Account '$sam' references missing OU '$ouPath'."
        }
        $groupIds = New-Object System.Collections.Generic.List[string]
        foreach ($membership in @(ConvertTo-ADLabArray (Get-ADLabMapValue $user 'groups' @()))) {
            $membershipName = [string]$membership
            if (@($forbiddenGroups | Where-Object { $_.Equals($membershipName, [System.StringComparison]::OrdinalIgnoreCase) }).Count -gt 0) {
                Add-ADLabModelError $errors "Account '$sam' must not be added to '$membershipName'."
                continue
            }
            $membershipKey = $membershipName.ToLowerInvariant()
            if (-not $groupByName.ContainsKey($membershipKey)) {
                Add-ADLabModelError $errors "Account '$sam' references missing group '$membershipName'."
                continue
            }
            $target = $groupByName[$membershipKey]
            if ($target.accessModel -eq 'resource') {
                Add-ADLabModelError $errors "Account '$sam' cannot be a direct member of resource group '$($target.name)'. Use a global role group (AGDLP)."
            }
            $groupIds.Add([string]$target.id)
        }
        $accountType = [string]$user.accountType
        $enabled = [bool]$user.enabled
        $resolvedGroups = @(Get-ADLabSortedIds $groupIds)
        if (-not $enabled) {
            if ($resolvedGroups.Count -gt 0) {
                Add-ADLabModelError $errors "Disabled account '$sam' must not keep group memberships."
            }
        }
        elseif ($accountType -eq 'administrative') {
            $onlyDelegated = $resolvedGroups.Count -eq 1 -and $resolvedGroups[0] -eq 'group:it-administrators'
            if (-not $onlyDelegated) {
                Add-ADLabModelError $errors "Administrative account '$sam' must belong only to IT-Administrators."
            }
            if ($ouPath -ne 'Users/Administration') {
                Add-ADLabModelError $errors "Administrative account '$sam' must live in Users/Administration."
            }
        }
        elseif ($accountType -eq 'standard') {
            $hasStandard = @($resolvedGroups | Where-Object { $_ -eq 'group:standard-users' }).Count -gt 0
            $hasAdmin = @($resolvedGroups | Where-Object { $_ -eq 'group:it-administrators' }).Count -gt 0
            if ($hasAdmin -or -not $hasStandard) {
                Add-ADLabModelError $errors "Standard account '$sam' must stay out of IT-Administrators and belong to Standard-Users."
            }
        }
        elseif ($accountType -eq 'service') {
            if ($ouPath -ne 'ServiceAccounts') {
                Add-ADLabModelError $errors "Service account '$sam' must live in ServiceAccounts."
            }
            $privileged = @($resolvedGroups | Where-Object { $_ -eq 'group:it-administrators' -or $_ -eq 'group:standard-users' })
            if ($privileged.Count -gt 0 -or $resolvedGroups.Count -lt 1) {
                Add-ADLabModelError $errors "Service account '$sam' must belong only to a non-administrative service group."
            }
        }
        $mappedDepartment = Get-ADLabDepartmentForOu $ouPath
        $declaredDepartment = Get-ADLabMapValue $user 'department' $null
        if ($null -ne $mappedDepartment -and $null -ne $declaredDepartment -and [string]$declaredDepartment -ne $mappedDepartment) {
            Add-ADLabModelError $errors "Account '$sam' department '$declaredDepartment' does not match OU '$ouPath'."
        }
        $department = $mappedDepartment
        if ($null -eq $department -and $null -ne $declaredDepartment) { $department = [string]$declaredDepartment }
        if ($null -eq $department) { $department = 'Unassigned' }
        $ouObject = $null
        if ($ouByPath.ContainsKey($ouPath.ToLowerInvariant())) { $ouObject = $ouByPath[$ouPath.ToLowerInvariant()] }
        $displayName = [string]$user.displayName
        $userBySam[$samKey] = @{
            id                    = 'user:' + $samKey
            objectType            = 'user'
            samAccountName        = $sam
            userPrincipalName     = $upn
            givenName             = [string]$user.givenName
            surname               = [string]$user.surname
            displayName           = $displayName
            description           = [string]$user.description
            department            = $department
            organizationalUnit    = $ouPath
            ouId                  = $(if ($ouObject) { $ouObject.id } else { $null })
            distinguishedName     = $(if ($ouObject) { 'CN=' + (ConvertTo-ADLabEscapedRdn $displayName) + ',' + $ouObject.distinguishedName } else { $null })
            groupIds              = $resolvedGroups
            enabled               = $enabled
            accountType           = $accountType
            changePasswordAtLogon = [bool]$user.changePasswordAtLogon
            passwordNeverExpires  = [bool]$user.passwordNeverExpires
            credentialStatus      = 'not-simulated'
            simulated             = $true
        }
    }

    $passwordSource = ConvertTo-ADLabHashtable $loaded.policies.Data
    $passwordPolicy = Get-ADLabMapValue $passwordSource 'passwordPolicy' @{}
    if ([string](Get-ADLabMapValue $passwordPolicy 'scope' '') -ne 'domain') {
        Add-ADLabModelError $errors 'The account password policy must be scoped to the domain, not to an OU GPO.'
    }
    if ([int](Get-ADLabMapValue $passwordPolicy 'minPasswordLength' 0) -lt 14) {
        Add-ADLabModelError $errors 'The domain password length must be at least 14 characters.'
    }
    if ([int](Get-ADLabMapValue $passwordPolicy 'minPasswordAgeDays' 0) -ge [int](Get-ADLabMapValue $passwordPolicy 'maxPasswordAgeDays' 0)) {
        Add-ADLabModelError $errors 'Minimum password age must be lower than maximum password age.'
    }
    if ([int](Get-ADLabMapValue $passwordPolicy 'lockoutObservationWindowMinutes' 0) -gt [int](Get-ADLabMapValue $passwordPolicy 'lockoutDurationMinutes' 0)) {
        Add-ADLabModelError $errors 'Lockout observation window cannot exceed lockout duration.'
    }

    $allowList = Get-ADLabRegistryAllowList
    $policyItems = @(ConvertTo-ADLabArray (Get-ADLabMapValue $passwordSource 'groupPolicies' @()))
    $policyByName = @{}
    $linkOrders = @{}
    foreach ($policy in $policyItems) {
        $name = [string]$policy.name
        $key = $name.ToLowerInvariant()
        if ($policyByName.ContainsKey($key)) {
            Add-ADLabModelError $errors "Duplicate GPO '$name'."
            continue
        }
        $registry = @()
        $rawRegistry = Get-ADLabMapValue $policy 'registry' $null
        if ($null -ne $rawRegistry) { $registry = @(ConvertTo-ADLabArray $rawRegistry) }
        $status = [string]$policy.status
        $enabled = [bool]$policy.enabled
        $action = 'skip'
        $implementation = 'pending-design'
        if ($status -eq 'disabled-pending-design') {
            if ($enabled) { Add-ADLabModelError $errors "$name is pending design and must stay disabled." }
            if ($name -eq 'GPO-SEC-BitLocker' -and $registry.Count -gt 0) {
                Add-ADLabModelError $errors 'BitLocker registry values are rejected until recovery escrow is designed.'
            }
            $action = 'skip'
            $implementation = 'pending-design'
        }
        elseif ($status -eq 'shell-pending-validation') {
            if (-not $enabled -or $registry.Count -gt 0) { Add-ADLabModelError $errors "$name must remain an empty shell." }
            $action = 'create-shell'
            $implementation = 'pending-validation'
        }
        elseif ($status -eq 'registry-defined') {
            if (-not $enabled -or $registry.Count -eq 0) { Add-ADLabModelError $errors "$name must contain reviewed registry values." }
            $action = 'apply-registry'
            $implementation = 'declarative-registry'
        }
        else {
            Add-ADLabModelError $errors "Unknown policy status '$status'."
        }
        if ($name -eq 'GPO-SEC-BitLocker' -and ($enabled -or $status -ne 'disabled-pending-design')) {
            Add-ADLabModelError $errors 'BitLocker stays disabled until recovery escrow is designed.'
        }
        $normalizedRegistry = New-Object System.Collections.Generic.List[object]
        foreach ($entry in $registry) {
            $allowKey = '{0}|{1}' -f [string]$entry.key, [string]$entry.valueName
            $entryValue = [int]$entry.value
            if (-not $allowList.ContainsKey($allowKey) -or $allowList[$allowKey] -notcontains $entryValue) {
                Add-ADLabModelError $errors "Registry value '$allowKey'=$entryValue is not in the reviewed allow list."
            }
            $normalizedRegistry.Add(@{
                key       = [string]$entry.key
                valueName = [string]$entry.valueName
                type      = [string]$entry.type
                value     = $entryValue
                reference = [string]$entry.reference
            })
        }
        $link = $null
        $rawLink = Get-ADLabMapValue $policy 'link' $null
        if ($null -ne $rawLink) {
            $linkOu = [string]$rawLink.organizationalUnit
            $linkEnabled = [bool]$rawLink.enabled
            if ($linkOu -ne 'Computers/Testing') {
                Add-ADLabModelError $errors "$name can be linked only to Computers/Testing."
            }
            if (-not $ouByPath.ContainsKey($linkOu.ToLowerInvariant())) {
                Add-ADLabModelError $errors "$name references missing link target '$linkOu'."
            }
            $linkDn = Get-ADLabDnFromOuPath -Path $linkOu -DomainDistinguishedName $domainDn
            if ($linkDn -eq $domainDn) {
                Add-ADLabModelError $errors "Refusing to link $name at the domain root."
            }
            $orderKey = [string][int]$rawLink.order
            if ($linkOrders.ContainsKey($orderKey)) {
                Add-ADLabModelError $errors "Duplicate GPO link order $orderKey."
            }
            $linkOrders[$orderKey] = $name
            $link = @{
                organizationalUnit = $linkOu
                ouId               = $(if ($ouByPath.ContainsKey($linkOu.ToLowerInvariant())) { $ouByPath[$linkOu.ToLowerInvariant()].id } else { $null })
                enabled            = $linkEnabled
                order              = [int]$rawLink.order
                distinguishedName  = $linkDn
            }
        }
        $permissions = $null
        $rawPermissions = Get-ADLabMapValue $policy 'permissions' $null
        if ($null -ne $rawPermissions) {
            $applyIds = New-Object System.Collections.Generic.List[string]
            foreach ($applyGroup in @(ConvertTo-ADLabArray (Get-ADLabMapValue $rawPermissions 'applyGroups' @()))) {
                $applyKey = ([string]$applyGroup).ToLowerInvariant()
                if (-not $groupByName.ContainsKey($applyKey)) {
                    Add-ADLabModelError $errors "$name applies to missing group '$applyGroup'."
                    continue
                }
                $applyIds.Add([string]$groupByName[$applyKey].id)
            }
            $permissions = @{
                applyGroups                    = @(Get-ADLabSortedIds $applyIds)
                replaceAuthenticatedUsersApply = [bool](Get-ADLabMapValue $rawPermissions 'replaceAuthenticatedUsersApply' $false)
            }
        }
        $policyByName[$key] = @{
            id               = 'policy:' + $key
            objectType       = 'policy'
            name             = $name
            responsibility   = [string]$policy.responsibility
            status           = $status
            implementation   = $implementation
            action           = $action
            enabled          = $enabled
            notes            = [string]$policy.notes
            link             = $link
            permissions      = $permissions
            registry         = @($normalizedRegistry.ToArray())
            appliedOnWindows = $false
            simulated        = $true
        }
    }

    $computerByName = @{}
    $reservedComputers = @('DC01', 'DC02', 'CLIENT01')
    if ($null -ne $computerDocument) {
        $computerItems = @(ConvertTo-ADLabArray (Get-ADLabMapValue (ConvertTo-ADLabHashtable $computerDocument.Data) 'computers' @()))
        foreach ($computer in $computerItems) {
            $name = [string]$computer.name
            $key = $name.ToLowerInvariant()
            if ($computerByName.ContainsKey($key)) {
                Add-ADLabModelError $errors "Duplicate computer '$name'."
                continue
            }
            if (@($reservedComputers | Where-Object { $_.Equals($name, [System.StringComparison]::OrdinalIgnoreCase) }).Count -gt 0) {
                Add-ADLabModelError $errors "Refusing infrastructure name '$name' as a simulated computer account."
            }
            $ouPath = [string]$computer.organizationalUnit
            $className = [string]$computer.class
            $classAllowed = switch ($className) {
                'workstation' { @('Computers/Workstations', 'Computers/Notebooks') -contains $ouPath }
                'server' { $ouPath -eq 'Servers' }
                'testing' { $ouPath -eq 'Computers/Testing' }
                default { $false }
            }
            if (-not $ouByPath.ContainsKey($ouPath.ToLowerInvariant())) {
                Add-ADLabModelError $errors "Computer '$name' references missing OU '$ouPath'."
            }
            elseif (-not $classAllowed) {
                Add-ADLabModelError $errors "Computer '$name' class '$className' does not belong in '$ouPath'."
            }
            $ouObject = $null
            if ($ouByPath.ContainsKey($ouPath.ToLowerInvariant())) { $ouObject = $ouByPath[$ouPath.ToLowerInvariant()] }
            $computerByName[$key] = @{
                id                 = 'computer:' + $key
                objectType         = 'computer'
                name               = $name
                samAccountName     = $name + '$'
                class              = $className
                description        = [string]$computer.description
                organizationalUnit = $ouPath
                ouId               = $(if ($ouObject) { $ouObject.id } else { $null })
                distinguishedName  = $(if ($ouObject) { 'CN=' + (ConvertTo-ADLabEscapedRdn $name) + ',' + $ouObject.distinguishedName } else { $null })
                enabled            = [bool]$computer.enabled
                domainJoined       = $false
                simulated          = $true
            }
        }
    }

    $retirements = @{}
    if ($null -ne $retirementDocument) {
        $retirementItems = @(ConvertTo-ADLabArray (Get-ADLabMapValue (ConvertTo-ADLabHashtable $retirementDocument.Data) 'retirements' @()))
        foreach ($retirement in $retirementItems) {
            $objectId = [string](Get-ADLabMapValue $retirement 'objectId' '')
            $objectType = [string](Get-ADLabMapValue $retirement 'objectType' '')
            $action = [string](Get-ADLabMapValue $retirement 'action' '')
            if ($action -ne 'delete' -or [string]::IsNullOrWhiteSpace($objectId)) {
                Add-ADLabModelError $errors 'A retirement entry must name an object and use the delete action.'
                continue
            }
            if (@('organizationalUnit', 'user', 'group', 'computer', 'policy') -notcontains $objectType) {
                Add-ADLabModelError $errors "Retirement object type '$objectType' is not supported."
                continue
            }
            $retirements[$objectId.ToLowerInvariant()] = @{
                objectId   = $objectId.ToLowerInvariant()
                objectType = $objectType
                action     = 'delete'
            }
        }
    }

    $domain = @{
        fqdn                 = $domainFqdn
        netbiosName          = [string](Get-ADLabMapValue $domainRaw 'netbiosName' '')
        distinguishedName    = $domainDn
        passwordPolicy       = @{
            scope                            = [string](Get-ADLabMapValue $passwordPolicy 'scope' '')
            minPasswordLength                = [int](Get-ADLabMapValue $passwordPolicy 'minPasswordLength' 0)
            complexityEnabled                = [bool](Get-ADLabMapValue $passwordPolicy 'complexityEnabled' $true)
            passwordHistoryCount             = [int](Get-ADLabMapValue $passwordPolicy 'passwordHistoryCount' 0)
            maxPasswordAgeDays               = [int](Get-ADLabMapValue $passwordPolicy 'maxPasswordAgeDays' 0)
            minPasswordAgeDays               = [int](Get-ADLabMapValue $passwordPolicy 'minPasswordAgeDays' 0)
            lockoutThreshold                 = [int](Get-ADLabMapValue $passwordPolicy 'lockoutThreshold' 0)
            lockoutDurationMinutes           = [int](Get-ADLabMapValue $passwordPolicy 'lockoutDurationMinutes' 0)
            lockoutObservationWindowMinutes  = [int](Get-ADLabMapValue $passwordPolicy 'lockoutObservationWindowMinutes' 0)
            reversibleEncryptionEnabled      = [bool](Get-ADLabMapValue $passwordPolicy 'reversibleEncryptionEnabled' $false)
        }
        simulated            = $true
        directoryKind        = 'mock'
    }

    $model = @{
        domain              = $domain
        organizationalUnits = $ouByPath
        groups              = @{}
        users               = $userBySam
        computers           = $computerByName
        policies            = $policyByName
        retirements         = $retirements
    }
    foreach ($group in @($groupByName.Values)) {
        $model.groups[[string]$group.id] = $group
    }
    $indexedUsers = @{}
    foreach ($user in @($userBySam.Values)) { $indexedUsers[[string]$user.id] = $user }
    $model.users = $indexedUsers
    $indexedComputers = @{}
    foreach ($computer in @($computerByName.Values)) { $indexedComputers[[string]$computer.id] = $computer }
    $model.computers = $indexedComputers
    $indexedPolicies = @{}
    foreach ($policy in @($policyByName.Values)) { $indexedPolicies[[string]$policy.id] = $policy }
    $model.policies = $indexedPolicies
    $indexedOus = @{}
    foreach ($ou in @($ouByPath.Values)) { $indexedOus[[string]$ou.id] = $ou }
    $model.organizationalUnits = $indexedOus

    $valid = $errors.Count -eq 0
    return [pscustomobject]@{
        IsValid = $valid
        Errors  = @($errors)
        Model   = $(if ($valid) { $model } else { $null })
    }
}

function Get-ADLabDesiredModel {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigRoot
    )

    $result = Test-ADLabFunctionalConfiguration -ConfigRoot $ConfigRoot
    if (-not $result.IsValid) {
        $message = ($result.Errors -join [Environment]::NewLine)
        throw "Active Directory desired state is invalid.`n$message"
    }
    return $result.Model
}

function Get-ADLabApplicablePolicies {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $State,
        [string]$OrganizationalUnit,
        [string]$ComputerId
    )

    $objects = $State.objects
    $path = $OrganizationalUnit
    if ($ComputerId) {
        $computerKey = $ComputerId.ToLowerInvariant()
        if (-not $computerKey.StartsWith('computer:')) { $computerKey = 'computer:' + $computerKey }
        $computer = $null
        if ($objects.computers.ContainsKey($computerKey)) { $computer = $objects.computers[$computerKey] }
        if ($null -eq $computer) { throw "ADLAB_NOT_FOUND: computer '$ComputerId' is not in the simulated directory." }
        $path = [string]$computer.organizationalUnit
    }
    if ([string]::IsNullOrWhiteSpace($path)) { throw 'ADLAB_NOT_FOUND: an organizational unit or computer is required.' }

    $chain = New-Object System.Collections.Generic.List[string]
    $cursor = $path
    while (-not [string]::IsNullOrWhiteSpace($cursor)) {
        $chain.Add($cursor)
        $ou = @($objects.organizationalUnits.Values | Where-Object { [string]$_.path -eq $cursor })
        if ($ou.Count -eq 0 -or [string]::IsNullOrEmpty([string]$ou[0].parentPath)) { break }
        $cursor = [string]$ou[0].parentPath
    }

    $links = New-Object System.Collections.Generic.List[object]
    foreach ($policy in @($objects.policies.Values)) {
        $link = Get-ADLabMapValue $policy 'link' $null
        if ($null -eq $link -or -not [bool](Get-ADLabMapValue $link 'enabled' $false)) { continue }
        $linkOu = [string](Get-ADLabMapValue $link 'organizationalUnit' '')
        if ($chain -notcontains $linkOu) { continue }
        $distance = 0
        for ($index = 0; $index -lt $chain.Count; $index++) {
            if ($chain[$index] -eq $linkOu) { $distance = $index; break }
        }
        $links.Add([pscustomobject]@{
            policyId                 = [string]$policy.id
            name                     = [string]$policy.name
            sourceOrganizationalUnit = $linkOu
            order                    = [int](Get-ADLabMapValue $link 'order' 0)
            distance                 = $distance
            implementation           = [string](Get-ADLabMapValue $policy 'implementation' '')
            appliedOnWindows         = $false
        })
    }
    $ordered = @($links | Sort-Object distance, order, name)
    return [pscustomobject]@{
        organizationalUnit = $path
        computerId         = $ComputerId
        evaluated          = $false
        simulated          = $true
        inheritance        = 'ancestor-chain'
        unsupported        = @('block-inheritance', 'enforced-links', 'security-filtering', 'wmi-filter', 'loopback', 'lsdo-precedence')
        domainPasswordPolicy = $(if ($null -ne $State.domain) { $State.domain.passwordPolicy } else { $null })
        links              = $ordered
    }
}
