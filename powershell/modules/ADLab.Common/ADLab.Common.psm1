Set-StrictMode -Version 3.0

$script:ADLabLogPath = $null

function Get-ADLabRepositoryRoot {
    [CmdletBinding()]
    param()

    return (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../..')).Path
}

function Assert-ADLabOutsideRepository {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $full = [System.IO.Path]::GetFullPath($Path)
    $root = [System.IO.Path]::GetFullPath((Get-ADLabRepositoryRoot))
    $separator = [System.IO.Path]::DirectorySeparatorChar
    $inside = $full.Equals($root, [System.StringComparison]::OrdinalIgnoreCase) -or
        $full.StartsWith($root + $separator, [System.StringComparison]::OrdinalIgnoreCase)
    if ($inside) {
        throw "Refusing to write operational output inside the repository: $full"
    }
}

function Set-ADLabLogPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    Assert-ADLabOutsideRepository -Path $Path
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $script:ADLabLogPath = $Path
}

function Write-ADLabLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level,

        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    if ($Message -match '(?i)(password|secret)\s*[:=]') {
        $Message = 'Redacted a log message that looked like a secret assignment.'
    }

    $line = '{0} [{1}] {2}' -f (Get-Date).ToString('o'), $Level, $Message
    if ($script:ADLabLogPath) {
        Add-Content -LiteralPath $script:ADLabLogPath -Value $line -Encoding utf8
    }

    if ($Level -eq 'INFO') {
        Write-Verbose $line
    }
    else {
        Write-Warning $line
    }
}

function Get-ADLabRegistryAllowList {
    [CmdletBinding()]
    param()

    return @{
        'HKLM\SOFTWARE\Policies\Microsoft\Windows Defender|DisableAntiSpyware' = @(0)
        'HKLM\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection|DisableRealtimeMonitoring' = @(0)
        'HKLM\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection|DisableBehaviorMonitoring' = @(0)
        'HKLM\SOFTWARE\Policies\Microsoft\WindowsFirewall\DomainProfile|EnableFirewall' = @(1)
        'HKLM\SOFTWARE\Policies\Microsoft\WindowsFirewall\DomainProfile|DefaultInboundAction' = @(1)
        'HKLM\SOFTWARE\Policies\Microsoft\WindowsFirewall\PrivateProfile|EnableFirewall' = @(1)
        'HKLM\SOFTWARE\Policies\Microsoft\WindowsFirewall\PrivateProfile|DefaultInboundAction' = @(1)
        'HKLM\SOFTWARE\Policies\Microsoft\WindowsFirewall\PublicProfile|EnableFirewall' = @(1)
        'HKLM\SOFTWARE\Policies\Microsoft\WindowsFirewall\PublicProfile|DefaultInboundAction' = @(1)
        'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System|InactivityTimeoutSecs' = @(900)
        'HKLM\SOFTWARE\Policies\Microsoft\Windows\RemovableStorageDevices|Deny_All' = @(0, 1)
        'HKLM\SOFTWARE\Policies\Microsoft\Windows\Installer|DisableMSI' = @(0, 1)
        'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU|NoAutoUpdate' = @(0)
        'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU|AUOptions' = @(3)
        'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\LAPS|BackupDirectory' = @(2)
        'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\LAPS|PasswordLength' = @(20)
        'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\LAPS|PasswordAgeDays' = @(30)
    }
}

function Get-ADLabDomainDistinguishedName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$DomainFqdn
    )

    return (@($DomainFqdn.Split('.') | ForEach-Object { "DC=$_" })) -join ','
}

function Resolve-ADLabDistinguishedName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$RelativePath,

        [Parameter(Mandatory = $true)]
        [string]$DomainDistinguishedName
    )

    if ([string]::IsNullOrEmpty($RelativePath)) {
        return $DomainDistinguishedName
    }

    $parts = @($RelativePath.Split('/'))
    [array]::Reverse($parts)
    $organizationalUnits = (@($parts | ForEach-Object { "OU=$_" })) -join ','
    return "$organizationalUnits,$DomainDistinguishedName"
}

function Get-ADLabOuPath {
    param($OrganizationalUnit)

    if ([string]::IsNullOrEmpty($OrganizationalUnit.parent)) {
        return $OrganizationalUnit.name
    }
    return "$($OrganizationalUnit.parent)/$($OrganizationalUnit.name)"
}

function ConvertTo-ADLabArray {
    param($Value)

    if ($null -eq $Value) {
        return @()
    }
    return @($Value)
}

function Read-ADLabJson {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $raw = Get-Content -LiteralPath $Path -Raw -Encoding utf8
    return @{
        Raw  = $raw
        Data = ConvertFrom-Json -InputObject $raw
    }
}

function Test-ADLabSchemaFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Json,
        [Parameter(Mandatory = $true)]
        [string]$SchemaPath,
        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    if (-not (Get-Command -Name Test-Json -ErrorAction SilentlyContinue)) {
        return @("Test-Json is unavailable, so the schema for $Name was not checked.")
    }

    $valid = $false
    $detail = $null
    try {
        $valid = [bool](Test-Json -Json $Json -SchemaFile $SchemaPath -ErrorAction Stop)
    }
    catch {
        $detail = $_.Exception.Message
        $valid = $false
    }

    if ($valid) {
        return @()
    }
    if ([string]::IsNullOrEmpty($detail)) {
        return @("JSON schema validation failed for $Name.")
    }
    return @("JSON schema validation failed for ${Name}: $detail")
}

function Test-ADLabConfiguration {
    <#
    .SYNOPSIS
    Validates the declarative lab configuration and returns a directory plan.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigRoot
    )

    $errors = New-Object System.Collections.Generic.List[string]
    $root = (Resolve-Path -LiteralPath $ConfigRoot).Path
    $files = @{
        domain = 'domain.json'
        ous    = 'organizational-units.json'
        groups = 'groups.json'
        users  = 'users.json'
        policies = 'policies.json'
    }

    $loaded = @{}
    foreach ($key in $files.Keys) {
        $path = Join-Path $root $files[$key]
        if (-not (Test-Path -LiteralPath $path)) {
            $errors.Add("Missing configuration file $($files[$key]).")
            continue
        }
        $loaded[$key] = Read-ADLabJson -Path $path
        $schema = Join-Path $root ("schemas/{0}.schema.json" -f [System.IO.Path]::GetFileNameWithoutExtension($files[$key]))
        foreach ($message in @(Test-ADLabSchemaFile -Json $loaded[$key].Raw -SchemaPath $schema -Name $files[$key])) {
            $errors.Add($message)
        }
    }

    if ($loaded.Count -lt $files.Count) {
        return [pscustomobject]@{ IsValid = $false; Errors = @($errors); Plan = $null }
    }

    $domain = $loaded.domain.Data
    if ($domain.domainFqdn -notmatch '\.test$') {
        $errors.Add('The lab domain must use the reserved .test namespace.')
    }
    if ($domain.futureDomainController.deployed) {
        $errors.Add('DC02 is not deployed in this stage.')
    }

    $domainDn = Get-ADLabDomainDistinguishedName -DomainFqdn $domain.domainFqdn
    $ouItems = ConvertTo-ADLabArray $loaded.ous.Data.organizationalUnits
    $paths = @{}
    foreach ($ou in $ouItems) {
        $path = Get-ADLabOuPath -OrganizationalUnit $ou
        if ($paths.ContainsKey($path)) {
            $errors.Add("Duplicate organizational unit path '$path'.")
        }
        $paths[$path] = $ou
    }
    foreach ($ou in $ouItems) {
        if (-not [string]::IsNullOrEmpty($ou.parent) -and -not $paths.ContainsKey($ou.parent)) {
            $errors.Add("Organizational unit '$($ou.name)' references missing parent '$($ou.parent)'.")
        }
    }

    $expectedPaths = @(
        'Users', 'Users/Administration', 'Users/IT', 'Users/HumanResources', 'Users/Management',
        'Computers', 'Computers/Workstations', 'Computers/Notebooks', 'Computers/Testing',
        'Servers', 'SecurityGroups', 'ServiceAccounts', 'DisabledUsers'
    )
    foreach ($expected in $expectedPaths) {
        if (-not $paths.ContainsKey($expected)) {
            $errors.Add("Missing organizational unit '$expected'.")
        }
    }
    foreach ($actual in $paths.Keys) {
        if ($expectedPaths -notcontains $actual) {
            $errors.Add("Unexpected organizational unit '$actual'.")
        }
    }

    $orderedOus = @($ouItems | Sort-Object @{ Expression = { (Get-ADLabOuPath $_).Split('/').Count } }, @{ Expression = { Get-ADLabOuPath $_ } } | ForEach-Object {
        $path = Get-ADLabOuPath $_
        $parentDn = Resolve-ADLabDistinguishedName -RelativePath $_.parent -DomainDistinguishedName $domainDn
        [pscustomobject]@{
            Name                     = $_.name
            Parent                   = $_.parent
            Path                     = $path
            DistinguishedName        = (Resolve-ADLabDistinguishedName -RelativePath $path -DomainDistinguishedName $domainDn)
            ParentDistinguishedName  = $parentDn
            Description              = $_.description
        }
    })

    $groupItems = ConvertTo-ADLabArray $loaded.groups.Data.groups
    $groupNames = @{}
    $expectedGroups = @(
        'IT-Administrators', 'Standard-Users', 'Administration-Users', 'HR-Users',
        'Management-Users', 'USB-Allowed', 'Software-Installation-Allowed'
    )
    $forbiddenGroups = @('Domain Admins', 'Enterprise Admins', 'Schema Admins', 'Administrators', 'Domain Users')
    foreach ($group in $groupItems) {
        if ($groupNames.ContainsKey($group.name)) {
            $errors.Add("Duplicate group '$($group.name)'.")
        }
        $groupNames[$group.name] = $group
        if ($forbiddenGroups -contains $group.name) {
            $errors.Add("Refusing to create privileged built-in group '$($group.name)'.")
        }
        if (-not $paths.ContainsKey($group.organizationalUnit)) {
            $errors.Add("Group '$($group.name)' references missing OU '$($group.organizationalUnit)'.")
        }
    }
    foreach ($expected in $expectedGroups) {
        if (-not $groupNames.ContainsKey($expected)) {
            $errors.Add("Missing group '$expected'.")
        }
    }

    $plannedGroups = @($groupItems | ForEach-Object {
        [pscustomobject]@{
            Name              = $_.name
            Scope             = $_.scope
            Category          = $_.category
            Description       = $_.description
            OrganizationalUnit = $_.organizationalUnit
            DistinguishedName = $null
            ParentDistinguishedName = (Resolve-ADLabDistinguishedName -RelativePath $_.organizationalUnit -DomainDistinguishedName $domainDn)
        }
    })

    $userItems = ConvertTo-ADLabArray $loaded.users.Data.users
    $samNames = @{}
    $adminCount = 0
    $standardCount = 0
    foreach ($user in $userItems) {
        if ($samNames.ContainsKey($user.samAccountName)) {
            $errors.Add("Duplicate account '$($user.samAccountName)'.")
        }
        $samNames[$user.samAccountName] = $true
        if ($user.samAccountName -in @('administrator', 'guest', 'krbtgt')) {
            $errors.Add("Refusing reserved account name '$($user.samAccountName)'.")
        }
        $suffix = '@' + $domain.domainFqdn
        if (-not $user.userPrincipalName.EndsWith($suffix, [System.StringComparison]::OrdinalIgnoreCase)) {
            $errors.Add("Account '$($user.samAccountName)' must use the lab UPN suffix.")
        }
        if ($user.userPrincipalName -ne ($user.samAccountName + $suffix)) {
            $errors.Add("Account '$($user.samAccountName)' has a UPN that does not match its samAccountName.")
        }
        if (-not $paths.ContainsKey($user.organizationalUnit)) {
            $errors.Add("Account '$($user.samAccountName)' references missing OU '$($user.organizationalUnit)'.")
        }
        foreach ($membership in @(ConvertTo-ADLabArray $user.groups)) {
            if ($forbiddenGroups -contains $membership) {
                $errors.Add("Account '$($user.samAccountName)' must not be added to '$membership'.")
            }
            elseif (-not $groupNames.ContainsKey($membership)) {
                $errors.Add("Account '$($user.samAccountName)' references missing group '$membership'.")
            }
        }
        $memberships = @(ConvertTo-ADLabArray $user.groups)
        if ($user.accountType -eq 'administrative') {
            $adminCount++
            $onlyDelegatedAdmin = $memberships.Count -eq 1 -and $memberships[0] -eq 'IT-Administrators'
            if (-not $onlyDelegatedAdmin) {
                $errors.Add("Administrative account '$($user.samAccountName)' must belong only to IT-Administrators.")
            }
            if ($user.organizationalUnit -ne 'Users/Administration') {
                $errors.Add("Administrative account '$($user.samAccountName)' must live in Users/Administration.")
            }
        }
        else {
            $standardCount++
            if ($memberships -contains 'IT-Administrators' -or $memberships -notcontains 'Standard-Users') {
                $errors.Add("Standard account '$($user.samAccountName)' must stay out of IT-Administrators and belong to Standard-Users.")
            }
        }
    }
    if ($adminCount -ne 1 -or $standardCount -ne 3) {
        $errors.Add('The lab defines one administrative account and three standard accounts.')
    }

    $plannedUsers = @($userItems | ForEach-Object {
        [pscustomobject]@{
            SamAccountName       = $_.samAccountName
            UserPrincipalName    = $_.userPrincipalName
            GivenName            = $_.givenName
            Surname              = $_.surname
            DisplayName          = $_.displayName
            Description          = $_.description
            OrganizationalUnit   = $_.organizationalUnit
            ParentDistinguishedName = (Resolve-ADLabDistinguishedName -RelativePath $_.organizationalUnit -DomainDistinguishedName $domainDn)
            Groups               = @(ConvertTo-ADLabArray $_.groups)
            Enabled              = $_.enabled
            ChangePasswordAtLogon = $_.changePasswordAtLogon
            PasswordNeverExpires = $_.passwordNeverExpires
            AccountType          = $_.accountType
        }
    })

    $passwordPolicy = $loaded.policies.Data.passwordPolicy
    if ($passwordPolicy.scope -ne 'domain') {
        $errors.Add('The account password policy must be scoped to the domain, not to an OU GPO.')
    }
    if ([int]$passwordPolicy.minPasswordLength -lt 14) {
        $errors.Add('The domain password length must be at least 14 characters.')
    }
    if ($passwordPolicy.minPasswordAgeDays -ge $passwordPolicy.maxPasswordAgeDays) {
        $errors.Add('Minimum password age must be lower than maximum password age.')
    }
    if ($passwordPolicy.lockoutObservationWindowMinutes -gt $passwordPolicy.lockoutDurationMinutes) {
        $errors.Add('Lockout observation window cannot exceed lockout duration.')
    }

    $allowList = Get-ADLabRegistryAllowList
    $policyItems = ConvertTo-ADLabArray $loaded.policies.Data.groupPolicies
    $policyNames = @{}
    $requiredPolicies = @(
        'GPO-SEC-LocalAdministrators', 'GPO-SEC-WindowsDefender', 'GPO-SEC-Firewall',
        'GPO-SEC-ScreenLock', 'GPO-SEC-USBRestrictions', 'GPO-SEC-WindowsLAPS',
        'GPO-SEC-Audit', 'GPO-SYS-WindowsUpdate', 'GPO-SEC-SoftwareInstallation',
        'GPO-SEC-SoftwareInstallationAllow', 'GPO-SEC-USBAllow', 'GPO-SEC-BitLocker'
    )
    $linkOrders = @{}
    $plannedPolicies = @()

    foreach ($policy in $policyItems) {
        if ($policyNames.ContainsKey($policy.name)) {
            $errors.Add("Duplicate GPO '$($policy.name)'.")
        }
        $policyNames[$policy.name] = $true
        $registry = @()
        if ($policy.PSObject.Properties.Name -contains 'registry') {
            $registry = @(ConvertTo-ADLabArray $policy.registry)
        }

        $action = 'skip'
        if ($policy.status -eq 'disabled-pending-design') {
            if ($policy.enabled) {
                $errors.Add("$($policy.name) is pending design and must stay disabled.")
            }
            if ($policy.name -eq 'GPO-SEC-BitLocker' -and $registry.Count -gt 0) {
                $errors.Add('BitLocker registry values are rejected until recovery escrow is designed.')
            }
            $action = 'skip'
        }
        elseif ($policy.status -eq 'shell-pending-validation') {
            if (-not $policy.enabled -or $registry.Count -gt 0) {
                $errors.Add("$($policy.name) must remain an empty shell.")
            }
            $action = 'create-shell'
        }
        elseif ($policy.status -eq 'registry-defined') {
            if (-not $policy.enabled -or $registry.Count -eq 0) {
                $errors.Add("$($policy.name) must contain reviewed registry values.")
            }
            $action = 'apply-registry'
        }
        else {
            $errors.Add("Unknown policy status '$($policy.status)'.")
        }

        foreach ($entry in $registry) {
            $allowKey = '{0}|{1}' -f $entry.key, $entry.valueName
            if (-not $allowList.ContainsKey($allowKey) -or $allowList[$allowKey] -notcontains [int]$entry.value) {
                $errors.Add("Registry value '$allowKey'=$($entry.value) is not in the reviewed allow list.")
            }
        }

        $link = $null
        $hasLink = $policy.PSObject.Properties.Name -contains 'link' -and $null -ne $policy.link
        if ($hasLink -and $policy.link.enabled) {
            if ($policy.link.organizationalUnit -ne 'Computers/Testing') {
                $errors.Add("$($policy.name) can be linked only to Computers/Testing.")
            }
            $linkDn = Resolve-ADLabDistinguishedName -RelativePath $policy.link.organizationalUnit -DomainDistinguishedName $domainDn
            if ($linkDn -eq $domainDn) {
                $errors.Add("Refusing to link $($policy.name) at the domain root.")
            }
            if ($linkOrders.ContainsKey([string]$policy.link.order)) {
                $errors.Add("Duplicate GPO link order $($policy.link.order).")
            }
            $linkOrders[[string]$policy.link.order] = $policy.name
            $link = [pscustomobject]@{
                OrganizationalUnit = $policy.link.organizationalUnit
                Enabled            = $true
                Order              = [int]$policy.link.order
                DistinguishedName  = $linkDn
            }
        }

        $permissions = $null
        $hasPermissions = $policy.PSObject.Properties.Name -contains 'permissions' -and $null -ne $policy.permissions
        if ($hasPermissions) {
            foreach ($applyGroup in @(ConvertTo-ADLabArray $policy.permissions.applyGroups)) {
                if (-not $groupNames.ContainsKey($applyGroup)) {
                    $errors.Add("$($policy.name) applies to missing group '$applyGroup'.")
                }
            }
            $permissions = [pscustomobject]@{
                ApplyGroups = @(ConvertTo-ADLabArray $policy.permissions.applyGroups)
                ReplaceAuthenticatedUsersApply = [bool]$policy.permissions.replaceAuthenticatedUsersApply
            }
        }

        $plannedPolicies += [pscustomobject]@{
            Name           = $policy.name
            Responsibility = $policy.responsibility
            Status         = $policy.status
            Enabled        = [bool]$policy.enabled
            Action         = $action
            Link           = $link
            Permissions    = $permissions
            Registry       = @($registry)
            Notes          = $policy.notes
        }
    }

    foreach ($required in $requiredPolicies) {
        if (-not $policyNames.ContainsKey($required)) {
            $errors.Add("Missing GPO '$required'.")
        }
    }

    $plan = [pscustomobject]@{
        Domain             = $domain
        DomainDn           = $domainDn
        OrganizationalUnits = $orderedOus
        Groups             = $plannedGroups
        Users              = $plannedUsers
        PasswordPolicy     = $passwordPolicy
        GroupPolicies      = @($plannedPolicies)
    }

    return [pscustomobject]@{
        IsValid = ($errors.Count -eq 0)
        Errors  = @($errors)
        Plan    = $(if ($errors.Count -eq 0) { $plan } else { $null })
    }
}

function Get-ADLabDirectoryPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigRoot
    )

    $result = Test-ADLabConfiguration -ConfigRoot $ConfigRoot
    if (-not $result.IsValid) {
        $message = ($result.Errors -join [Environment]::NewLine)
        throw "Active Directory lab configuration is invalid.`n$message"
    }
    return $result.Plan
}

. (Join-Path $PSScriptRoot 'src/Profile.ps1')
. (Join-Path $PSScriptRoot 'src/Canonical.ps1')
. (Join-Path $PSScriptRoot 'src/DesiredModel.ps1')
. (Join-Path $PSScriptRoot 'src/Reconciliation.ps1')
. (Join-Path $PSScriptRoot 'src/DesiredChanges.ps1')
