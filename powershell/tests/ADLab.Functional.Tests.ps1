BeforeAll {
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    $script:ConfigRoot = Join-Path $script:RepoRoot 'config'
    $script:Cli = Join-Path $script:RepoRoot 'powershell/cli/Invoke-ADLab.ps1'
    Import-Module (Join-Path $script:RepoRoot 'powershell/modules/ADLab.Common') -Force
    Import-Module (Join-Path $script:RepoRoot 'powershell/modules/ADLab.Mock') -Force

    $script:ProtectedConfig = @(
        'domain.json', 'organizational-units.json', 'groups.json', 'users.json', 'policies.json'
    )
    $script:ConfigHashes = @{}
    foreach ($name in $script:ProtectedConfig) {
        $script:ConfigHashes[$name] = (Get-FileHash -LiteralPath (Join-Path $script:ConfigRoot $name) -Algorithm SHA256).Hash
    }

    function script:New-TestStore {
        $path = Join-Path ([System.IO.Path]::GetTempPath()) ('adlab-test-' + [guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Path $path | Out-Null
        Initialize-ADLabMockStore -StoreRoot $path -ConfigRoot $script:ConfigRoot | Out-Null
        return $path
    }

    function script:Remove-TestStore {
        param([string]$Path)
        if (-not [string]::IsNullOrWhiteSpace($Path) -and (Test-Path -LiteralPath $Path)) {
            Remove-Item -LiteralPath $Path -Recurse -Force
        }
    }

    function script:Get-TestPlan {
        param([string]$Store)
        $state = Get-ADLabMockState -StoreRoot $Store
        $before = Get-ADLabStateFingerprint $state
        $plan = New-ADLabReconciliationPlan -ConfigRoot (Join-Path $Store 'desired') -CurrentState $state
        $after = Get-ADLabStateFingerprint (Get-ADLabMockState -StoreRoot $Store)
        if ($before -ne $after) {
            throw 'Planning mutated the simulated directory.'
        }
        return $plan
    }

    function script:Invoke-TestCli {
        param(
            [string[]]$Arguments,
            [string]$Confirm,
            [hashtable]$Environment
        )
        $previous = $env:CONFIRM
        $previousProfile = $env:ADLAB_PROFILE
        $previousPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            if ($PSBoundParameters.ContainsKey('Confirm')) {
                $env:CONFIRM = $Confirm
            }
            else {
                Remove-Item Env:CONFIRM -ErrorAction SilentlyContinue
            }
            Remove-Item Env:ADLAB_PROFILE -ErrorAction SilentlyContinue
            if ($Environment) {
                foreach ($key in @($Environment.Keys)) {
                    Set-Item -Path ("Env:" + $key) -Value ([string]$Environment[$key])
                }
            }
            $output = & pwsh -NoProfile -File $script:Cli @Arguments 2>&1 | Out-String
            return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $output }
        }
        finally {
            $ErrorActionPreference = $previousPreference
            if ($null -eq $previous) {
                Remove-Item Env:CONFIRM -ErrorAction SilentlyContinue
            }
            else {
                $env:CONFIRM = $previous
            }
            if ($null -eq $previousProfile) {
                Remove-Item Env:ADLAB_PROFILE -ErrorAction SilentlyContinue
            }
            else {
                $env:ADLAB_PROFILE = $previousProfile
            }
        }
    }
}

AfterAll {
    foreach ($name in $script:ProtectedConfig) {
        $hash = (Get-FileHash -LiteralPath (Join-Path $script:ConfigRoot $name) -Algorithm SHA256).Hash
        if ($hash -ne $script:ConfigHashes[$name]) {
            throw "Test run modified repository configuration file $name."
        }
    }
}

Describe 'Portable rules' {
    It 'escapes distinguished names and keeps a stable object id separate from the DN' {
        ConvertTo-ADLabEscapedRdn 'Doe, Jane' | Should -Be 'Doe\, Jane'
        $dn = Get-ADLabDnFromOuPath -Path 'Users/IT' -DomainDistinguishedName 'DC=ad,DC=empresa,DC=test'
        $dn | Should -Be 'OU=IT,OU=Users,DC=ad,DC=empresa,DC=test'
    }

    It 'keeps the repository baseline on the Windows-oriented planner' {
        $result = Test-ADLabConfiguration -ConfigRoot $script:ConfigRoot
        $result.IsValid | Should -BeTrue
        $result.Plan.Users.Count | Should -Be 4
        $result.Plan.Groups.Count | Should -Be 7
        @($result.Plan.GroupPolicies | Where-Object { $_.Name -eq 'GPO-SEC-BitLocker' })[0].Action | Should -Be 'skip'
    }

    It 'describes the adapter contract without certifying the Windows cmdlets' {
        $contract = Get-ADLabDirectoryAdapterContract
        $contract.Version | Should -Be '0.1.2'
        $contract.Operations | Should -Contain 'membership'
        $contract.Windows | Should -Match 'does not execute'
    }
}

Describe 'Functional validation' {
    It 'accepts the baseline desired state and rejects a duplicate account' {
        $store = New-TestStore
        try {
            $valid = Test-ADLabFunctionalConfiguration -ConfigRoot (Join-Path $store 'desired')
            $valid.IsValid | Should -BeTrue
            $valid.Model.users.Count | Should -Be 4
            { Add-ADLabDesiredUser -ConfigRoot (Join-Path $store 'desired') -SamAccountName 'it.afernandez' -GivenName 'Avery' -Surname 'Fernandez' -DisplayName 'Avery Fernandez Copy' -Description 'Duplicate fictitious account that must be rejected.' -OrganizationalUnit 'Users/IT' -Groups @('Standard-Users') -Department 'IT' } | Should -Throw '*Duplicate account*'
        }
        finally { Remove-TestStore $store }
    }

    It 'rejects a duplicate group name regardless of case' {
        $store = New-TestStore
        try {
            { Add-ADLabDesiredGroup -ConfigRoot (Join-Path $store 'desired') -Name 'standard-users' -Description 'Case-insensitive duplicate of the baseline group.' } | Should -Throw '*Duplicate group*'
        }
        finally { Remove-TestStore $store }
    }

    It 'rejects a missing OU, a missing group, and a direct resource-group membership' {
        $store = New-TestStore
        try {
            $desired = Join-Path $store 'desired'
            { Add-ADLabDesiredUser -ConfigRoot $desired -SamAccountName 'dev.nobody' -GivenName 'Nora' -Surname 'Nobody' -DisplayName 'Nora Nobody' -Description 'Fictitious account aimed at a missing OU.' -OrganizationalUnit 'Users/Missing' -Groups @('Standard-Users') } | Should -Throw '*missing OU*'
            { Add-ADLabDesiredUser -ConfigRoot $desired -SamAccountName 'dev.nobody' -GivenName 'Nora' -Surname 'Nobody' -DisplayName 'Nora Nobody' -Description 'Fictitious account aimed at a missing group.' -OrganizationalUnit 'Users/IT' -Groups @('Missing-Users') -Department 'IT' } | Should -Throw '*missing group*'
            Add-ADLabDesiredGroup -ConfigRoot $desired -Name 'DL-Secret-Share' -Description 'Fictitious resource group used only to test AGDLP.' -Scope 'DomainLocal' -Category 'Security' -AccessModel 'resource'
            { Set-ADLabDesiredMembership -ConfigRoot $desired -GroupName 'DL-Secret-Share' -Member 'it.afernandez' } | Should -Throw '*AGDLP*'
        }
        finally { Remove-TestStore $store }
    }

    It 'rejects circular group membership and an illegal scope nest' {
        $store = New-TestStore
        try {
            $desired = Join-Path $store 'desired'
            Add-ADLabDesiredGroup -ConfigRoot $desired -Name 'Role-Alpha' -Description 'Fictitious global group used for the cycle test.' -AccessModel 'role'
            Add-ADLabDesiredGroup -ConfigRoot $desired -Name 'Role-Beta' -Description 'Fictitious global group used for the cycle test.' -AccessModel 'role'
            Set-ADLabDesiredMembership -ConfigRoot $desired -GroupName 'Role-Alpha' -Member 'Role-Beta'
            { Set-ADLabDesiredMembership -ConfigRoot $desired -GroupName 'Role-Beta' -Member 'Role-Alpha' } | Should -Throw '*Circular group membership*'
            Add-ADLabDesiredGroup -ConfigRoot $desired -Name 'DL-Files' -Description 'Fictitious domain local group used for the scope test.' -Scope 'DomainLocal' -Category 'Security' -AccessModel 'resource'
            { Set-ADLabDesiredMembership -ConfigRoot $desired -GroupName 'Role-Alpha' -Member 'DL-Files' } | Should -Throw '*cannot contain*'
        }
        finally { Remove-TestStore $store }
    }

    It 'rejects administrative assignment and a policy link outside Computers/Testing' {
        $store = New-TestStore
        try {
            $desired = Join-Path $store 'desired'
            { Set-ADLabDesiredMembership -ConfigRoot $desired -GroupName 'IT-Administrators' -Member 'it.afernandez' } | Should -Throw '*IT-Administrators*'
            { Set-ADLabDesiredPolicyLink -ConfigRoot $desired -Name 'GPO-SEC-Firewall' -Enabled $true -OrganizationalUnit 'Users/IT' -Order 6 } | Should -Throw '*Computers/Testing*'
            $policies = Get-Content -LiteralPath (Join-Path $desired 'policies.json') -Raw
            $policies | Should -Not -Match 'Users/IT'
        }
        finally { Remove-TestStore $store }
    }

    It 'rejects enabling BitLocker and deleting a baseline policy' {
        $store = New-TestStore
        try {
            $desired = Join-Path $store 'desired'
            $path = Join-Path $desired 'policies.json'
            $before = Get-FileHash -LiteralPath $path -Algorithm SHA256
            $document = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
            $bitlocker = @($document.groupPolicies | Where-Object { $_.name -eq 'GPO-SEC-BitLocker' })[0]
            $bitlocker.enabled = $true
            $bitlocker.status = 'registry-defined'
            $document | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $path -Encoding utf8
            $result = Test-ADLabFunctionalConfiguration -ConfigRoot $desired
            $result.IsValid | Should -BeFalse
            ($result.Errors -join ' ') | Should -Match 'BitLocker'
            Copy-Item -LiteralPath (Join-Path $script:ConfigRoot 'policies.json') -Destination $path -Force
            { Add-ADLabDesiredRetirement -ConfigRoot $desired -ObjectId 'policy:gpo-sec-bitlocker' -ObjectType 'policy' -Confirm 'delete' } | Should -Throw '*ADLAB_PROTECTED_OBJECT*'
            (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash | Should -Be $before.Hash
        }
        finally { Remove-TestStore $store }
    }

    It 'rejects accidental deletion of an organizational unit that still has objects' {
        $store = New-TestStore
        try {
            $desired = Join-Path $store 'desired'
            $before = Get-FileHash -LiteralPath (Join-Path $desired 'organizational-units.json') -Algorithm SHA256
            { Add-ADLabDesiredRetirement -ConfigRoot $desired -ObjectId 'ou:users' -ObjectType 'organizationalUnit' -Confirm 'delete' } | Should -Throw '*ADLAB_DEPENDENT_OBJECTS*'
            { Add-ADLabDesiredRetirement -ConfigRoot $desired -ObjectId 'ou:users' -ObjectType 'organizationalUnit' -Confirm 'nope' } | Should -Throw '*ADLAB_CONFIRMATION_REQUIRED*'
            (Get-FileHash -LiteralPath (Join-Path $desired 'organizational-units.json') -Algorithm SHA256).Hash | Should -Be $before.Hash
        }
        finally { Remove-TestStore $store }
    }
}

Describe 'Scenario 1 - initial provisioning' {
    It 'plans, applies, and then reports no managed changes' {
        $store = New-TestStore
        try {
            $valid = Test-ADLabFunctionalConfiguration -ConfigRoot (Join-Path $store 'desired')
            $valid.IsValid | Should -BeTrue
            $first = Get-TestPlan $store
            $mirror = Get-TestPlan $store
            $firstOrder = @($first.operations | ForEach-Object { $_.action + ':' + $_.objectId }) -join ','
            $mirrorOrder = @($mirror.operations | ForEach-Object { $_.action + ':' + $_.objectId }) -join ','
            $firstOrder | Should -Be $mirrorOrder
            @($first.operations).Count | Should -BeGreaterThan 0
            $first.summary.destructive | Should -Be 0
            $createdOu = @($first.operations | Where-Object { $_.action -eq 'create-organizational-unit' })
            $createdOu[0].objectId | Should -Be 'ou:computers'
            @($createdOu | Where-Object { $_.objectId -eq 'ou:computers/testing' })[0].sequence | Should -BeGreaterThan $createdOu[0].sequence
            Invoke-ADLabMockApply -StoreRoot $store -Plan $first | Out-Null
            $state = Get-ADLabMockState -StoreRoot $store
            @($state.objects.users.Keys).Count | Should -Be 4
            @($state.objects.groups.Keys).Count | Should -Be 7
            @($state.objects.organizationalUnits.Keys).Count | Should -Be 13
            $state.objects.users['user:adm.jmorales'].groupIds | Should -Be @('group:it-administrators')
            $state.domain.directoryKind | Should -Be 'mock'
            $second = Get-TestPlan $store
            @($second.operations).Count | Should -Be 0
            (Format-ADLabReconciliationPlan $second) | Should -Match 'No managed changes'
        }
        finally { Remove-TestStore $store }
    }
}

Describe 'Scenario 2 - hire a development employee' {
    It 'creates the user in the desired state and applies that identity once' {
        $store = New-TestStore
        try {
            $desired = Join-Path $store 'desired'
            Invoke-ADLabMockApply -StoreRoot $store -Plan (Get-TestPlan $store) | Out-Null
            Add-ADLabDesiredOrganizationalUnit -ConfigRoot $desired -Name 'Development' -Parent 'Users' -Description 'Fictitious development staff. Accounts stay out of administrative groups.'
            Add-ADLabDesiredGroup -ConfigRoot $desired -Name 'Development-Users' -Description 'Global role group for fictitious development staff.' -Scope 'Global' -Category 'Security' -AccessModel 'role'
            Add-ADLabDesiredUser -ConfigRoot $desired -SamAccountName 'dev.lsoto' -GivenName 'Lina' -Surname 'Soto' -DisplayName 'Lina Soto' -Description 'Fictitious development employee added after the baseline.' -OrganizationalUnit 'Users/Development' -Groups @('Standard-Users', 'Development-Users') -Department 'Development'
            $plan = Get-TestPlan $store
            @($plan.operations | Where-Object { $_.action -eq 'create-user' -and $_.objectId -eq 'user:dev.lsoto' }).Count | Should -Be 1
            @($plan.operations | Where-Object { $_.action -eq 'delete-user' }).Count | Should -Be 0
            Invoke-ADLabMockApply -StoreRoot $store -Plan $plan | Out-Null
            $user = (Get-ADLabMockState -StoreRoot $store).objects.users['user:dev.lsoto']
            $user.organizationalUnit | Should -Be 'Users/Development'
            $user.department | Should -Be 'Development'
            $user.groupIds | Should -Contain 'group:development-users'
            $user.credentialStatus | Should -Be 'not-simulated'
            @((Get-TestPlan $store).operations).Count | Should -Be 0
        }
        finally { Remove-TestStore $store }
    }
}

Describe 'Scenario 3 - department change' {
    It 'moves the same user id from Development to IT' {
        $store = New-TestStore
        try {
            $desired = Join-Path $store 'desired'
            Add-ADLabDesiredOrganizationalUnit -ConfigRoot $desired -Name 'Development' -Parent 'Users' -Description 'Fictitious development staff. Accounts stay out of administrative groups.'
            Add-ADLabDesiredGroup -ConfigRoot $desired -Name 'Development-Users' -Description 'Global role group for fictitious development staff.' -Scope 'Global' -Category 'Security' -AccessModel 'role'
            Add-ADLabDesiredGroup -ConfigRoot $desired -Name 'IT-Support' -Description 'Global role group for fictitious IT support. It is not administrative.' -Scope 'Global' -Category 'Security' -AccessModel 'role'
            Add-ADLabDesiredUser -ConfigRoot $desired -SamAccountName 'dev.lsoto' -GivenName 'Lina' -Surname 'Soto' -DisplayName 'Lina Soto' -Description 'Fictitious development employee added after the baseline.' -OrganizationalUnit 'Users/Development' -Groups @('Standard-Users', 'Development-Users') -Department 'Development'
            Invoke-ADLabMockApply -StoreRoot $store -Plan (Get-TestPlan $store) | Out-Null
            Move-ADLabDesiredUser -ConfigRoot $desired -Identity 'dev.lsoto' -OrganizationalUnit 'Users/IT'
            Set-ADLabDesiredMembership -ConfigRoot $desired -GroupName 'Development-Users' -Member 'dev.lsoto' -Remove
            Set-ADLabDesiredMembership -ConfigRoot $desired -GroupName 'IT-Support' -Member 'dev.lsoto'
            $plan = Get-TestPlan $store
            @($plan.operations | Where-Object { $_.action -eq 'move-user' -and $_.objectId -eq 'user:dev.lsoto' }).Count | Should -Be 1
            @($plan.operations | Where-Object { $_.action -in @('create-user', 'delete-user') -and $_.objectId -eq 'user:dev.lsoto' }).Count | Should -Be 0
            @($plan.operations.action) | Should -Contain 'remove-membership'
            @($plan.operations.action) | Should -Contain 'add-membership'
            Invoke-ADLabMockApply -StoreRoot $store -Plan $plan | Out-Null
            $user = (Get-ADLabMockState -StoreRoot $store).objects.users['user:dev.lsoto']
            $user.id | Should -Be 'user:dev.lsoto'
            $user.samAccountName | Should -Be 'dev.lsoto'
            $user.organizationalUnit | Should -Be 'Users/IT'
            $user.department | Should -Be 'IT'
            $user.groupIds | Should -Contain 'group:it-support'
            $user.groupIds | Should -Not -Contain 'group:development-users'
            @((Get-TestPlan $store).operations).Count | Should -Be 0
        }
        finally { Remove-TestStore $store }
    }
}

Describe 'Scenario 4 - employee departure' {
    It 'disables the account, removes access groups, and keeps the object' {
        $store = New-TestStore
        try {
            $desired = Join-Path $store 'desired'
            Invoke-ADLabMockApply -StoreRoot $store -Plan (Get-TestPlan $store) | Out-Null
            Set-ADLabDesiredUserEnabled -ConfigRoot $desired -Identity 'it.afernandez' -Enabled $false -MoveToDisabledUsers
            $plan = Get-TestPlan $store
            @($plan.operations | Where-Object { $_.action -eq 'disable-user' -and $_.objectId -eq 'user:it.afernandez' }).Count | Should -Be 1
            @($plan.operations | Where-Object { $_.action -eq 'delete-user' }).Count | Should -Be 0
            @($plan.operations | Where-Object { $_.action -eq 'remove-membership' -and $_.objectId -like 'user:it.afernandez|*' }).Count | Should -BeGreaterThan 0
            Invoke-ADLabMockApply -StoreRoot $store -Plan $plan | Out-Null
            $user = (Get-ADLabMockState -StoreRoot $store).objects.users['user:it.afernandez']
            $user.enabled | Should -BeFalse
            @($user.groupIds).Count | Should -Be 0
            $user.organizationalUnit | Should -Be 'DisabledUsers'
            $audit = @(Get-ADLabMockAudit -StoreRoot $store -Limit 50)
            @($audit | Where-Object { $_.action -eq 'disable-user' -and $_.objectId -eq 'user:it.afernandez' -and $_.result -eq 'succeeded' }).Count | Should -Be 1
            @((Get-TestPlan $store).operations).Count | Should -Be 0
        }
        finally { Remove-TestStore $store }
    }
}

Describe 'Scenario 5 - simulated computer' {
    It 'registers a workstation, moves it to Testing, and reads declarative links only' {
        $store = New-TestStore
        try {
            $desired = Join-Path $store 'desired'
            Add-ADLabDesiredComputer -ConfigRoot $desired -Name 'WS-DEV-01' -Class 'workstation' -OrganizationalUnit 'Computers/Workstations' -Description 'Fictitious development workstation. It is not domain joined.'
            Invoke-ADLabMockApply -StoreRoot $store -Plan (Get-TestPlan $store) | Out-Null
            $before = (Get-ADLabMockState -StoreRoot $store).objects.computers['computer:ws-dev-01']
            $before.domainJoined | Should -BeFalse
            $before.simulated | Should -BeTrue
            $beforeMove = Get-ADLabApplicablePolicies -State (Get-ADLabMockState -StoreRoot $store) -ComputerId 'WS-DEV-01'
            @($beforeMove.links | Where-Object { $_.name -eq 'GPO-SEC-Firewall' }).Count | Should -Be 0
            Move-ADLabDesiredComputer -ConfigRoot $desired -Identity 'WS-DEV-01' -OrganizationalUnit 'Computers/Testing'
            $plan = Get-TestPlan $store
            @($plan.operations | Where-Object { $_.action -eq 'move-computer' -and $_.objectId -eq 'computer:ws-dev-01' }).Count | Should -Be 1
            @($plan.operations | Where-Object { $_.action -in @('create-computer', 'delete-computer') -and $_.objectId -eq 'computer:ws-dev-01' }).Count | Should -Be 0
            Invoke-ADLabMockApply -StoreRoot $store -Plan $plan | Out-Null
            $computer = (Get-ADLabMockState -StoreRoot $store).objects.computers['computer:ws-dev-01']
            $computer.organizationalUnit | Should -Be 'Computers/Testing'
            $computer.class | Should -Be 'testing'
            $computer.domainJoined | Should -BeFalse
            $afterMove = Get-ADLabApplicablePolicies -State (Get-ADLabMockState -StoreRoot $store) -ComputerId 'computer:ws-dev-01'
            $afterMove.evaluated | Should -BeFalse
            $afterMove.appliedOnWindows | Should -BeFalse
            $afterMove.unsupported | Should -Contain 'wmi-filter'
            @($afterMove.links | Where-Object { $_.name -eq 'GPO-SEC-Firewall' }).Count | Should -Be 1
            $afterMove.domainPasswordPolicy.scope | Should -Be 'domain'
        }
        finally { Remove-TestStore $store }
    }
}

Describe 'Scenario 6 - declarative security policy' {
    It 'links a shell policy to Testing and does not extend it to other OUs' {
        $store = New-TestStore
        try {
            $desired = Join-Path $store 'desired'
            Add-ADLabDesiredPolicy -ConfigRoot $desired -Name 'GPO-SEC-LabScreen' -Responsibility 'screen-lock-demo' -Notes 'Declarative shell for a fictitious screen lock test. It is not applied on Windows.' -Order 11
            Invoke-ADLabMockApply -StoreRoot $store -Plan (Get-TestPlan $store) | Out-Null
            $state = Get-ADLabMockState -StoreRoot $store
            $policy = $state.objects.policies['policy:gpo-sec-labscreen']
            $policy.implementation | Should -Be 'pending-validation'
            $policy.appliedOnWindows | Should -BeFalse
            $policy.link.organizationalUnit | Should -Be 'Computers/Testing'
            $testing = Get-ADLabApplicablePolicies -State $state -OrganizationalUnit 'Computers/Testing'
            $workstations = Get-ADLabApplicablePolicies -State $state -OrganizationalUnit 'Computers/Workstations'
            @($testing.links | Where-Object { $_.name -eq 'GPO-SEC-LabScreen' }).Count | Should -Be 1
            @($workstations.links | Where-Object { $_.name -eq 'GPO-SEC-LabScreen' }).Count | Should -Be 0
            @($testing.links | Where-Object { $_.appliedOnWindows }).Count | Should -Be 0
        }
        finally { Remove-TestStore $store }
    }
}

Describe 'Scenario 7 - managed drift' {
    It 'detects a test-only attribute change and reconciles it' {
        $store = New-TestStore
        try {
            Invoke-ADLabMockApply -StoreRoot $store -Plan (Get-TestPlan $store) | Out-Null
            { Set-ADLabMockDrift -StoreRoot $store -ObjectId 'user:adm.jmorales' -Attribute 'description' -Value 'Unexpected fictitious description.' } | Should -Throw '*ADLAB_CONFIRMATION_REQUIRED*'
            { Set-ADLabMockDrift -StoreRoot $store -ObjectId 'user:adm.jmorales' -Attribute 'samAccountName' -Value 'other.account' -ConfirmTestDrift } | Should -Throw '*cannot be changed*'
            Set-ADLabMockDrift -StoreRoot $store -ObjectId 'user:adm.jmorales' -Attribute 'description' -Value 'Unexpected fictitious description.' -ConfirmTestDrift
            $drifted = Get-TestPlan $store
            @($drifted.operations | Where-Object { $_.action -eq 'update-user' -and $_.objectId -eq 'user:adm.jmorales' }).Count | Should -Be 1
            Invoke-ADLabMockApply -StoreRoot $store -Plan $drifted | Out-Null
            $user = (Get-ADLabMockState -StoreRoot $store).objects.users['user:adm.jmorales']
            $user.description | Should -Match 'administrative lab account'
            @((Get-TestPlan $store).operations).Count | Should -Be 0
        }
        finally { Remove-TestStore $store }
    }
}

Describe 'Scenario 9 - persistence across processes' {
    It 'reloads the simulated directory from a new PowerShell process' {
        $store = New-TestStore
        try {
            Invoke-ADLabMockApply -StoreRoot $store -Plan (Get-TestPlan $store) | Out-Null
            $probe = @"
Import-Module '$script:RepoRoot/powershell/modules/ADLab.Common' -Force
Import-Module '$script:RepoRoot/powershell/modules/ADLab.Mock' -Force
`$state = Get-ADLabMockState -StoreRoot '$store'
if (-not `$state.objects.users.ContainsKey('user:adm.jmorales')) { exit 9 }
if (`$state.directoryKind -ne 'mock') { exit 8 }
exit 0
"@
            & pwsh -NoProfile -Command $probe
            $LASTEXITCODE | Should -Be 0
        }
        finally { Remove-TestStore $store }
    }
}

Describe 'Scenario 10 - operational safety' {
    It 'rejects a stale plan' {
        $store = New-TestStore
        try {
            $plan = Get-TestPlan $store
            Invoke-ADLabMockApply -StoreRoot $store -Plan $plan | Out-Null
            { Invoke-ADLabMockApply -StoreRoot $store -Plan $plan } | Should -Throw '*ADLAB_STALE_PLAN*'
            @((Get-ADLabMockState -StoreRoot $store).objects.users.Keys).Count | Should -Be 4
        }
        finally { Remove-TestStore $store }
    }

    It 'refuses a destructive apply until it is confirmed' {
        $store = New-TestStore
        try {
            $desired = Join-Path $store 'desired'
            Add-ADLabDesiredOrganizationalUnit -ConfigRoot $desired -Name 'Sandbox' -Parent '' -Description 'Empty fictitious OU used to test confirmed deletion.'
            Invoke-ADLabMockApply -StoreRoot $store -Plan (Get-TestPlan $store) | Out-Null
            Add-ADLabDesiredRetirement -ConfigRoot $desired -ObjectId 'ou:sandbox' -ObjectType 'organizationalUnit' -Confirm 'delete'
            $plan = Get-TestPlan $store
            @($plan.operations | Where-Object { $_.destructive -and $_.objectId -eq 'ou:sandbox' }).Count | Should -Be 1
            { Invoke-ADLabMockApply -StoreRoot $store -Plan $plan } | Should -Throw '*ADLAB_CONFIRMATION_REQUIRED*'
            (Get-ADLabMockState -StoreRoot $store).objects.organizationalUnits.ContainsKey('ou:sandbox') | Should -BeTrue
            Invoke-ADLabMockApply -StoreRoot $store -Plan $plan -AllowDestructive | Out-Null
            (Get-ADLabMockState -StoreRoot $store).objects.organizationalUnits.ContainsKey('ou:sandbox') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $store 'backups') | Should -BeTrue
            @(Get-ChildItem -LiteralPath (Join-Path $store 'backups') -Filter 'before-destructive-*.json').Count | Should -BeGreaterThan 0
        }
        finally { Remove-TestStore $store }
    }

    It 'keeps unmanaged objects and restores a corrupt state file' {
        $store = New-TestStore
        try {
            Invoke-ADLabMockApply -StoreRoot $store -Plan (Get-TestPlan $store) | Out-Null
            Add-ADLabMockUnmanagedObject -StoreRoot $store -ConfirmTestDrift -Object @{
                id = 'computer:ws-orphan-01'; objectType = 'computer'; name = 'WS-ORPHAN-01'
                samAccountName = 'WS-ORPHAN-01$'; class = 'workstation'
                description = 'Unmanaged simulated computer'; organizationalUnit = 'Computers/Workstations'
                ouId = 'ou:computers/workstations'; distinguishedName = 'CN=WS-ORPHAN-01,OU=Workstations,OU=Computers,DC=ad,DC=empresa,DC=test'
                enabled = $true; domainJoined = $false; simulated = $true
            }
            $plan = Get-TestPlan $store
            @($plan.operations | Where-Object { $_.objectId -eq 'computer:ws-orphan-01' }).Count | Should -Be 0
            @($plan.undeclared | Where-Object { $_.objectId -eq 'computer:ws-orphan-01' }).Count | Should -Be 1
            Invoke-ADLabMockApply -StoreRoot $store -Plan $plan | Out-Null
            (Get-ADLabMockState -StoreRoot $store).objects.computers.ContainsKey('computer:ws-orphan-01') | Should -BeTrue
            Set-Content -LiteralPath (Join-Path $store 'state.json') -Value '{ not json' -Encoding utf8
            { Get-ADLabMockState -StoreRoot $store } | Should -Throw '*ADLAB_STATE_CORRUPT*'
            Restore-ADLabMockState -StoreRoot $store -Confirm 'ad-recover' | Out-Null
            (Get-ADLabMockState -StoreRoot $store).objects.users.ContainsKey('user:adm.jmorales') | Should -BeTrue
            { Restore-ADLabMockState -StoreRoot $store -Confirm 'nope' } | Should -Throw '*ADLAB_CONFIRMATION_REQUIRED*'
        }
        finally { Remove-TestStore $store }
    }

    It 'resets only the simulated directory' {
        $store = New-TestStore
        try {
            Invoke-ADLabMockApply -StoreRoot $store -Plan (Get-TestPlan $store) | Out-Null
            $sentinelDirectory = Join-Path ([System.IO.Path]::GetTempPath()) ('adlab-sentinel-' + [guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Path $sentinelDirectory | Out-Null
            $sentinel = Join-Path $sentinelDirectory 'terraform.tfstate'
            Set-Content -LiteralPath $sentinel -Value 'do-not-touch' -Encoding utf8
            $sentinelHash = (Get-FileHash -LiteralPath $sentinel -Algorithm SHA256).Hash
            $terraformState = Join-Path $script:RepoRoot 'terraform/environments/local/terraform.tfstate'
            $terraformHash = $null
            if (Test-Path -LiteralPath $terraformState) {
                $terraformHash = (Get-FileHash -LiteralPath $terraformState -Algorithm SHA256).Hash
            }
            { Reset-ADLabMockStore -StoreRoot $store -Confirm 'nope' } | Should -Throw '*ADLAB_CONFIRMATION_REQUIRED*'
            { Initialize-ADLabMockStore -StoreRoot (Join-Path $script:RepoRoot 'terraform/environments/local') -ConfigRoot $script:ConfigRoot } | Should -Throw '*ADLAB_INVALID_STORE*'
            Reset-ADLabMockStore -StoreRoot $store -Confirm 'ad-reset'
            @((Get-ADLabMockState -StoreRoot $store).objects.users.Keys).Count | Should -Be 0
            (Get-Content -LiteralPath (Join-Path $store 'desired/users.json') -Raw) | Should -Match 'adm.jmorales'
            (Get-FileHash -LiteralPath $sentinel -Algorithm SHA256).Hash | Should -Be $sentinelHash
            if ($terraformHash) {
                (Get-FileHash -LiteralPath $terraformState -Algorithm SHA256).Hash | Should -Be $terraformHash
            }
            (Get-Content -LiteralPath $sentinel -Raw).Trim() | Should -Be 'do-not-touch'
        }
        finally {
            Remove-TestStore $store
            if ($sentinelDirectory) { Remove-Item -LiteralPath $sentinelDirectory -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'rejects a second writer while the state lock is held' {
        $store = New-TestStore
        try {
            $lockPath = Join-Path $store 'state.lock'
            $stream = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
            try {
                { Get-ADLabMockState -StoreRoot $store -LockTimeoutMilliseconds 200 } | Should -Throw '*ADLAB_LOCK*'
            }
            finally { $stream.Dispose() }
        }
        finally { Remove-TestStore $store }
    }
}

Describe 'Demo company profile' {
    It 'adds fictitious departments without removing the baseline identities' {
        $store = New-TestStore
        try {
            Merge-ADLabDemoProfile -ConfigRoot (Join-Path $store 'desired') -ProfileRoot (Join-Path $script:ConfigRoot 'profiles/demo') | Out-Null
            Invoke-ADLabMockApply -StoreRoot $store -Plan (Get-TestPlan $store) | Out-Null
            $state = Get-ADLabMockState -StoreRoot $store
            foreach ($id in @('user:adm.jmorales', 'user:it.afernandez', 'user:hr.lbenitez', 'user:mgmt.csolis')) {
                $state.objects.users.ContainsKey($id) | Should -BeTrue
            }
            $state.objects.users['user:hr.tdiaz'].enabled | Should -BeFalse
            @($state.objects.users['user:hr.tdiaz'].groupIds).Count | Should -Be 0
            $state.objects.users['user:svc.backup'].groupIds | Should -Be @('group:svc-backup')
            $state.objects.users['user:adm.jmorales'].groupIds | Should -Not -Contain 'group:domain admins'
            $members = Get-ADLabMockMembers -State $state -GroupId 'DL-Dev-FileShare'
            $members.directUsers.Count | Should -Be 0
            $members.directGroups | Should -Contain 'group:development-users'
            $members.transitiveUsers | Should -Contain 'user:dev.mrios'
            @((Get-TestPlan $store).operations).Count | Should -Be 0
            $raw = Get-Content -LiteralPath (Join-Path $store 'state.json') -Raw
            $raw | Should -Not -Match '"password"\s*:'
            $raw | Should -Match '"credentialStatus":"not-simulated"'
        }
        finally { Remove-TestStore $store }
    }
}

Describe 'Administration CLI' {
    It 'initializes, lists, plans, and applies without changing the repository config' {
        $store = New-TestStore
        try {
            Remove-Item -LiteralPath $store -Recurse -Force
            $init = Invoke-TestCli -Arguments @('-Noun', 'init', '-StoreRoot', $store, '-ConfigRoot', $script:ConfigRoot)
            $init.ExitCode | Should -Be 0
            $init.Output | Should -Match 'initialized'
            $plan = Invoke-TestCli -Arguments @('-Noun', 'plan', '-StoreRoot', $store, '-Output', 'json')
            $plan.ExitCode | Should -Be 0
            ($plan.Output | ConvertFrom-Json).summary.create | Should -BeGreaterThan 0
            $apply = Invoke-TestCli -Arguments @('-Noun', 'apply', '-StoreRoot', $store)
            $apply.ExitCode | Should -Be 0
            $users = Invoke-TestCli -Arguments @('-Noun', 'users', '-Verb', 'list', '-StoreRoot', $store, '-Output', 'json')
            $users.ExitCode | Should -Be 0
            @($users.Output | ConvertFrom-Json | Where-Object { $_.SamAccountName -eq 'adm.jmorales' }).Count | Should -Be 1
            $stale = Invoke-TestCli -Arguments @('-Noun', 'apply', '-StoreRoot', $store)
            $stale.ExitCode | Should -Be 2
            $reset = Invoke-TestCli -Arguments @('-Noun', 'reset', '-StoreRoot', $store)
            $reset.ExitCode | Should -Be 4
            $missing = Join-Path ([System.IO.Path]::GetTempPath()) ('adlab-missing-' + [guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Path $missing | Out-Null
            try {
                $gone = Invoke-TestCli -Arguments @('-Noun', 'status', '-StoreRoot', $missing)
                $gone.ExitCode | Should -Be 3
            }
            finally { Remove-Item -LiteralPath $missing -Recurse -Force }
            $tree = Invoke-TestCli -Arguments @('-Noun', 'ou', '-Verb', 'tree', '-StoreRoot', $store)
            $tree.ExitCode | Should -Be 0
            $tree.Output | Should -Match 'ad.empresa.test'
        }
        finally { Remove-TestStore $store }
    }
}

Describe 'Profile selection' {
    BeforeAll {
        $script:ProfileData = Join-Path ([System.IO.Path]::GetTempPath()) ('adlab-profiles-' + [guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Path $script:ProfileData | Out-Null
        $script:BaseStore = [System.IO.Path]::GetFullPath((Join-Path $script:ProfileData 'adlab'))
        $script:DemoStore = [System.IO.Path]::GetFullPath((Join-Path $script:ProfileData 'adlab-demo'))
    }

    AfterAll {
        if ($script:ProfileData -and (Test-Path -LiteralPath $script:ProfileData)) {
            Remove-Item -LiteralPath $script:ProfileData -Recurse -Force
        }
    }

    It 'resolves an explicit profile ahead of the environment and the default' {
        $explicit = Resolve-ADLabProfile -Profile 'base' -EnvironmentProfile 'demo' -DataRoot $script:ProfileData
        $explicit.Name | Should -Be 'base'
        $explicit.Source | Should -Be 'command'
        $explicit.StoreRoot | Should -Be $script:BaseStore

        $fromEnvironment = Resolve-ADLabProfile -EnvironmentProfile 'DEMO' -DataRoot $script:ProfileData
        $fromEnvironment.Name | Should -Be 'demo'
        $fromEnvironment.Source | Should -Be 'environment'
        $fromEnvironment.StoreRoot | Should -Be $script:DemoStore
        $fromEnvironment.InitCommand | Should -Be 'make ad-demo'

        $default = Resolve-ADLabProfile -DataRoot $script:ProfileData
        $default.Name | Should -Be 'base'
        $default.Source | Should -Be 'default'
        $default.InitCommand | Should -Be 'make ad-init PROFILE=base'
        $script:DemoStore.StartsWith($script:BaseStore + [System.IO.Path]::DirectorySeparatorChar) | Should -BeFalse
        { Resolve-ADLabProfile -Profile 'lab' -DataRoot $script:ProfileData } | Should -Throw '*ADLAB_PROFILE*'
        { Resolve-ADLabProfile -Profile 'base' -StoreRoot $script:ProfileData -DataRoot $script:ProfileData } | Should -Throw '*cannot be combined*'
    }

    It 'rejects an unknown profile and a missing base state without creating directories' {
        $unknown = Invoke-TestCli -Arguments @('-Noun', 'status', '-Profile', 'lab', '-DataRoot', $script:ProfileData)
        $unknown.ExitCode | Should -Be 1
        $unknown.Output | Should -Match 'ADLAB_PROFILE'
        Test-Path -LiteralPath (Join-Path $script:ProfileData 'lab') | Should -BeFalse

        $missing = Invoke-TestCli -Arguments @('-Noun', 'status', '-Profile', 'base', '-DataRoot', $script:ProfileData)
        $missing.ExitCode | Should -Be 3
        $missing.Output | Should -Match 'ADLAB_STATE_MISSING'
        $missing.Output | Should -Match 'make ad-init PROFILE=base'
        Test-Path -LiteralPath $script:BaseStore | Should -BeFalse

        $missingDemo = Invoke-TestCli -Arguments @('-Noun', 'status', '-DataRoot', $script:ProfileData) -Environment @{ ADLAB_PROFILE = 'demo' }
        $missingDemo.ExitCode | Should -Be 3
        $missingDemo.Output | Should -Match 'adlab-demo'
        $missingDemo.Output | Should -Match 'make ad-demo'
        Test-Path -LiteralPath $script:DemoStore | Should -BeFalse

        $override = Invoke-TestCli -Arguments @('-Noun', 'status', '-Profile', 'base', '-DataRoot', $script:ProfileData) -Environment @{ ADLAB_PROFILE = 'demo' }
        $override.ExitCode | Should -Be 3
        $override.Output | Should -Match 'make ad-init PROFILE=base'
        $override.Output | Should -Not -Match 'adlab-demo'
    }

    It 'keeps base and demo directories, queries, plans, and resets independent' {
        $init = Invoke-TestCli -Arguments @('-Noun', 'init', '-Profile', 'base', '-DataRoot', $script:ProfileData, '-ConfigRoot', $script:ConfigRoot)
        $init.ExitCode | Should -Be 0
        $init.Output | Should -Match 'initialized'
        $apply = Invoke-TestCli -Arguments @('-Noun', 'plan', '-Profile', 'base', '-DataRoot', $script:ProfileData)
        $apply.ExitCode | Should -Be 0
        $applied = Invoke-TestCli -Arguments @('-Noun', 'apply', '-Profile', 'base', '-DataRoot', $script:ProfileData)
        $applied.ExitCode | Should -Be 0
        $basePlan = Invoke-TestCli -Arguments @('-Noun', 'plan', '-Profile', 'base', '-DataRoot', $script:ProfileData)
        $basePlan.ExitCode | Should -Be 0
        $basePlan.Output | Should -Match 'No managed changes'

        $demo = Invoke-TestCli -Arguments @('-Noun', 'demo', '-DataRoot', $script:ProfileData) -Environment @{ ADLAB_PROFILE = 'base' }
        $demo.ExitCode | Should -Be 0
        $demo.Output | Should -Match 'initialized'
        $demo.Output | Should -Match 'adlab-demo'
        $again = Invoke-TestCli -Arguments @('-Noun', 'demo', '-Profile', 'demo', '-DataRoot', $script:ProfileData)
        $again.ExitCode | Should -Be 0
        $again.Output | Should -Match 'unchanged'
        $demoPlan = Invoke-TestCli -Arguments @('-Noun', 'plan', '-Profile', 'demo', '-DataRoot', $script:ProfileData)
        $demoPlan.ExitCode | Should -Be 0
        $demoPlan.Output | Should -Match 'No managed changes'

        foreach ($pair in @(
            @{ Profile = 'base'; Users = 4; Groups = 7; Computers = 0 },
            @{ Profile = 'demo'; Users = 10; Groups = 13; Computers = 4 }
        )) {
            $status = Invoke-TestCli -Arguments @('-Noun', 'status', '-Profile', $pair.Profile, '-DataRoot', $script:ProfileData, '-Output', 'json')
            $status.ExitCode | Should -Be 0
            $parsed = $status.Output | ConvertFrom-Json
            $parsed.Profile | Should -Be $pair.Profile
            $parsed.Users | Should -Be $pair.Users
            $parsed.Groups | Should -Be $pair.Groups
            $parsed.Computers | Should -Be $pair.Computers
            $parsed.ManagedChanges | Should -Be 0
            $parsed.StoreRoot | Should -Be $(if ($pair.Profile -eq 'base') { $script:BaseStore } else { $script:DemoStore })
            $parsed.DesiredRoot | Should -Be (Join-Path $parsed.StoreRoot 'desired')
            $parsed.StatePath | Should -Be (Join-Path $parsed.StoreRoot 'state.json')
            foreach ($noun in @('users', 'groups', 'computers', 'policies')) {
                $query = Invoke-TestCli -Arguments @('-Noun', $noun, '-Verb', 'list', '-Profile', $pair.Profile, '-DataRoot', $script:ProfileData)
                $query.ExitCode | Should -Be 0
            }
            $tree = Invoke-TestCli -Arguments @('-Noun', 'ou', '-Verb', 'tree', '-Profile', $pair.Profile, '-DataRoot', $script:ProfileData)
            $tree.ExitCode | Should -Be 0
            $tree.Output | Should -Match 'ad.empresa.test'
        }

        $baseGroups = Invoke-TestCli -Arguments @('-Noun', 'groups', '-Verb', 'list', '-Profile', 'base', '-DataRoot', $script:ProfileData)
        $baseGroups.Output | Should -Not -Match 'DL-Dev-FileShare'
        $demoGroups = Invoke-TestCli -Arguments @('-Noun', 'groups', '-Verb', 'list', '-Profile', 'demo', '-DataRoot', $script:ProfileData)
        $demoGroups.Output | Should -Match 'DL-Dev-FileShare'
        $demoUsers = Invoke-TestCli -Arguments @('-Noun', 'users', '-Verb', 'list', '-Profile', 'demo', '-DataRoot', $script:ProfileData)
        $demoUsers.Output | Should -Match 'dev.mrios'

        $demoState = Join-Path $script:DemoStore 'state.json'
        $demoHash = (Get-FileHash -LiteralPath $demoState -Algorithm SHA256).Hash
        $foreign = Invoke-TestCli -Arguments @('-Noun', 'apply', '-Profile', 'demo', '-DataRoot', $script:ProfileData, '-PlanPath', (Join-Path $script:BaseStore 'plans/latest.json'))
        $foreign.ExitCode | Should -Be 1
        $foreign.Output | Should -Match 'ADLAB_PROFILE_MISMATCH'
        (Get-FileHash -LiteralPath $demoState -Algorithm SHA256).Hash | Should -Be $demoHash

        $copied = Join-Path $script:DemoStore 'plans/imported-from-base.json'
        Copy-Item -LiteralPath (Join-Path $script:BaseStore 'plans/latest.json') -Destination $copied
        $imported = Invoke-TestCli -Arguments @('-Noun', 'apply', '-Profile', 'demo', '-DataRoot', $script:ProfileData, '-PlanPath', $copied)
        $imported.ExitCode | Should -Be 1
        $imported.Output | Should -Match 'ADLAB_PROFILE_MISMATCH'
        (Get-FileHash -LiteralPath $demoState -Algorithm SHA256).Hash | Should -Be $demoHash

        $reset = Invoke-TestCli -Arguments @('-Noun', 'reset', '-Profile', 'base', '-DataRoot', $script:ProfileData) -Confirm 'ad-reset'
        $reset.ExitCode | Should -Be 0
        $baseAfter = Invoke-TestCli -Arguments @('-Noun', 'status', '-Profile', 'base', '-DataRoot', $script:ProfileData, '-Output', 'json')
        ($baseAfter.Output | ConvertFrom-Json).Users | Should -Be 0
        $demoAfter = Invoke-TestCli -Arguments @('-Noun', 'status', '-Profile', 'demo', '-DataRoot', $script:ProfileData, '-Output', 'json')
        ($demoAfter.Output | ConvertFrom-Json).Users | Should -Be 10
        (Get-FileHash -LiteralPath $demoState -Algorithm SHA256).Hash | Should -Be $demoHash
    }
}
