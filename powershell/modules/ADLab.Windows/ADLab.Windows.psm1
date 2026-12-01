Set-StrictMode -Version 3.0

Import-Module (Join-Path $PSScriptRoot '../ADLab.Common') -Force -Global

function Get-ADLabNativeCommand {
    param([scriptblock]$NativeCommand)

    if ($NativeCommand) {
        return $NativeCommand
    }
    return {
        param($Command, $Parameters)
        Invoke-ADLabNative -Command $Command -Parameters $Parameters
    }
}

function Invoke-ADLabNative {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Command,
        [hashtable]$Parameters = @{}
    )

    if ($env:OS -ne 'Windows_NT') {
        throw "Command '$Command' can run only on Windows Server."
    }

    $cmd = Get-Command -Name $Command -ErrorAction SilentlyContinue
    if (-not $cmd) {
        throw "Command '$Command' is not installed. Install the corresponding Windows Server role or RSAT feature."
    }
    & $cmd @Parameters
}

function Test-ADLabPasswordStrength {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [securestring]$Password
    )

    if ($Password.Length -lt 14) {
        throw 'The password is shorter than 14 characters.'
    }

    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Password)
    try {
        $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
        $categories = 0
        if ($plain -cmatch '[A-Z]') { $categories++ }
        if ($plain -cmatch '[a-z]') { $categories++ }
        if ($plain -cmatch '[0-9]') { $categories++ }
        if ($plain -cmatch '[^A-Za-z0-9]') { $categories++ }
        if ($categories -lt 3) {
            throw 'The password does not satisfy at least three complexity categories.'
        }
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
        $plain = $null
    }
}

function Get-ADLabSecurePasswordFromEnvironment {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [Parameter(Mandatory = $true)]
        [string]$Purpose
    )

    $value = [Environment]::GetEnvironmentVariable($Name, 'Process')
    if ([string]::IsNullOrEmpty($value)) {
        throw "Set the process environment variable $Name for the $Purpose. Do not store it in a file."
    }

    $secure = ConvertTo-SecureString -String $value -AsPlainText -Force
    $value = $null
    Test-ADLabPasswordStrength -Password $secure
    return $secure
}

function Install-ADLabDomainService {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param([scriptblock]$NativeCommand)

    $invoke = Get-ADLabNativeCommand -NativeCommand $NativeCommand
    $features = @('AD-Domain-Services', 'DNS', 'GPMC', 'RSAT-AD-PowerShell')
    $results = @()

    foreach ($featureName in $features) {
        $feature = & $invoke 'Get-WindowsFeature' @{ Name = $featureName }
        if ($null -eq $feature) {
            throw "Get-WindowsFeature returned no result for $featureName."
        }
        if ($feature.InstallState -eq 'Installed') {
            $results += [pscustomobject]@{ Name = $featureName; Action = 'unchanged'; RebootRequired = $false }
            continue
        }
        if (-not $PSCmdlet.ShouldProcess($featureName, 'Install Windows feature')) {
            $results += [pscustomobject]@{ Name = $featureName; Action = 'whatif'; RebootRequired = $true }
            continue
        }

        $installed = & $invoke 'Install-WindowsFeature' @{
            Name                   = $featureName
            IncludeManagementTools = $true
        }
        $reboot = $false
        if ($null -ne $installed -and $installed.PSObject.Properties.Name -contains 'RestartNeeded' -and $installed.RestartNeeded -eq 'Yes') {
            $reboot = $true
        }
        Write-ADLabLog -Level INFO -Message "Installed Windows feature $featureName."
        $results += [pscustomobject]@{ Name = $featureName; Action = 'installed'; RebootRequired = $reboot }
    }

    return $results
}

function Initialize-ADLabForest {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory = $true)]
        [string]$DomainFqdn,
        [Parameter(Mandatory = $true)]
        [string]$NetbiosName,
        [Parameter(Mandatory = $true)]
        [securestring]$SafeModeAdministratorPassword,
        [scriptblock]$NativeCommand
    )

    if ($DomainFqdn -notmatch '\.test$') {
        throw "Refusing to create forest '$DomainFqdn'. This lab only accepts a .test domain."
    }
    Test-ADLabPasswordStrength -Password $SafeModeAdministratorPassword
    $invoke = Get-ADLabNativeCommand -NativeCommand $NativeCommand

    $domain = $null
    try {
        $domain = & $invoke 'Get-ADDomain' @{ ErrorAction = 'Stop' }
    }
    catch {
        if ($_.Exception.Message -match 'not installed|Windows Server only') {
            throw
        }
        $domain = $null
    }

    if ($null -ne $domain -and $domain.DNSRoot -eq $DomainFqdn) {
        return [pscustomobject]@{ Action = 'unchanged'; RebootRequired = $false; Domain = $DomainFqdn }
    }
    if ($null -ne $domain) {
        throw "This computer already belongs to $($domain.DNSRoot)."
    }
    if (-not $PSCmdlet.ShouldProcess($DomainFqdn, 'Create Active Directory forest')) {
        return [pscustomobject]@{ Action = 'whatif'; RebootRequired = $true; Domain = $DomainFqdn }
    }

    & $invoke 'Install-ADDSForest' @{
        DomainName                    = $DomainFqdn
        DomainNetbiosName             = $NetbiosName
        SafeModeAdministratorPassword = $SafeModeAdministratorPassword
        InstallDns                    = $true
        NoRebootOnCompletion          = $true
        Force                         = $true
    }
    Write-ADLabLog -Level INFO -Message "Created forest $DomainFqdn. A reboot is required."
    return [pscustomobject]@{ Action = 'created'; RebootRequired = $true; Domain = $DomainFqdn }
}

function Set-ADLabDnsForwarder {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param(
        [string[]]$IPAddress = @(),
        [scriptblock]$NativeCommand
    )

    $addresses = @($IPAddress | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($addresses.Count -eq 0) {
        Write-ADLabLog -Level INFO -Message 'No DNS forwarders were requested. Existing forwarders were left unchanged.'
        return [pscustomobject]@{ Action = 'unchanged'; Forwarders = @() }
    }
    if (-not $PSCmdlet.ShouldProcess(($addresses -join ','), 'Set DNS forwarders')) {
        return [pscustomobject]@{ Action = 'whatif'; Forwarders = $addresses }
    }

    $invoke = Get-ADLabNativeCommand -NativeCommand $NativeCommand
    & $invoke 'Set-DnsServerForwarder' @{ IPAddress = $addresses }
    return [pscustomobject]@{ Action = 'updated'; Forwarders = $addresses }
}

function Add-ADLabDomainMember {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory = $true)]
        [string]$DomainFqdn,
        [Parameter(Mandatory = $true)]
        [string]$ComputerName,
        [Parameter(Mandatory = $true)]
        [string]$OrganizationalUnitDn,
        [Parameter(Mandatory = $true)]
        [pscredential]$Credential,
        [string]$DnsServerAddress,
        [string]$InterfaceAlias,
        [scriptblock]$NativeCommand
    )

    if ($DomainFqdn -notmatch '\.test$') {
        throw "Refusing to join '$DomainFqdn'. This lab only accepts a .test domain."
    }
    $invoke = Get-ADLabNativeCommand -NativeCommand $NativeCommand
    $computer = & $invoke 'Get-CimInstance' @{ ClassName = 'Win32_ComputerSystem' }
    if ($computer.PartOfDomain -and $computer.Domain -eq $DomainFqdn -and $computer.Name -eq $ComputerName) {
        return [pscustomobject]@{ Action = 'unchanged'; RebootRequired = $false }
    }
    if ($computer.PartOfDomain -and $computer.Domain -ne $DomainFqdn) {
        throw "This computer already belongs to $($computer.Domain)."
    }

    if ($DnsServerAddress) {
        if ([string]::IsNullOrWhiteSpace($InterfaceAlias)) {
            throw 'InterfaceAlias is required when DnsServerAddress is set.'
        }
        if ($PSCmdlet.ShouldProcess($InterfaceAlias, 'Set DNS client server address')) {
            & $invoke 'Set-DnsClientServerAddress' @{
                InterfaceAlias  = $InterfaceAlias
                ServerAddresses = $DnsServerAddress
            }
        }
    }

    if ($computer.Name -ne $ComputerName) {
        if (-not $PSCmdlet.ShouldProcess($ComputerName, 'Rename computer before domain join')) {
            return [pscustomobject]@{ Action = 'whatif'; RebootRequired = $true }
        }
        & $invoke 'Rename-Computer' @{ NewName = $ComputerName; Force = $true }
        return [pscustomobject]@{ Action = 'rename-pending'; RebootRequired = $true }
    }

    if (-not $PSCmdlet.ShouldProcess($DomainFqdn, 'Join computer to domain')) {
        return [pscustomobject]@{ Action = 'whatif'; RebootRequired = $true }
    }

    & $invoke 'Resolve-DnsName' @{ Name = $DomainFqdn; ErrorAction = 'Stop' }
    & $invoke 'Add-Computer' @{
        DomainName = $DomainFqdn
        Credential = $Credential
        OUPath     = $OrganizationalUnitDn
        Force      = $true
    }
    Write-ADLabLog -Level INFO -Message "Joined $ComputerName to $DomainFqdn. A reboot is required."
    return [pscustomobject]@{ Action = 'joined'; RebootRequired = $true }
}

function Add-ADLabOrganizationalUnits {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory = $true)]
        $Plan,
        [scriptblock]$NativeCommand
    )

    $invoke = Get-ADLabNativeCommand -NativeCommand $NativeCommand
    $results = @()
    foreach ($item in @($Plan.OrganizationalUnits)) {
        $existing = & $invoke 'Get-ADOrganizationalUnit' @{
            LDAPFilter  = "(distinguishedName=$($item.DistinguishedName))"
            ErrorAction = 'SilentlyContinue'
        }
        if ($existing) {
            $results += [pscustomobject]@{ Name = $item.Path; Action = 'unchanged' }
            continue
        }
        if (-not $PSCmdlet.ShouldProcess($item.DistinguishedName, 'Create organizational unit')) {
            $results += [pscustomobject]@{ Name = $item.Path; Action = 'whatif' }
            continue
        }
        & $invoke 'New-ADOrganizationalUnit' @{
            Name                            = $item.Name
            Path                            = $item.ParentDistinguishedName
            Description                     = $item.Description
            ProtectedFromAccidentalDeletion = $true
        }
        $results += [pscustomobject]@{ Name = $item.Path; Action = 'created' }
    }
    return $results
}

function Add-ADLabSecurityGroups {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory = $true)]
        $Plan,
        [scriptblock]$NativeCommand
    )

    $invoke = Get-ADLabNativeCommand -NativeCommand $NativeCommand
    $results = @()
    foreach ($group in @($Plan.Groups)) {
        $existing = & $invoke 'Get-ADGroup' @{
            Filter      = "SamAccountName -eq '$($group.Name)'"
            ErrorAction = 'SilentlyContinue'
        }
        if ($existing) {
            $results += [pscustomobject]@{ Name = $group.Name; Action = 'unchanged' }
            continue
        }
        if (-not $PSCmdlet.ShouldProcess($group.Name, 'Create security group')) {
            $results += [pscustomobject]@{ Name = $group.Name; Action = 'whatif' }
            continue
        }
        & $invoke 'New-ADGroup' @{
            Name            = $group.Name
            SamAccountName  = $group.Name
            GroupScope      = $group.Scope
            GroupCategory   = $group.Category
            Path            = $group.ParentDistinguishedName
            Description     = $group.Description
        }
        $results += [pscustomobject]@{ Name = $group.Name; Action = 'created' }
    }
    return $results
}

function Add-ADLabDomainUsers {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory = $true)]
        $Plan,
        [Parameter(Mandatory = $true)]
        [securestring]$InitialPassword,
        [scriptblock]$NativeCommand
    )

    Test-ADLabPasswordStrength -Password $InitialPassword
    $invoke = Get-ADLabNativeCommand -NativeCommand $NativeCommand
    $results = @()

    foreach ($user in @($Plan.Users)) {
        $existing = & $invoke 'Get-ADUser' @{
            Filter      = "SamAccountName -eq '$($user.SamAccountName)'"
            ErrorAction = 'SilentlyContinue'
        }
        $action = 'unchanged'
        if (-not $existing) {
            if (-not $PSCmdlet.ShouldProcess($user.SamAccountName, 'Create domain user')) {
                $results += [pscustomobject]@{ Name = $user.SamAccountName; Action = 'whatif' }
                continue
            }
            & $invoke 'New-ADUser' @{
                Name                  = $user.DisplayName
                SamAccountName        = $user.SamAccountName
                UserPrincipalName     = $user.UserPrincipalName
                GivenName             = $user.GivenName
                Surname               = $user.Surname
                DisplayName           = $user.DisplayName
                Description           = $user.Description
                Path                  = $user.ParentDistinguishedName
                AccountPassword       = $InitialPassword
                Enabled               = $true
                ChangePasswordAtLogon = $true
                PasswordNeverExpires  = $false
            }
            $action = 'created'
        }

        foreach ($groupName in @($user.Groups)) {
            $members = @()
            try {
                $members = @(& $invoke 'Get-ADGroupMember' @{ Identity = $groupName; ErrorAction = 'Stop' })
            }
            catch {
                if ($_.Exception.Message -match 'not installed|Windows Server only') { throw }
                $members = @()
            }
            $alreadyMember = @($members | Where-Object { $_.SamAccountName -eq $user.SamAccountName }).Count -gt 0
            if ($alreadyMember) { continue }
            if ($PSCmdlet.ShouldProcess($user.SamAccountName, "Add to $groupName")) {
                & $invoke 'Add-ADGroupMember' @{ Identity = $groupName; Members = $user.SamAccountName }
            }
        }
        $results += [pscustomobject]@{ Name = $user.SamAccountName; Action = $action }
    }
    return $results
}

function Set-ADLabDomainPasswordPolicy {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory = $true)]
        $Plan,
        [scriptblock]$NativeCommand
    )

    if ($Plan.PasswordPolicy.scope -ne 'domain') {
        throw 'Refusing to apply the account password policy outside the domain scope.'
    }
    $invoke = Get-ADLabNativeCommand -NativeCommand $NativeCommand
    $policy = $Plan.PasswordPolicy
    if (-not $PSCmdlet.ShouldProcess($Plan.Domain.domainFqdn, 'Set default domain password policy')) {
        return [pscustomobject]@{ Action = 'whatif' }
    }

    & $invoke 'Set-ADDefaultDomainPasswordPolicy' @{
        Identity                      = $Plan.DomainDn
        MinPasswordLength             = $policy.minPasswordLength
        ComplexityEnabled             = $true
        PasswordHistoryCount          = $policy.passwordHistoryCount
        MaxPasswordAge                = (New-TimeSpan -Days $policy.maxPasswordAgeDays)
        MinPasswordAge                = (New-TimeSpan -Days $policy.minPasswordAgeDays)
        LockoutThreshold              = $policy.lockoutThreshold
        LockoutDuration               = (New-TimeSpan -Minutes $policy.lockoutDurationMinutes)
        LockoutObservationWindow      = (New-TimeSpan -Minutes $policy.lockoutObservationWindowMinutes)
        ReversibleEncryptionEnabled   = $false
    }
    return [pscustomobject]@{ Action = 'updated'; Scope = 'domain' }
}

function Set-ADLabGroupPolicy {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory = $true)]
        $Plan,
        [string]$Name,
        [scriptblock]$NativeCommand
    )

    $invoke = Get-ADLabNativeCommand -NativeCommand $NativeCommand
    $allowList = Get-ADLabRegistryAllowList
    $selected = @($Plan.GroupPolicies)
    if ($Name) {
        $selected = @($selected | Where-Object { $_.Name -eq $Name })
        if ($selected.Count -eq 0) {
            throw "GPO '$Name' is not part of the lab plan."
        }
    }

    $results = @()
    foreach ($policy in $selected) {
        if ($policy.Name -eq 'GPO-SEC-BitLocker' -or $policy.Action -eq 'skip') {
            $results += [pscustomobject]@{ Name = $policy.Name; Action = 'skipped' }
            continue
        }
        if ($policy.Link -and $policy.Link.DistinguishedName -eq $Plan.DomainDn) {
            throw "Refusing to link $($policy.Name) at the domain root."
        }

        $gpo = $null
        try {
            $gpo = & $invoke 'Get-GPO' @{ Name = $policy.Name; ErrorAction = 'Stop' }
        }
        catch {
            if ($_.Exception.Message -match 'not found|cannot find|no GPO|not installed|Windows Server only') {
                $gpo = $null
            }
            else { throw }
        }

        if (-not $gpo) {
            if (-not $PSCmdlet.ShouldProcess($policy.Name, 'Create GPO')) {
                $results += [pscustomobject]@{ Name = $policy.Name; Action = 'whatif' }
                continue
            }
            & $invoke 'New-GPO' @{ Name = $policy.Name; Comment = $policy.Notes }
        }

        if ($policy.Action -eq 'apply-registry') {
            foreach ($entry in @($policy.Registry)) {
                $allowKey = '{0}|{1}' -f $entry.key, $entry.valueName
                if (-not $allowList.ContainsKey($allowKey)) {
                    throw "Refusing unreviewed registry value '$allowKey'."
                }
                if ($PSCmdlet.ShouldProcess($allowKey, 'Set GPO registry value')) {
                    & $invoke 'Set-GPRegistryValue' @{
                        Name      = $policy.Name
                        Key       = $entry.key
                        ValueName = $entry.valueName
                        Type      = $entry.type
                        Value     = $entry.value
                    }
                }
            }
        }

        if ($policy.Permissions -and $policy.Permissions.ReplaceAuthenticatedUsersApply) {
            if ($PSCmdlet.ShouldProcess($policy.Name, 'Restrict GPO apply permission')) {
                & $invoke 'Set-GPPermission' @{
                    Name            = $policy.Name
                    TargetName      = 'Authenticated Users'
                    TargetType      = 'Group'
                    PermissionLevel = 'GpoRead'
                    Replace         = $true
                }
                foreach ($applyGroup in @($policy.Permissions.ApplyGroups)) {
                    & $invoke 'Set-GPPermission' @{
                        Name            = $policy.Name
                        TargetName      = $applyGroup
                        TargetType      = 'Group'
                        PermissionLevel = 'GpoApply'
                    }
                }
            }
        }

        if ($policy.Link -and $policy.Link.Enabled) {
            $inheritance = & $invoke 'Get-GPInheritance' @{ Target = $policy.Link.DistinguishedName }
            $links = @()
            if ($null -ne $inheritance -and $inheritance.PSObject.Properties.Name -contains 'GpoLinks') {
                $links = @($inheritance.GpoLinks)
            }
            $alreadyLinked = @($links | Where-Object { $_.DisplayName -eq $policy.Name }).Count -gt 0
            if (-not $alreadyLinked -and $PSCmdlet.ShouldProcess($policy.Link.DistinguishedName, "Link $($policy.Name)")) {
                & $invoke 'New-GPLink' @{
                    Name        = $policy.Name
                    Target      = $policy.Link.DistinguishedName
                    LinkEnabled = 'Yes'
                    Order       = $policy.Link.Order
                }
            }
        }

        $results += [pscustomobject]@{ Name = $policy.Name; Action = $policy.Action }
    }
    return $results
}

function Export-ADLabGroupPolicy {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [scriptblock]$NativeCommand
    )

    Assert-ADLabOutsideRepository -Path $Path
    if (-not $PSCmdlet.ShouldProcess($Name, 'Export GPO')) {
        return [pscustomobject]@{ Name = $Name; Action = 'whatif' }
    }
    $invoke = Get-ADLabNativeCommand -NativeCommand $NativeCommand
    $backup = & $invoke 'Backup-GPO' @{ Name = $Name; Path = $Path }
    return [pscustomobject]@{ Name = $Name; Action = 'exported'; Backup = $backup }
}

function Import-ADLabGroupPolicy {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$BackupId,
        [scriptblock]$NativeCommand
    )

    if (-not $PSCmdlet.ShouldProcess($Name, 'Restore GPO from backup')) {
        return [pscustomobject]@{ Name = $Name; Action = 'whatif' }
    }
    $invoke = Get-ADLabNativeCommand -NativeCommand $NativeCommand
    & $invoke 'Import-GPO' @{
        BackupId       = $BackupId
        TargetName     = $Name
        Path           = $Path
        CreateIfNeeded = $true
    }
    return [pscustomobject]@{ Name = $Name; Action = 'restored' }
}

function Remove-ADLabGroupPolicyLink {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [Parameter(Mandatory = $true)]
        [string]$TargetDistinguishedName,
        [Parameter(Mandatory = $true)]
        [string]$DomainDistinguishedName,
        [scriptblock]$NativeCommand
    )

    if ($TargetDistinguishedName -eq $DomainDistinguishedName) {
        throw "Refusing to change a link at the domain root for $Name."
    }
    if (-not $PSCmdlet.ShouldProcess($TargetDistinguishedName, "Unlink $Name")) {
        return [pscustomobject]@{ Name = $Name; Action = 'whatif' }
    }
    $invoke = Get-ADLabNativeCommand -NativeCommand $NativeCommand
    & $invoke 'Remove-GPLink' @{ Name = $Name; Target = $TargetDistinguishedName }
    return [pscustomobject]@{ Name = $Name; Action = 'unlinked' }
}

function Test-ADLabDomainHealth {
    [CmdletBinding()]
    param([scriptblock]$NativeCommand)

    $invoke = Get-ADLabNativeCommand -NativeCommand $NativeCommand
    $domain = & $invoke 'Get-ADDomain' @{ ErrorAction = 'Stop' }
    $forest = & $invoke 'Get-ADForest' @{ ErrorAction = 'Stop' }
    $controllers = @(& $invoke 'Get-ADDomainController' @{ Filter = '*' })
    $services = @()
    foreach ($serviceName in @('NTDS', 'DNS', 'Kdc', 'W32Time', 'Netlogon')) {
        $service = & $invoke 'Get-Service' @{ Name = $serviceName; ErrorAction = 'Stop' }
        $services += [pscustomobject]@{ Name = $serviceName; Status = [string]$service.Status }
    }
    return [pscustomobject]@{
        Domain      = $domain.DNSRoot
        Forest      = $forest.Name
        Controllers = @($controllers)
        Services    = @($services)
        Simulated   = $false
    }
}

function Update-ADLabLapsSchema {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param(
        [switch]$AcknowledgeSchemaUpdate,
        [scriptblock]$NativeCommand
    )

    if (-not $AcknowledgeSchemaUpdate) {
        throw 'Refusing to update the Active Directory schema. Windows LAPS schema changes are explicit. See docs/group-policies.md.'
    }
    if (-not $PSCmdlet.ShouldProcess('Active Directory schema', 'Update Windows LAPS schema')) {
        return [pscustomobject]@{ Action = 'whatif' }
    }
    $invoke = Get-ADLabNativeCommand -NativeCommand $NativeCommand
    & $invoke 'Update-LapsADSchema' @{ ErrorAction = 'Stop' }
    return [pscustomobject]@{ Action = 'updated' }
}
