BeforeAll {
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    $script:ConfigRoot = Join-Path $script:RepoRoot 'config'
    Import-Module (Join-Path $script:RepoRoot 'powershell/modules/ADLab.Common') -Force
    Import-Module (Join-Path $script:RepoRoot 'powershell/modules/ADLab.Windows') -Force
}

Describe 'Declarative configuration' {
    It 'accepts the lab configuration' {
        $result = Test-ADLabConfiguration -ConfigRoot $script:ConfigRoot
        $result.Errors | Should -BeNullOrEmpty
        $result.IsValid | Should -BeTrue
    }

    It 'creates parent organizational units before children' {
        $plan = Get-ADLabDirectoryPlan -ConfigRoot $script:ConfigRoot
        $paths = @($plan.OrganizationalUnits.Path)
        [array]::IndexOf($paths, 'Users') | Should -BeLessThan ([array]::IndexOf($paths, 'Users/IT'))
        [array]::IndexOf($paths, 'Computers') | Should -BeLessThan ([array]::IndexOf($paths, 'Computers/Testing'))
    }

    It 'keeps the administrative account out of Domain Admins and Standard-Users' {
        $plan = Get-ADLabDirectoryPlan -ConfigRoot $script:ConfigRoot
        $admin = @($plan.Users | Where-Object { $_.AccountType -eq 'administrative' })
        $admin.Count | Should -Be 1
        $admin[0].Groups | Should -Be @('IT-Administrators')
        $plan.Users.Groups | Should -Not -Contain 'Domain Admins'
    }

    It 'does not put passwords in the directory plan' {
        $plan = Get-ADLabDirectoryPlan -ConfigRoot $script:ConfigRoot
        ($plan | ConvertTo-Json -Depth 8) | Should -Not -Match '(?i)"password"\s*:'
    }

    It 'scopes the password policy to the domain and skips BitLocker' {
        $plan = Get-ADLabDirectoryPlan -ConfigRoot $script:ConfigRoot
        $plan.PasswordPolicy.scope | Should -Be 'domain'
        $bitlocker = @($plan.GroupPolicies | Where-Object { $_.Name -eq 'GPO-SEC-BitLocker' })[0]
        $bitlocker.Action | Should -Be 'skip'
        $laps = @($plan.GroupPolicies | Where-Object { $_.Name -eq 'GPO-SEC-WindowsLAPS' })[0]
        $laps.Link | Should -BeNullOrEmpty
        @($plan.GroupPolicies | Where-Object { $_.Link -and $_.Link.DistinguishedName -eq $plan.DomainDn }).Count | Should -Be 0
    }

    It 'rejects a password shorter than the domain policy' {
        $temp = Join-Path ([System.IO.Path]::GetTempPath()) ("adlab-" + [guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Copy-Item -Path (Join-Path $script:ConfigRoot '*') -Destination $temp -Recurse
        $policyPath = Join-Path $temp 'policies.json'
        $policy = Get-Content -LiteralPath $policyPath -Raw | ConvertFrom-Json
        $policy.passwordPolicy.minPasswordLength = 8
        $policy | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $policyPath -Encoding utf8
        $result = Test-ADLabConfiguration -ConfigRoot $temp
        $result.IsValid | Should -BeFalse
        Remove-Item -LiteralPath $temp -Recurse -Force
    }
}

Describe 'Windows adapters with a fake directory' {
    It 'does not create an organizational unit that already exists' {
        $plan = Get-ADLabDirectoryPlan -ConfigRoot $script:ConfigRoot
        $state = @{ Calls = @() }
        $native = {
            param($Command, $Parameters)
            $state.Calls += $Command
            if ($Command -eq 'Get-ADOrganizationalUnit') {
                return [pscustomobject]@{ DistinguishedName = $Parameters.LDAPFilter }
            }
            throw "Unexpected command $Command"
        }.GetNewClosure()

        $results = @(Add-ADLabOrganizationalUnits -Plan $plan -NativeCommand $native)
        $state.Calls | Should -Not -Contain 'New-ADOrganizationalUnit'
        @($results | Where-Object { $_.Action -eq 'unchanged' }).Count | Should -Be $plan.OrganizationalUnits.Count
    }

    It 'supports WhatIf without creating organizational units' {
        $plan = Get-ADLabDirectoryPlan -ConfigRoot $script:ConfigRoot
        $state = @{ Calls = @() }
        $native = {
            param($Command, $Parameters)
            $state.Calls += $Command
            if ($Command -eq 'Get-ADOrganizationalUnit') { return $null }
            throw "Unexpected command $Command"
        }.GetNewClosure()

        Add-ADLabOrganizationalUnits -Plan $plan -NativeCommand $native -WhatIf | Out-Null
        $state.Calls | Should -Not -Contain 'New-ADOrganizationalUnit'
    }

    It 'skips feature installation when the roles are already installed' {
        $state = @{ Calls = @() }
        $native = {
            param($Command, $Parameters)
            $state.Calls += $Command
            return [pscustomobject]@{ Name = $Parameters.Name; InstallState = 'Installed' }
        }.GetNewClosure()

        $results = @(Install-ADLabDomainService -NativeCommand $native)
        $state.Calls | Should -Not -Contain 'Install-WindowsFeature'
        @($results | Where-Object { $_.Action -ne 'unchanged' }).Count | Should -Be 0
    }

    It 'does not promote a controller that already hosts the lab domain' {
        $secure = New-Object System.Security.SecureString
        foreach ($char in (([guid]::NewGuid().ToString('N') + 'Aa1!')).ToCharArray()) {
            $secure.AppendChar($char)
        }
        $state = @{ Calls = @() }
        $native = {
            param($Command, $Parameters)
            $state.Calls += $Command
            if ($Command -eq 'Get-ADDomain') {
                return [pscustomobject]@{ DNSRoot = 'ad.empresa.test' }
            }
            throw "Unexpected command $Command"
        }.GetNewClosure()

        $result = Initialize-ADLabForest -DomainFqdn 'ad.empresa.test' -NetbiosName 'EMPRESA' -SafeModeAdministratorPassword $secure -NativeCommand $native
        $result.Action | Should -Be 'unchanged'
        $state.Calls | Should -Not -Contain 'Install-ADDSForest'
    }

    It 'refuses a domain outside the .test namespace before calling a Windows command' {
        $secure = New-Object System.Security.SecureString
        foreach ($char in (([guid]::NewGuid().ToString('N') + 'Aa1!')).ToCharArray()) {
            $secure.AppendChar($char)
        }
        $native = { param($Command, $Parameters) throw "Unexpected command $Command" }
        { Initialize-ADLabForest -DomainFqdn 'example.com' -NetbiosName 'EXAMPLE' -SafeModeAdministratorPassword $secure -NativeCommand $native } |
            Should -Throw '*test*'
    }

    It 'skips BitLocker and does not update the LAPS schema while applying policy' {
        $plan = Get-ADLabDirectoryPlan -ConfigRoot $script:ConfigRoot
        $state = @{ Calls = @(); Names = @() }
        $native = {
            param($Command, $Parameters)
            $state.Calls += $Command
            if ($Parameters.ContainsKey('Name')) { $state.Names += $Parameters.Name }
            if ($Command -eq 'Update-LapsADSchema') { throw 'Schema update must not run.' }
            if ($Command -eq 'Get-GPO') { return [pscustomobject]@{ DisplayName = $Parameters.Name } }
            if ($Command -eq 'Get-GPInheritance') { return [pscustomobject]@{ GpoLinks = @() } }
            return $null
        }.GetNewClosure()

        Set-ADLabGroupPolicy -Plan $plan -NativeCommand $native | Out-Null
        $state.Names | Should -Not -Contain 'GPO-SEC-BitLocker'
        $state.Calls | Should -Not -Contain 'Update-LapsADSchema'
    }

    It 'refuses to link a GPO at the domain root' {
        $plan = Get-ADLabDirectoryPlan -ConfigRoot $script:ConfigRoot
        $plan.GroupPolicies = @([pscustomobject]@{
            Name    = 'GPO-SEC-Firewall'
            Action  = 'apply-registry'
            Notes   = 'Invalid link used only by the unit test.'
            Link    = [pscustomobject]@{ Enabled = $true; DistinguishedName = $plan.DomainDn; Order = 1 }
            Registry = @()
            Permissions = $null
        })
        $native = { param($Command, $Parameters) throw "Unexpected command $Command" }
        { Set-ADLabGroupPolicy -Plan $plan -NativeCommand $native } | Should -Throw '*domain root*'
    }
}

Describe 'PowerShell script syntax' {
    It 'parses every lab script' {
        $files = @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'powershell') -Recurse -Include *.ps1, *.psm1)
        $files.Count | Should -BeGreaterThan 8
        foreach ($file in $files) {
            $tokens = $null
            $parseErrors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$parseErrors)
            $parseErrors | Should -BeNullOrEmpty
        }
    }
}
