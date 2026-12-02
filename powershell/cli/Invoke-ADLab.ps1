#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Position = 0)][string]$Noun,
    [Parameter(Position = 1)][string]$Verb = 'list',
    [string]$Identity,
    [ValidateSet('table', 'json')][string]$Output = 'table',
    [string]$StoreRoot,
    [string]$Profile,
    [string]$DataRoot,
    [string]$ConfigRoot,
    [string]$PlanPath,
    [string]$SamAccountName,
    [string]$GivenName,
    [string]$Surname,
    [string]$DisplayName,
    [string]$Description,
    [string]$OrganizationalUnit,
    [string[]]$Groups,
    [string]$AccountType = 'standard',
    [string]$Department,
    [string]$Name,
    [string]$Member,
    [string]$GroupName,
    [ValidateSet('workstation', 'server', 'testing')][string]$Class,
    [string]$Responsibility,
    [string]$Notes,
    [int]$Order = 0,
    [string]$Attribute,
    [string]$Value,
    [string]$ObjectId,
    [string]$ObjectType,
    [string]$BackupPath,
    [int]$Limit = 20,
    [switch]$ConfirmTestDrift
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$script:RepositoryRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path
Import-Module (Join-Path $script:RepositoryRoot 'powershell/modules/ADLab.Common') -Force
Import-Module (Join-Path $script:RepositoryRoot 'powershell/modules/ADLab.Mock') -Force

function Get-ADLabCliLocation {
    $selectedProfile = $Profile
    if ($Noun -eq 'demo' -and [string]::IsNullOrWhiteSpace($selectedProfile)) {
        $selectedProfile = 'demo'
    }
    $data = $DataRoot
    if ([string]::IsNullOrWhiteSpace($data)) {
        $data = Join-Path $script:RepositoryRoot 'var'
    }
    return Resolve-ADLabProfile -Profile $selectedProfile -EnvironmentProfile $env:ADLAB_PROFILE -DataRoot $data -StoreRoot $StoreRoot
}

function Get-ADLabCliConfig {
    if (-not [string]::IsNullOrWhiteSpace($ConfigRoot)) { return $ConfigRoot }
    if (-not [string]::IsNullOrWhiteSpace($env:ADLAB_CONFIG)) { return $env:ADLAB_CONFIG }
    return (Join-Path $script:RepositoryRoot 'config')
}

function Read-ADLabCliState {
    param($Location)
    if (-not (Test-Path -LiteralPath $Location.StatePath)) {
        $message = "ADLAB_STATE_MISSING: simulated directory state was not found at $($Location.StatePath)."
        if (-not [string]::IsNullOrWhiteSpace([string]$Location.InitCommand)) {
            $message += " Initialize it with: $($Location.InitCommand)"
        }
        throw $message
    }
    return Get-ADLabMockState -StoreRoot $Location.StoreRoot
}

function Assert-ADLabCliPlanFile {
    param($Location, [string]$Candidate)
    if ([string]::IsNullOrWhiteSpace($Candidate)) { return }
    $full = [System.IO.Path]::GetFullPath($Candidate)
    $plans = [System.IO.Path]::GetFullPath($Location.PlansRoot)
    $prefix = $plans.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar) + [System.IO.Path]::DirectorySeparatorChar
    if (-not $full.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "ADLAB_PROFILE_MISMATCH: plan '$full' is outside profile '$($Location.Name)' ($plans)."
    }
}

function Write-ADLabCliData {
    param($Data)
    if ($Output -eq 'json') {
        Write-Output (ConvertTo-Json -InputObject $Data -Depth 30)
        return
    }
    if ($Data -is [string]) {
        Write-Output $Data
        return
    }
    if ($null -eq $Data) { return }
    Write-Output ($Data | Format-Table -AutoSize | Out-String -Width 200).TrimEnd()
}

function Get-ADLabCliUserRows {
    param($State)
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($user in @($State.objects.users.Values | Sort-Object { [string]$_.samAccountName })) {
        $rows.Add([pscustomobject]@{
            SamAccountName = [string]$user.samAccountName
            DisplayName    = [string]$user.displayName
            Department     = [string]$user.department
            OrganizationalUnit = [string]$user.organizationalUnit
            Enabled        = [bool]$user.enabled
            AccountType    = [string]$user.accountType
        })
    }
    return @($rows.ToArray())
}

function Invoke-ADLabCli {
    $location = Get-ADLabCliLocation
    $store = $location.StoreRoot
    $desired = $location.DesiredRoot
    switch ($Noun) {
        'init' {
            if ($location.Name -eq 'demo') {
                $result = Initialize-ADLabDemoStore -RepositoryRoot $script:RepositoryRoot -StoreRoot $store
            }
            else {
                $result = Initialize-ADLabMockStore -StoreRoot $store -ConfigRoot (Get-ADLabCliConfig)
            }
            Write-ADLabCliData $result
            return
        }
        'demo' {
            if ($location.Name -ne 'demo') {
                throw 'ADLAB_PROFILE: the demo command only initializes the demo profile.'
            }
            $result = Initialize-ADLabDemoStore -RepositoryRoot $script:RepositoryRoot -StoreRoot $store
            Write-ADLabCliData $result
            return
        }
        'validate' {
            $result = Test-ADLabFunctionalConfiguration -ConfigRoot $desired
            if (-not $result.IsValid) { throw ($result.Errors -join [Environment]::NewLine) }
            Write-Output 'Desired state is valid.'
            return
        }
        'status' {
            $state = Read-ADLabCliState -Location $location
            $plan = New-ADLabReconciliationPlan -ConfigRoot $desired -CurrentState $state
            $status = [pscustomobject]@{
                Profile = $location.Name
                StoreRoot = $location.StoreRoot
                DesiredRoot = $location.DesiredRoot
                StatePath = $location.StatePath
                Simulated = $true
                DirectoryKind = 'mock'
                Domain = $(if ($state.domain) { [string]$state.domain.fqdn } else { $null })
                Users = @($state.objects.users.Keys).Count
                Groups = @($state.objects.groups.Keys).Count
                OrganizationalUnits = @($state.objects.organizationalUnits.Keys).Count
                Computers = @($state.objects.computers.Keys).Count
                Policies = @($state.objects.policies.Keys).Count
                ManagedChanges = @($plan.operations).Count
                Undeclared = @($plan.undeclared).Count
                DomainJoined = $false
            }
            Write-ADLabCliData $status
            return
        }
        'plan' {
            $state = Read-ADLabCliState -Location $location
            $before = Get-ADLabStateFingerprint $state
            $plan = New-ADLabReconciliationPlan -ConfigRoot $desired -CurrentState $state
            $after = Get-ADLabStateFingerprint (Read-ADLabCliState -Location $location)
            if ($before -ne $after) { throw 'ADLAB_PLAN_MUTATION: planning changed the simulated directory.' }
            $plan['profile'] = $location.Name
            Save-ADLabReconciliationPlan -StoreRoot $store -Plan $plan | Out-Null
            if ($Output -eq 'json') { Write-ADLabCliData $plan } else { Write-Output (Format-ADLabReconciliationPlan $plan) }
            return
        }
        'apply' {
            Assert-ADLabCliPlanFile -Location $location -Candidate $PlanPath
            $plan = Get-ADLabSavedReconciliationPlan -StoreRoot $store -PlanPath $PlanPath
            $owner = [string](Get-ADLabMapValue $plan 'profile' '')
            if (-not [string]::IsNullOrWhiteSpace($owner) -and $owner -ne $location.Name) {
                $planId = [string](Get-ADLabMapValue $plan 'id' '')
                throw "ADLAB_PROFILE_MISMATCH: plan '$planId' belongs to profile '$owner' and cannot be applied to profile '$($location.Name)'."
            }
            $allow = $env:CONFIRM -eq 'ad-apply-destructive'
            Invoke-ADLabMockApply -StoreRoot $store -Plan $plan -AllowDestructive:$allow | Out-Null
            Write-Output ("Applied " + [string]$plan.id)
            return
        }
        'reset' {
            Reset-ADLabMockStore -StoreRoot $store -Confirm ([string]$env:CONFIRM)
            Write-Output 'Simulated directory reset. Desired state, Terraform, and LocalStack were not changed.'
            return
        }
        'recover' {
            Restore-ADLabMockState -StoreRoot $store -Confirm ([string]$env:CONFIRM) -BackupPath $BackupPath | Out-Null
            Write-Output 'Simulated directory restored from backup.'
            return
        }
        'audit' {
            $records = @(Get-ADLabMockAudit -StoreRoot $store -Limit $Limit)
            if ($Output -eq 'json') { Write-ADLabCliData $records; return }
            $rows = New-Object System.Collections.Generic.List[object]
            foreach ($record in $records) {
                $rows.Add([pscustomobject]@{
                    TimestampUtc = [string]$record.timestampUtc
                    Action       = [string]$record.action
                    ObjectId     = [string]$record.objectId
                    Result       = [string]$record.result
                    PlanId       = [string]$record.planId
                })
            }
            Write-ADLabCliData @($rows.ToArray())
            return
        }
        'drift' {
            Set-ADLabMockDrift -StoreRoot $store -ObjectId $ObjectId -Attribute $Attribute -Value $Value -ConfirmTestDrift:$ConfirmTestDrift
            Write-Output 'Test drift applied to the simulated directory only.'
            return
        }
        'users' {
            $state = Read-ADLabCliState -Location $location
            switch ($Verb) {
                'list' { Write-ADLabCliData (Get-ADLabCliUserRows $state); return }
                'show' {
                    $key = 'user:' + $Identity.ToLowerInvariant()
                    if ($Identity.StartsWith('user:')) { $key = $Identity.ToLowerInvariant() }
                    if (-not $state.objects.users.ContainsKey($key)) { throw "ADLAB_NOT_FOUND: user '$Identity' is not in the simulated directory." }
                    Write-ADLabCliData $state.objects.users[$key]
                    return
                }
                'create' {
                    Add-ADLabDesiredUser -ConfigRoot $desired -SamAccountName $SamAccountName -GivenName $GivenName -Surname $Surname -DisplayName $DisplayName -Description $Description -OrganizationalUnit $OrganizationalUnit -Groups $Groups -AccountType $AccountType -Department $Department
                    Write-Output "Desired user $SamAccountName recorded. The simulated directory was not changed."
                    return
                }
                'update' {
                    $parameters = @{ ConfigRoot = $desired; Identity = $Identity }
                    if ($GivenName) { $parameters.GivenName = $GivenName }
                    if ($Surname) { $parameters.Surname = $Surname }
                    if ($DisplayName) { $parameters.DisplayName = $DisplayName }
                    if ($Description) { $parameters.Description = $Description }
                    if ($Department) { $parameters.Department = $Department }
                    Update-ADLabDesiredUser @parameters
                    Write-Output "Desired user $Identity updated. The simulated directory was not changed."
                    return
                }
                'disable' {
                    Set-ADLabDesiredUserEnabled -ConfigRoot $desired -Identity $Identity -Enabled $false -MoveToDisabledUsers
                    Write-Output "Desired user $Identity disabled. The simulated directory was not changed."
                    return
                }
                'enable' {
                    Set-ADLabDesiredUserEnabled -ConfigRoot $desired -Identity $Identity -Enabled $true -Group $GroupName
                    Write-Output "Desired user $Identity enabled. The simulated directory was not changed."
                    return
                }
                'move' {
                    Move-ADLabDesiredUser -ConfigRoot $desired -Identity $Identity -OrganizationalUnit $OrganizationalUnit
                    Write-Output "Desired user $Identity moved. The simulated directory was not changed."
                    return
                }
                default { throw "ADLAB_USAGE: unknown users action '$Verb'." }
            }
        }
        'groups' {
            $state = Read-ADLabCliState -Location $location
            switch ($Verb) {
                'list' {
                    $rows = New-Object System.Collections.Generic.List[object]
                    foreach ($group in @($state.objects.groups.Values | Sort-Object { [string]$_.name })) {
                        $rows.Add([pscustomobject]@{
                            Name = [string]$group.name; Scope = [string]$group.scope; Category = [string]$group.category; AccessModel = [string]$group.accessModel
                        })
                    }
                    Write-ADLabCliData @($rows.ToArray())
                    return
                }
                'show' {
                    $key = 'group:' + $Identity.ToLowerInvariant()
                    if (-not $state.objects.groups.ContainsKey($key)) { throw "ADLAB_NOT_FOUND: group '$Identity' is not in the simulated directory." }
                    $members = Get-ADLabMockMembers -State $state -GroupId $key
                    Write-ADLabCliData $members
                    return
                }
                'create' {
                    Add-ADLabDesiredGroup -ConfigRoot $desired -Name $Name -Description $Description
                    Write-Output "Desired group $Name recorded. The simulated directory was not changed."
                    return
                }
                'add-member' {
                    Set-ADLabDesiredMembership -ConfigRoot $desired -GroupName $GroupName -Member $Member
                    Write-Output "Desired membership recorded. The simulated directory was not changed."
                    return
                }
                'remove-member' {
                    Set-ADLabDesiredMembership -ConfigRoot $desired -GroupName $GroupName -Member $Member -Remove
                    Write-Output "Desired membership removal recorded. The simulated directory was not changed."
                    return
                }
                default { throw "ADLAB_USAGE: unknown groups action '$Verb'." }
            }
        }
        'ou' {
            $state = Read-ADLabCliState -Location $location
            switch ($Verb) {
                'list' {
                    $rows = @($state.objects.organizationalUnits.Values | Sort-Object { [string]$_.path } | ForEach-Object {
                        [pscustomobject]@{ Path = [string]$_.path; Name = [string]$_.name; Protected = [bool]$_.protectedFromAccidentalDeletion }
                    })
                    Write-ADLabCliData $rows
                    return
                }
                'tree' { Write-Output (Format-ADLabOrganizationalUnitTree $state); return }
                'create' {
                    Add-ADLabDesiredOrganizationalUnit -ConfigRoot $desired -Name $Name -Parent $OrganizationalUnit -Description $Description
                    Write-Output "Desired organizational unit $Name recorded. The simulated directory was not changed."
                    return
                }
                default { throw "ADLAB_USAGE: unknown ou action '$Verb'." }
            }
        }
        'computers' {
            $state = Read-ADLabCliState -Location $location
            switch ($Verb) {
                'list' {
                    $rows = @($state.objects.computers.Values | Sort-Object { [string]$_.name } | ForEach-Object {
                        [pscustomobject]@{
                            Name = [string]$_.name; Class = [string]$_.class; OrganizationalUnit = [string]$_.organizationalUnit
                            Enabled = [bool]$_.enabled; DomainJoined = [bool]$_.domainJoined; Simulated = [bool]$_.simulated
                        }
                    })
                    Write-ADLabCliData $rows
                    return
                }
                'create' {
                    Add-ADLabDesiredComputer -ConfigRoot $desired -Name $Name -Class $Class -OrganizationalUnit $OrganizationalUnit -Description $Description
                    Write-Output "Desired computer $Name recorded. It is not domain joined. The simulated directory was not changed."
                    return
                }
                'move' {
                    Move-ADLabDesiredComputer -ConfigRoot $desired -Identity $Identity -OrganizationalUnit $OrganizationalUnit
                    Write-Output "Desired computer $Identity moved. The simulated directory was not changed."
                    return
                }
                'enable' {
                    Set-ADLabDesiredComputerEnabled -ConfigRoot $desired -Identity $Identity -Enabled $true
                    Write-Output "Desired computer $Identity enabled. The simulated directory was not changed."
                    return
                }
                'disable' {
                    Set-ADLabDesiredComputerEnabled -ConfigRoot $desired -Identity $Identity -Enabled $false
                    Write-Output "Desired computer $Identity disabled. The simulated directory was not changed."
                    return
                }
                default { throw "ADLAB_USAGE: unknown computers action '$Verb'." }
            }
        }
        'policies' {
            $state = Read-ADLabCliState -Location $location
            switch ($Verb) {
                'list' {
                    $rows = @($state.objects.policies.Values | Sort-Object { [string]$_.name } | ForEach-Object {
                        $link = $_.link
                        [pscustomobject]@{
                            Name = [string]$_.name
                            Implementation = [string]$_.implementation
                            AppliedOnWindows = [bool]$_.appliedOnWindows
                            Link = $(if ($null -eq $link) { '' } else { [string]$link.organizationalUnit })
                            LinkEnabled = $(if ($null -eq $link) { $false } else { [bool]$link.enabled })
                        }
                    })
                    Write-ADLabCliData $rows
                    return
                }
                'show' {
                    if ($OrganizationalUnit -or $Identity) {
                        $report = Get-ADLabApplicablePolicies -State $state -OrganizationalUnit $OrganizationalUnit -ComputerId $Identity
                        Write-ADLabCliData $report
                        return
                    }
                    $key = 'policy:' + $Name.ToLowerInvariant()
                    if (-not $state.objects.policies.ContainsKey($key)) { throw "ADLAB_NOT_FOUND: policy '$Name' is not in the simulated directory." }
                    Write-ADLabCliData $state.objects.policies[$key]
                    return
                }
                'link' {
                    Set-ADLabDesiredPolicyLink -ConfigRoot $desired -Name $Name -Enabled $true -OrganizationalUnit $(if ($OrganizationalUnit) { $OrganizationalUnit } else { 'Computers/Testing' }) -Order $Order
                    Write-Output "Desired link for $Name recorded. No Windows policy was applied."
                    return
                }
                'unlink' {
                    Set-ADLabDesiredPolicyLink -ConfigRoot $desired -Name $Name -Enabled $false -OrganizationalUnit 'Computers/Testing' -Order $Order
                    Write-Output "Desired link for $Name disabled. No Windows policy was changed."
                    return
                }
                'create' {
                    Add-ADLabDesiredPolicy -ConfigRoot $desired -Name $Name -Responsibility $Responsibility -Notes $Notes -Order $(if ($Order -gt 0) { $Order } else { 11 })
                    Write-Output "Desired policy $Name recorded as a shell. No Windows policy was applied."
                    return
                }
                default { throw "ADLAB_USAGE: unknown policies action '$Verb'." }
            }
        }
        'retire' {
            if ([string]::IsNullOrWhiteSpace($ObjectId) -or [string]::IsNullOrWhiteSpace($ObjectType)) {
                throw 'ADLAB_USAGE: retire requires ObjectId and ObjectType.'
            }
            Add-ADLabDesiredRetirement -ConfigRoot $desired -ObjectId $ObjectId -ObjectType $ObjectType -Confirm ([string]$env:CONFIRM)
            Write-Output "Desired retirement for $ObjectId recorded. The simulated directory was not changed."
            return
        }
        default { throw "ADLAB_USAGE: unknown command '$Noun'." }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    try {
        Invoke-ADLabCli
        exit 0
    }
    catch {
        $message = $_.Exception.Message
        $code = 1
        if ($message -match 'ADLAB_STALE_PLAN') { $code = 2 }
        elseif ($message -match 'ADLAB_STATE_CORRUPT|ADLAB_STATE_MISSING') { $code = 3 }
        elseif ($message -match 'ADLAB_CONFIRMATION_REQUIRED') { $code = 4 }
        [Console]::Error.WriteLine($message)
        exit $code
    }
}
