Set-StrictMode -Version 3.0

function Get-ADLabStateObjects {
    param($State, [string]$Name)

    if ($null -eq $State) { return @{} }
    $objects = Get-ADLabMapValue $State 'objects' $null
    $map = Get-ADLabMapValue $objects $Name $null
    if ($null -eq $map) { return @{} }
    return $map
}

function Test-ADLabCanonicalEqual {
    param($Left, $Right)
    return (ConvertTo-ADLabCanonicalJson $Left) -eq (ConvertTo-ADLabCanonicalJson $Right)
}

function Get-ADLabSetDelta {
    param($CurrentIds, $DesiredIds)

    $currentSet = @{}
    $desiredSet = @{}
    foreach ($value in @(ConvertTo-ADLabArray $CurrentIds)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$value)) { $currentSet[[string]$value] = $true }
    }
    foreach ($value in @(ConvertTo-ADLabArray $DesiredIds)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$value)) { $desiredSet[[string]$value] = $true }
    }
    $added = New-Object System.Collections.Generic.List[string]
    $removed = New-Object System.Collections.Generic.List[string]
    foreach ($value in @($desiredSet.Keys)) {
        if (-not $currentSet.ContainsKey($value)) { $added.Add($value) }
    }
    foreach ($value in @($currentSet.Keys)) {
        if (-not $desiredSet.ContainsKey($value)) { $removed.Add($value) }
    }
    return @{
        Added   = @($added | Sort-Object)
        Removed = @($removed | Sort-Object)
    }
}

function Get-ADLabFieldPatch {
    param($Current, $Desired, [string[]]$Fields)

    $before = @{}
    $after = @{}
    foreach ($field in $Fields) {
        $left = Get-ADLabMapValue $Current $field $null
        $right = Get-ADLabMapValue $Desired $field $null
        if (-not (Test-ADLabCanonicalEqual $left $right)) {
            $before[$field] = Copy-ADLabData $left
            $after[$field] = Copy-ADLabData $right
        }
    }
    if ($after.Count -eq 0) { return $null }
    return @{ before = $before; after = $after }
}

function Add-ADLabPlanOperation {
    param($Operations, [string]$Action, [string]$ObjectType, [string]$ObjectId, $Before, $After, $Edge, [int]$Depth, [bool]$Destructive)

    $Operations.Add(@{
        action       = $Action
        objectType   = $ObjectType
        objectId     = $ObjectId
        destructive  = $Destructive
        before       = Copy-ADLabData $Before
        after        = Copy-ADLabData $After
        edge         = Copy-ADLabData $Edge
        depth        = $Depth
    })
}

function Get-ADLabOuDepth {
    param($Object)

    $path = [string](Get-ADLabMapValue $Object 'path' '')
    if ([string]::IsNullOrEmpty($path)) { return 0 }
    return @($path.Split('/')).Count
}

function Get-ADLabProtectedObjectIds {
    return @(
        'policy:gpo-sec-localadministrators', 'policy:gpo-sec-windowsdefender', 'policy:gpo-sec-firewall',
        'policy:gpo-sec-screenlock', 'policy:gpo-sec-usbrestrictions', 'policy:gpo-sec-windowslaps',
        'policy:gpo-sec-audit', 'policy:gpo-sys-windowsupdate', 'policy:gpo-sec-softwareinstallation',
        'policy:gpo-sec-softwareinstallationallow', 'policy:gpo-sec-usballow', 'policy:gpo-sec-bitlocker'
    )
}

function Assert-ADLabRetirements {
    param($Model, $State)

    $protected = @(Get-ADLabProtectedObjectIds)
    foreach ($retirement in @($Model.retirements.Values)) {
        $objectId = [string]$retirement.objectId
        if ($protected -contains $objectId) {
            throw "ADLAB_PROTECTED_OBJECT: '$objectId' is part of the lab baseline and cannot be deleted."
        }
        if ($retirement.objectType -ne 'organizationalUnit') { continue }
        $ou = $null
        if ($Model.organizationalUnits.ContainsKey($objectId)) { $ou = $Model.organizationalUnits[$objectId] }
        if ($null -eq $ou -and (Get-ADLabStateObjects $State 'organizationalUnits').ContainsKey($objectId)) {
            $ou = (Get-ADLabStateObjects $State 'organizationalUnits')[$objectId]
        }
        if ($null -eq $ou) { continue }
        $path = [string]$ou.path
        $dependents = New-Object System.Collections.Generic.List[string]
        foreach ($collectionName in @('organizationalUnits', 'users', 'groups', 'computers')) {
            $desiredMap = Get-ADLabMapValue $Model $collectionName @{}
            $currentMap = Get-ADLabStateObjects $State $collectionName
            foreach ($candidate in @($desiredMap.Values) + @($currentMap.Values)) {
                $candidatePath = [string](Get-ADLabMapValue $candidate 'path' '')
                $candidateOu = [string](Get-ADLabMapValue $candidate 'organizationalUnit' '')
                $sameObject = [string](Get-ADLabMapValue $candidate 'id' '') -eq $objectId
                $childOu = -not $sameObject -and $candidatePath.StartsWith($path + '/', [System.StringComparison]::OrdinalIgnoreCase)
                $contained = $candidateOu -eq $path -or $candidateOu.StartsWith($path + '/', [System.StringComparison]::OrdinalIgnoreCase)
                if ($childOu -or ($collectionName -ne 'organizationalUnits' -and $contained)) {
                    $dependents.Add([string](Get-ADLabMapValue $candidate 'id' ''))
                }
            }
        }
        if ($dependents.Count -gt 0) {
            throw "ADLAB_DEPENDENT_OBJECTS: organizational unit '$path' still contains objects."
        }
    }
}

function New-ADLabReconciliationPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigRoot,
        [Parameter(Mandatory = $true)]
        $CurrentState
    )

    $model = Get-ADLabDesiredModel -ConfigRoot $ConfigRoot
    Assert-ADLabRetirements -Model $model -CurrentState $CurrentState
    $operations = New-Object System.Collections.Generic.List[object]
    $undeclared = New-Object System.Collections.Generic.List[object]
    $retirements = $model.retirements

    $currentDomain = Get-ADLabMapValue $CurrentState 'domain' $null
    if (-not (Test-ADLabCanonicalEqual $currentDomain $model.domain)) {
        $action = $(if ($null -eq $currentDomain) { 'set-domain' } else { 'update-domain' })
        Add-ADLabPlanOperation $operations $action 'domain' ('domain:' + [string]$model.domain.fqdn) $currentDomain $model.domain $null 0 $false
    }

    $collections = @(
        @{ Name = 'organizationalUnits'; Type = 'organizationalUnit'; Create = 'create-organizational-unit'; Update = 'update-organizational-unit'; Move = $null; Enable = $null; Disable = $null },
        @{ Name = 'groups'; Type = 'group'; Create = 'create-group'; Update = 'update-group'; Move = 'move-group'; Enable = $null; Disable = $null },
        @{ Name = 'users'; Type = 'user'; Create = 'create-user'; Update = 'update-user'; Move = 'move-user'; Enable = 'enable-user'; Disable = 'disable-user' },
        @{ Name = 'computers'; Type = 'computer'; Create = 'create-computer'; Update = 'update-computer'; Move = 'move-computer'; Enable = 'enable-computer'; Disable = 'disable-computer' },
        @{ Name = 'policies'; Type = 'policy'; Create = 'create-policy'; Update = 'update-policy'; Move = $null; Enable = $null; Disable = $null }
    )

    foreach ($collection in $collections) {
        $desiredMap = Get-ADLabMapValue $model $collection.Name @{}
        $currentMap = Get-ADLabStateObjects $CurrentState $collection.Name
        $seen = @{}
        foreach ($id in @($desiredMap.Keys)) { $seen[[string]$id] = $true }
        foreach ($id in @($currentMap.Keys)) { $seen[[string]$id] = $true }

        foreach ($id in @($seen.Keys | Sort-Object)) {
            $desired = $null
            $current = $null
            if ($desiredMap.ContainsKey($id)) { $desired = $desiredMap[$id] }
            if ($currentMap.ContainsKey($id)) { $current = $currentMap[$id] }
            $retired = $retirements.ContainsKey($id)

            if ($null -eq $desired -or $retired) {
                if ($null -ne $current -and $retired) {
                    Add-ADLabPlanOperation $operations ('delete-' + $collection.Type) $collection.Type $id $current $null $null 0 $true
                }
                elseif ($null -ne $current) {
                    $undeclared.Add(@{
                        objectType = $collection.Type
                        objectId   = $id
                        reason     = 'Present in the simulated directory and absent from the desired state.'
                    })
                }
                continue
            }

            if ($null -eq $current) {
                $depth = 0
                if ($collection.Type -eq 'organizationalUnit') { $depth = Get-ADLabOuDepth $desired }
                Add-ADLabPlanOperation $operations $collection.Create $collection.Type $id $null $desired $null $depth $false
                if ($collection.Type -eq 'user') {
                    foreach ($groupId in @(Get-ADLabMapValue $desired 'groupIds' @())) {
                        $edge = @{ subjectId = $id; subjectType = 'user'; containerId = [string]$groupId }
                        Add-ADLabPlanOperation $operations 'add-membership' 'membership' ($id + '|' + $groupId) $null $edge $edge 0 $false
                    }
                }
                if ($collection.Type -eq 'group') {
                    foreach ($memberId in @(Get-ADLabMapValue $desired 'memberIds' @())) {
                        $edge = @{ subjectId = [string]$memberId; subjectType = 'group'; containerId = $id }
                        Add-ADLabPlanOperation $operations 'add-membership' 'membership' ($memberId + '|' + $id) $null $edge $edge 0 $false
                    }
                }
                if ($collection.Type -eq 'policy') {
                    $link = Get-ADLabMapValue $desired 'link' $null
                    if ($null -ne $link) {
                        Add-ADLabPlanOperation $operations 'update-link' 'policyLink' ($id + '|link') $null $link $null 0 $false
                    }
                }
                continue
            }

            $locationFields = @('organizationalUnit', 'ouId', 'distinguishedName')
            $moved = $false
            if ($collection.Move) {
                $currentOu = [string](Get-ADLabMapValue $current 'organizationalUnit' '')
                $desiredOu = [string](Get-ADLabMapValue $desired 'organizationalUnit' '')
                if ($currentOu -ne $desiredOu) {
                    $moveAfter = @{
                        organizationalUnit = $desiredOu
                        ouId               = Get-ADLabMapValue $desired 'ouId' $null
                        distinguishedName  = Get-ADLabMapValue $desired 'distinguishedName' $null
                    }
                    if ($collection.Type -eq 'user') { $moveAfter.department = Get-ADLabMapValue $desired 'department' $null }
                    if ($collection.Type -eq 'computer') { $moveAfter.class = Get-ADLabMapValue $desired 'class' $null }
                    $moveBefore = @{
                        organizationalUnit = $currentOu
                        ouId               = Get-ADLabMapValue $current 'ouId' $null
                        distinguishedName  = Get-ADLabMapValue $current 'distinguishedName' $null
                    }
                    if ($collection.Type -eq 'user') { $moveBefore.department = Get-ADLabMapValue $current 'department' $null }
                    if ($collection.Type -eq 'computer') { $moveBefore.class = Get-ADLabMapValue $current 'class' $null }
                    Add-ADLabPlanOperation $operations $collection.Move $collection.Type $id $moveBefore $moveAfter $null 0 $false
                    $moved = $true
                }
            }

            if ($collection.Enable -and [bool](Get-ADLabMapValue $current 'enabled' $false) -ne [bool](Get-ADLabMapValue $desired 'enabled' $false)) {
                $enabled = [bool](Get-ADLabMapValue $desired 'enabled' $false)
                $action = $(if ($enabled) { $collection.Enable } else { $collection.Disable })
                Add-ADLabPlanOperation $operations $action $collection.Type $id @{ enabled = -not $enabled } @{ enabled = $enabled } $null 0 $false
            }

            $fields = @()
            switch ($collection.Type) {
                'organizationalUnit' { $fields = @('description', 'protectedFromAccidentalDeletion', 'name') }
                'group' { $fields = @('description', 'scope', 'category', 'accessModel', 'name') }
                'user' {
                    $fields = @('givenName', 'surname', 'displayName', 'description', 'accountType', 'userPrincipalName', 'changePasswordAtLogon', 'passwordNeverExpires', 'credentialStatus')
                    if (-not $moved) { $fields += @('department', 'distinguishedName') }
                }
                'computer' {
                    $fields = @('description', 'samAccountName', 'domainJoined', 'simulated')
                    if (-not $moved) { $fields += @('class', 'distinguishedName') }
                }
                'policy' { $fields = @('responsibility', 'status', 'implementation', 'action', 'enabled', 'notes', 'permissions', 'registry', 'appliedOnWindows') }
            }
            $patch = Get-ADLabFieldPatch $current $desired $fields
            if ($null -ne $patch) {
                Add-ADLabPlanOperation $operations $collection.Update $collection.Type $id $patch.before $patch.after $null 0 $false
            }

            if ($collection.Type -eq 'user') {
                $delta = Get-ADLabSetDelta (Get-ADLabMapValue $current 'groupIds' @()) (Get-ADLabMapValue $desired 'groupIds' @())
                foreach ($groupId in @($delta.Added)) {
                    $edge = @{ subjectId = $id; subjectType = 'user'; containerId = [string]$groupId }
                    Add-ADLabPlanOperation $operations 'add-membership' 'membership' ($id + '|' + $groupId) $null $edge $edge 0 $false
                }
                foreach ($groupId in @($delta.Removed)) {
                    $edge = @{ subjectId = $id; subjectType = 'user'; containerId = [string]$groupId }
                    Add-ADLabPlanOperation $operations 'remove-membership' 'membership' ($id + '|' + $groupId) $edge $null $edge 0 $false
                }
            }
            if ($collection.Type -eq 'group') {
                $delta = Get-ADLabSetDelta (Get-ADLabMapValue $current 'memberIds' @()) (Get-ADLabMapValue $desired 'memberIds' @())
                foreach ($memberId in @($delta.Added)) {
                    $edge = @{ subjectId = [string]$memberId; subjectType = 'group'; containerId = $id }
                    Add-ADLabPlanOperation $operations 'add-membership' 'membership' ($memberId + '|' + $id) $null $edge $edge 0 $false
                }
                foreach ($memberId in @($delta.Removed)) {
                    $edge = @{ subjectId = [string]$memberId; subjectType = 'group'; containerId = $id }
                    Add-ADLabPlanOperation $operations 'remove-membership' 'membership' ($memberId + '|' + $id) $edge $null $edge 0 $false
                }
            }
            if ($collection.Type -eq 'policy') {
                $currentLink = Get-ADLabMapValue $current 'link' $null
                $desiredLink = Get-ADLabMapValue $desired 'link' $null
                if (-not (Test-ADLabCanonicalEqual $currentLink $desiredLink)) {
                    Add-ADLabPlanOperation $operations 'update-link' 'policyLink' ($id + '|link') $currentLink $desiredLink $null 0 $false
                }
            }
        }
    }

    $rank = @{
        'set-domain' = 5; 'update-domain' = 6
        'create-organizational-unit' = 10; 'update-organizational-unit' = 20
        'create-group' = 30; 'update-group' = 40; 'move-group' = 45
        'create-user' = 50; 'update-user' = 60; 'move-user' = 70; 'enable-user' = 80; 'disable-user' = 85
        'create-computer' = 90; 'update-computer' = 100; 'move-computer' = 110; 'enable-computer' = 120; 'disable-computer' = 125
        'create-policy' = 130; 'update-policy' = 140; 'update-link' = 170
        'add-membership' = 150; 'remove-membership' = 160
        'delete-organizational-unit' = 900; 'delete-group' = 910; 'delete-user' = 920
        'delete-computer' = 930; 'delete-policy' = 940
    }
    $ordered = @($operations | Sort-Object @{ Expression = { $rank[$_.action] } }, @{ Expression = { $_.depth } }, @{ Expression = { $_.objectId } })
    $sequence = 1
    foreach ($operation in $ordered) {
        $operation.sequence = $sequence
        $operation.id = 'op-{0:d4}' -f $sequence
        $sequence++
    }

    $touched = @{}
    foreach ($operation in $ordered) {
        if ($operation.action -eq 'add-membership' -or $operation.action -eq 'remove-membership') {
            $touched[[string]$operation.edge.subjectId] = $true
            $touched[[string]$operation.edge.containerId] = $true
        }
        elseif ($operation.objectType -ne 'domain' -and $operation.objectType -ne 'policyLink') {
            $touched[[string]$operation.objectId] = $true
        }
    }
    $unchanged = 0
    foreach ($collection in $collections) {
        $desiredMap = Get-ADLabMapValue $model $collection.Name @{}
        foreach ($id in @($desiredMap.Keys)) {
            if (-not $touched.ContainsKey([string]$id)) { $unchanged++ }
        }
    }
    $undeclaredCount = 0
    foreach ($ignored in $undeclared) { $undeclaredCount++ }

    $summary = @{
        create = 0; update = 0; move = 0; enable = 0; disable = 0
        membershipAdd = 0; membershipRemove = 0; link = 0
        destructive = 0; unchanged = $unchanged; undeclared = $undeclaredCount
    }
    foreach ($operation in $ordered) {
        if ($operation.destructive) { $summary.destructive++ }
        $action = [string]$operation.action
        if ($action -eq 'update-link') { $summary.link++; continue }
        if ($action -eq 'add-membership') { $summary.membershipAdd++; continue }
        if ($action -eq 'remove-membership') { $summary.membershipRemove++; continue }
        if ($action -eq 'set-domain' -or $action.StartsWith('create-')) { $summary.create++; continue }
        if ($action.StartsWith('update-')) { $summary.update++; continue }
        if ($action.StartsWith('move-')) { $summary.move++; continue }
        if ($action.StartsWith('enable-')) { $summary.enable++; continue }
        if ($action.StartsWith('disable-')) { $summary.disable++; continue }
    }

    $desiredFingerprint = Get-ADLabDesiredFingerprint $model
    $currentFingerprint = Get-ADLabStateFingerprint $CurrentState
    $createdUtc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    $planId = 'plan-' + ([DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')) + '-' + (Get-ADLabSha256 ($desiredFingerprint + $currentFingerprint)).Substring(0, 8)
    return @{
        formatVersion       = 1
        id                  = $planId
        createdUtc          = $createdUtc
        planner             = 'ADLab.Common/0.1.2'
        simulated           = $true
        modifiesState       = $false
        desiredFingerprint  = $desiredFingerprint
        currentFingerprint  = $currentFingerprint
        operations          = @($ordered)
        undeclared          = @($undeclared.ToArray())
        summary             = $summary
    }
}

function Format-ADLabReconciliationPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $Plan
    )

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('Plan: ' + [string]$Plan.id)
    $lines.Add('CreatedUtc: ' + [string]$Plan.createdUtc)
    $lines.Add('ManagedChanges: ' + @($Plan.operations).Count)
    $lines.Add('Undeclared: ' + @($Plan.undeclared).Count)
    $lines.Add('Unchanged: ' + [string]$Plan.summary.unchanged)
    $lines.Add('Destructive: ' + [string]$Plan.summary.destructive)
    if (@($Plan.operations).Count -eq 0) {
        $lines.Add('No managed changes.')
    }
    foreach ($operation in @($Plan.operations)) {
        $mark = '~'
        $action = [string]$operation.action
        if ($action.StartsWith('create-') -or $action -eq 'set-domain' -or $action -eq 'add-membership') { $mark = '+' }
        elseif ($action.StartsWith('move-')) { $mark = '>' }
        elseif ($action.StartsWith('delete-') -or $action -eq 'remove-membership') { $mark = '-' }
        elseif ($action.StartsWith('enable-')) { $mark = '^' }
        elseif ($action.StartsWith('disable-')) { $mark = 'v' }
        $lines.Add(('{0:d4} {1} {2} {3}' -f [int]$operation.sequence, $mark, $action, [string]$operation.objectId))
    }
    foreach ($item in @($Plan.undeclared)) {
        $lines.Add('undeclared ' + [string]$item.objectType + ' ' + [string]$item.objectId)
    }
    return ($lines -join [Environment]::NewLine)
}

function Format-ADLabOrganizationalUnitTree {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $State
    )

    $units = @(Get-ADLabStateObjects $State 'organizationalUnits').Values
    $lines = New-Object System.Collections.Generic.List[string]
    $rootName = 'simulated-directory'
    if ($null -ne $State.domain) {
        $fqdn = [string](Get-ADLabMapValue $State.domain 'fqdn' '')
        if (-not [string]::IsNullOrWhiteSpace($fqdn)) { $rootName = $fqdn }
    }
    $lines.Add($rootName)
    function Add-ADLabTreeLevel {
        param($ParentPath, [int]$Depth)
        $children = @($units | Where-Object { [string](Get-ADLabMapValue $_ 'parentPath' '') -eq $ParentPath } | Sort-Object { [string]$_.name })
        foreach ($child in $children) {
            $lines.Add(('  ' * ($Depth + 1)) + [string]$child.name)
            Add-ADLabTreeLevel ([string]$child.path) ($Depth + 1)
        }
    }
    Add-ADLabTreeLevel '' 0
    return ($lines -join [Environment]::NewLine)
}
