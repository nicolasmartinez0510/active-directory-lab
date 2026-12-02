Set-StrictMode -Version 3.0

$commonModule = Join-Path $PSScriptRoot '../ADLab.Common'
if (-not (Get-Module -Name ADLab.Common)) {
    Import-Module $commonModule -Force
}

function Assert-ADLabStoreRoot {
    param([string]$StoreRoot)
    $full = [System.IO.Path]::GetFullPath($StoreRoot)
    $repo = [System.IO.Path]::GetFullPath((Get-ADLabRepositoryRoot))
    $separator = [System.IO.Path]::DirectorySeparatorChar
    if ($full.TrimEnd($separator) -eq $repo.TrimEnd($separator)) {
        throw 'ADLAB_INVALID_STORE: refusing to use the repository root as the simulated directory.'
    }
    if ($full -match '(?i)[\\/]terraform([\\/]|$)') {
        throw 'ADLAB_INVALID_STORE: refusing to use a Terraform directory as the simulated directory.'
    }
}

function Write-ADLabAtomicText {
    param([string]$Path, [string]$Content)
    $directory = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $directory)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }
    $temporary = $Path + '.tmp'
    $encoding = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($temporary, $Content, $encoding)
    [System.IO.File]::Move($temporary, $Path, $true)
}

function Invoke-ADLabMockLocked {
    param(
        [string]$StoreRoot,
        [scriptblock]$Action,
        [int]$TimeoutMilliseconds = 5000
    )
    if (-not (Test-Path -LiteralPath $StoreRoot)) {
        New-Item -ItemType Directory -Path $StoreRoot -Force | Out-Null
    }
    $lockPath = Join-Path $StoreRoot 'state.lock'
    $stream = $null
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMilliseconds)
    while ($null -eq $stream) {
        try {
            $stream = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        }
        catch {
            if ([DateTime]::UtcNow -ge $deadline) {
                throw "ADLAB_LOCK: another operation holds $lockPath."
            }
            Start-Sleep -Milliseconds 40
        }
    }
    try {
        & $Action
    }
    finally {
        $stream.Dispose()
    }
}

function Read-ADLabMockStateFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "ADLAB_STATE_MISSING: simulated directory state was not found at $Path."
    }
    $raw = [System.IO.File]::ReadAllText($Path)
    $parsed = $null
    try {
        $parsed = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
    }
    catch {
        throw "ADLAB_STATE_CORRUPT: simulated directory state is not valid JSON ($Path)."
    }
    $state = ConvertTo-ADLabHashtable $parsed
    if ([int](Get-ADLabMapValue $state 'formatVersion' 0) -ne 1) {
        throw 'ADLAB_STATE_CORRUPT: unsupported simulated directory format.'
    }
    $expected = Get-ADLabStateFingerprint $state
    $actual = [string](Get-ADLabMapValue $state 'integrity' '')
    if ($actual -ne $expected) {
        throw 'ADLAB_STATE_CORRUPT: simulated directory integrity check failed.'
    }
    return $state
}

function Write-ADLabMockStateFile {
    param([string]$Path, $State)
    $State.integrity = Get-ADLabStateFingerprint $State
    Write-ADLabAtomicText -Path $Path -Content ((ConvertTo-ADLabCanonicalJson $State) + "`n")
}

function Backup-ADLabMockStateFile {
    param([string]$StoreRoot, [string]$Label)
    $source = Join-Path $StoreRoot 'state.json'
    if (-not (Test-Path -LiteralPath $source)) { return $null }
    $folder = Join-Path $StoreRoot 'backups'
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')
    $destination = Join-Path $folder "$Label-$stamp.json"
    [System.IO.File]::Copy($source, $destination, $true)
    return $destination
}

function Add-ADLabMockAuditRecord {
    param([string]$StoreRoot, $Record)
    $path = Join-Path $StoreRoot 'audit.jsonl'
    $safe = @{}
    foreach ($key in @($Record.Keys)) {
        if ([string]$key -match '(?i)password|secret|token') { continue }
        $safe[$key] = $Record[$key]
    }
    $line = (ConvertTo-ADLabCanonicalJson $safe) + "`n"
    $encoding = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::AppendAllText($path, $line, $encoding)
}

function Initialize-ADLabMockStore {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$StoreRoot,
        [Parameter(Mandatory = $true)][string]$ConfigRoot
    )

    Assert-ADLabStoreRoot $StoreRoot
    $statePath = Join-Path $StoreRoot 'state.json'
    if (Test-Path -LiteralPath $statePath) {
        return [pscustomobject]@{ Action = 'unchanged'; StoreRoot = (Resolve-Path -LiteralPath $StoreRoot).Path }
    }
    $desired = Join-Path $StoreRoot 'desired'
    if (Test-Path -LiteralPath (Join-Path $desired 'domain.json')) {
        throw 'ADLAB_STORE_EXISTS: desired state exists without a simulated directory. Refusing to overwrite it.'
    }
    New-Item -ItemType Directory -Path $desired -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $StoreRoot 'backups') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $StoreRoot 'plans') -Force | Out-Null
    foreach ($name in @('domain.json', 'organizational-units.json', 'groups.json', 'users.json', 'policies.json')) {
        Copy-Item -LiteralPath (Join-Path $ConfigRoot $name) -Destination (Join-Path $desired $name)
    }
    $computers = Join-Path $desired 'computers.json'
    if (Test-Path -LiteralPath (Join-Path $ConfigRoot 'computers.json')) {
        Copy-Item -LiteralPath (Join-Path $ConfigRoot 'computers.json') -Destination $computers
    }
    else {
        Write-ADLabAtomicText -Path $computers -Content "{`n  `"computers`": []`n}`n"
    }
    Write-ADLabAtomicText -Path (Join-Path $desired 'retirements.json') -Content "{`n  `"retirements`": []`n}`n"
    $state = New-ADLabEmptyDirectoryState
    Write-ADLabMockStateFile -Path $statePath -State $state
    if (-not (Test-Path -LiteralPath (Join-Path $StoreRoot 'audit.jsonl'))) {
        Write-ADLabAtomicText -Path (Join-Path $StoreRoot 'audit.jsonl') -Content ''
    }
    Add-ADLabMockAuditRecord -StoreRoot $StoreRoot -Record @{
        timestampUtc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        operationId  = 'op-init'
        planId       = $null
        objectType   = 'directory'
        objectId     = 'directory:mock'
        action       = 'initialize'
        before       = $null
        after        = @{ simulated = $true }
        result       = 'succeeded'
        error        = $null
    }
    return [pscustomobject]@{ Action = 'initialized'; StoreRoot = ([System.IO.Path]::GetFullPath($StoreRoot)) }
}

function Get-ADLabMockState {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$StoreRoot,
        [int]$LockTimeoutMilliseconds = 5000
    )
    Assert-ADLabStoreRoot $StoreRoot
    $statePath = Join-Path $StoreRoot 'state.json'
    if (-not (Test-Path -LiteralPath $statePath)) {
        throw "ADLAB_STATE_MISSING: simulated directory state was not found at $statePath."
    }
    return (Invoke-ADLabMockLocked -StoreRoot $StoreRoot -TimeoutMilliseconds $LockTimeoutMilliseconds -Action {
        Read-ADLabMockStateFile -Path $statePath
    })
}

function Save-ADLabReconciliationPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$StoreRoot,
        [Parameter(Mandatory = $true)]$Plan
    )
    Assert-ADLabStoreRoot $StoreRoot
    $folder = Join-Path $StoreRoot 'plans'
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $json = (ConvertTo-ADLabCanonicalJson $Plan) + "`n"
    $named = Join-Path $folder ([string]$Plan.id + '.json')
    $latest = Join-Path $folder 'latest.json'
    Write-ADLabAtomicText -Path $named -Content $json
    Write-ADLabAtomicText -Path $latest -Content $json
    return $latest
}

function Get-ADLabSavedReconciliationPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$StoreRoot,
        [string]$PlanPath
    )
    if ([string]::IsNullOrWhiteSpace($PlanPath)) {
        $PlanPath = Join-Path $StoreRoot 'plans/latest.json'
    }
    if (-not (Test-Path -LiteralPath $PlanPath)) {
        throw "ADLAB_NOT_FOUND: reconciliation plan was not found at $PlanPath."
    }
    return (ConvertTo-ADLabHashtable (ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($PlanPath))))
}

function Get-ADLabMockBucket {
    param([string]$ObjectType)
    switch ($ObjectType) {
        'organizationalUnit' { return 'organizationalUnits' }
        'user' { return 'users' }
        'group' { return 'groups' }
        'computer' { return 'computers' }
        'policy' { return 'policies' }
        default { throw "ADLAB_INVALID_REFERENCE: unsupported object type '$ObjectType'." }
    }
}

function Set-ADLabMembershipEdge {
    param($State, $Edge, [bool]$Add)
    $subjectId = [string]$Edge.subjectId
    $containerId = [string]$Edge.containerId
    if ([string]$Edge.subjectType -eq 'user') {
        $user = $State.objects.users[$subjectId]
        $ids = New-Object System.Collections.Generic.List[string]
        foreach ($id in @(ConvertTo-ADLabArray $user.groupIds)) {
            if (-not $Add -and [string]$id -eq $containerId) { continue }
            $ids.Add([string]$id)
        }
        if ($Add -and -not $ids.Contains($containerId)) { $ids.Add($containerId) }
        $user.groupIds = @($ids | Sort-Object -Unique)
        return
    }
    $group = $State.objects.groups[$containerId]
    $ids = New-Object System.Collections.Generic.List[string]
    foreach ($id in @(ConvertTo-ADLabArray $group.memberIds)) {
        if (-not $Add -and [string]$id -eq $subjectId) { continue }
        $ids.Add([string]$id)
    }
    if ($Add -and -not $ids.Contains($subjectId)) { $ids.Add($subjectId) }
    $group.memberIds = @($ids | Sort-Object -Unique)
}

function Invoke-ADLabMockOperation {
    param($State, $Operation)
    $action = [string]$Operation.action
    if ($action -eq 'set-domain' -or $action -eq 'update-domain') {
        $State.domain = Copy-ADLabData $Operation.after
        return
    }
    if ($action -eq 'add-membership') {
        Set-ADLabMembershipEdge -State $State -Edge $Operation.edge -Add $true
        return
    }
    if ($action -eq 'remove-membership') {
        Set-ADLabMembershipEdge -State $State -Edge $Operation.edge -Add $false
        return
    }
    if ($action -eq 'update-link') {
        $policyId = ([string]$Operation.objectId).Split('|')[0]
        $State.objects.policies[$policyId].link = Copy-ADLabData $Operation.after
        return
    }
    $bucket = Get-ADLabMockBucket ([string]$Operation.objectType)
    if ($action.StartsWith('create-')) {
        $State.objects[$bucket][[string]$Operation.objectId] = Copy-ADLabData $Operation.after
        return
    }
    if ($action.StartsWith('delete-')) {
        $State.objects[$bucket].Remove([string]$Operation.objectId)
        return
    }
    $target = $State.objects[$bucket][[string]$Operation.objectId]
    foreach ($key in @($Operation.after.Keys)) {
        $target[$key] = Copy-ADLabData $Operation.after[$key]
    }
}

function Invoke-ADLabMockApply {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$StoreRoot,
        [Parameter(Mandatory = $true)]$Plan,
        [switch]$AllowDestructive,
        [int]$LockTimeoutMilliseconds = 5000
    )

    Assert-ADLabStoreRoot $StoreRoot
    $normalized = Copy-ADLabData $Plan
    return (Invoke-ADLabMockLocked -StoreRoot $StoreRoot -TimeoutMilliseconds $LockTimeoutMilliseconds -Action {
        $statePath = Join-Path $StoreRoot 'state.json'
        $state = Read-ADLabMockStateFile -Path $statePath
        $model = Get-ADLabDesiredModel -ConfigRoot (Join-Path $StoreRoot 'desired')
        $desiredFingerprint = Get-ADLabDesiredFingerprint $model
        $currentFingerprint = Get-ADLabStateFingerprint $state
        if ($desiredFingerprint -ne [string]$normalized.desiredFingerprint -or $currentFingerprint -ne [string]$normalized.currentFingerprint) {
            throw 'ADLAB_STALE_PLAN: the desired state or the simulated directory changed after this plan was created.'
        }
        $destructive = @($normalized.operations | Where-Object { [bool]$_.destructive })
        if ($destructive.Count -gt 0 -and -not $AllowDestructive) {
            throw 'ADLAB_CONFIRMATION_REQUIRED: this plan contains destructive operations. Re-run with confirmation ad-apply-destructive.'
        }
        if ($destructive.Count -gt 0) {
            Backup-ADLabMockStateFile -StoreRoot $StoreRoot -Label 'before-destructive'
        }
        try {
            foreach ($operation in @($normalized.operations)) {
                Invoke-ADLabMockOperation -State $state -Operation $operation
            }
            Write-ADLabMockStateFile -Path $statePath -State $state
            foreach ($operation in @($normalized.operations)) {
                Add-ADLabMockAuditRecord -StoreRoot $StoreRoot -Record @{
                    timestampUtc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                    operationId  = [string]$operation.id
                    planId       = [string]$normalized.id
                    objectType   = [string]$operation.objectType
                    objectId     = [string]$operation.objectId
                    action       = [string]$operation.action
                    before       = $operation.before
                    after        = $operation.after
                    result       = 'succeeded'
                    error        = $null
                }
            }
            Backup-ADLabMockStateFile -StoreRoot $StoreRoot -Label 'state'
        }
        catch {
            Add-ADLabMockAuditRecord -StoreRoot $StoreRoot -Record @{
                timestampUtc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
                operationId  = 'op-failed'
                planId       = [string]$normalized.id
                objectType   = 'directory'
                objectId     = 'directory:mock'
                action       = 'apply'
                before       = $null
                after        = $null
                result       = 'failed'
                error        = $_.Exception.Message
            }
            throw
        }
        return (Read-ADLabMockStateFile -Path $statePath)
    })
}

function Get-ADLabMockAudit {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$StoreRoot,
        [int]$Limit = 20
    )
    Assert-ADLabStoreRoot $StoreRoot
    $path = Join-Path $StoreRoot 'audit.jsonl'
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    $lines = @(Get-Content -LiteralPath $path | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($lines.Count -eq 0) { return @() }
    $selected = $lines
    if ($Limit -gt 0 -and $lines.Count -gt $Limit) {
        $selected = $lines[($lines.Count - $Limit)..($lines.Count - 1)]
    }
    $records = New-Object System.Collections.Generic.List[object]
    foreach ($line in @($selected)) {
        $records.Add((ConvertTo-ADLabHashtable (ConvertFrom-Json -InputObject $line)))
    }
    return @($records.ToArray())
}

function Set-ADLabMockDrift {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$StoreRoot,
        [Parameter(Mandatory = $true)][string]$ObjectId,
        [Parameter(Mandatory = $true)][string]$Attribute,
        [Parameter(Mandatory = $true)]$Value,
        [switch]$ConfirmTestDrift,
        [int]$LockTimeoutMilliseconds = 5000
    )
    if (-not $ConfirmTestDrift) {
        throw 'ADLAB_CONFIRMATION_REQUIRED: drift injection is a test-only operation and requires -ConfirmTestDrift.'
    }
    if ($Attribute -match '(?i)password|secret|token|domainJoined|integrity|^id$|samAccountName') {
        throw "ADLAB_INVALID_REFERENCE: attribute '$Attribute' cannot be changed by the test drift hook."
    }
    $allowed = @('description', 'enabled', 'organizationalUnit', 'department')
    if ($allowed -notcontains $Attribute) {
        throw "ADLAB_INVALID_REFERENCE: attribute '$Attribute' is not available to the test drift hook."
    }
    Assert-ADLabStoreRoot $StoreRoot
    Invoke-ADLabMockLocked -StoreRoot $StoreRoot -TimeoutMilliseconds $LockTimeoutMilliseconds -Action {
        $path = Join-Path $StoreRoot 'state.json'
        $state = Read-ADLabMockStateFile -Path $path
        $target = $null
        foreach ($bucket in @('users', 'groups', 'computers', 'policies', 'organizationalUnits')) {
            if ($state.objects[$bucket].ContainsKey($ObjectId)) { $target = $state.objects[$bucket][$ObjectId] }
        }
        if ($null -eq $target) { throw "ADLAB_NOT_FOUND: '$ObjectId' is not in the simulated directory." }
        $target[$Attribute] = $Value
        Write-ADLabMockStateFile -Path $path -State $state
    }}

function Add-ADLabMockUnmanagedObject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$StoreRoot,
        [Parameter(Mandatory = $true)]$Object,
        [switch]$ConfirmTestDrift,
        [int]$LockTimeoutMilliseconds = 5000
    )
    if (-not $ConfirmTestDrift) {
        throw 'ADLAB_CONFIRMATION_REQUIRED: unmanaged injection is a test-only operation and requires -ConfirmTestDrift.'
    }
    Assert-ADLabStoreRoot $StoreRoot
    Invoke-ADLabMockLocked -StoreRoot $StoreRoot -TimeoutMilliseconds $LockTimeoutMilliseconds -Action {
        $path = Join-Path $StoreRoot 'state.json'
        $state = Read-ADLabMockStateFile -Path $path
        $copy = Copy-ADLabData $Object
        $bucket = Get-ADLabMockBucket ([string]$copy.objectType)
        $state.objects[$bucket][[string]$copy.id] = $copy
        Write-ADLabMockStateFile -Path $path -State $state
    }}

function Reset-ADLabMockStore {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$StoreRoot,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Confirm
    )
    Assert-ADLabConfirmation -Provided $Confirm -Expected 'ad-reset'
    Assert-ADLabStoreRoot $StoreRoot
    Invoke-ADLabMockLocked -StoreRoot $StoreRoot -Action {
        $statePath = Join-Path $StoreRoot 'state.json'
        if (Test-Path -LiteralPath $statePath) {
            try { Read-ADLabMockStateFile -Path $statePath | Out-Null } catch { }
            Backup-ADLabMockStateFile -StoreRoot $StoreRoot -Label 'before-reset'
        }
        $empty = New-ADLabEmptyDirectoryState
        Write-ADLabMockStateFile -Path $statePath -State $empty
        Add-ADLabMockAuditRecord -StoreRoot $StoreRoot -Record @{
            timestampUtc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
            operationId  = 'op-reset'
            planId       = $null
            objectType   = 'directory'
            objectId     = 'directory:mock'
            action       = 'reset'
            before       = $null
            after        = @{ simulated = $true; objects = 'cleared' }
            result       = 'succeeded'
            error        = $null
        }
    }}

function Restore-ADLabMockState {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$StoreRoot,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Confirm,
        [string]$BackupPath
    )
    Assert-ADLabConfirmation -Provided $Confirm -Expected 'ad-recover'
    Assert-ADLabStoreRoot $StoreRoot
    if ([string]::IsNullOrWhiteSpace($BackupPath)) {
        $candidates = @(Get-ChildItem -LiteralPath (Join-Path $StoreRoot 'backups') -Filter 'state-*.json' -ErrorAction SilentlyContinue | Sort-Object Name)
        if ($candidates.Count -eq 0) { throw 'ADLAB_NOT_FOUND: no intact simulated-directory backup was found.' }
        $BackupPath = $candidates[$candidates.Count - 1].FullName
    }
    $restored = Read-ADLabMockStateFile -Path $BackupPath
    $current = Join-Path $StoreRoot 'state.json'
    if (Test-Path -LiteralPath $current) {
        $folder = Join-Path $StoreRoot 'backups'
        $stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')
        [System.IO.File]::Copy($current, (Join-Path $folder "corrupt-$stamp.json"), $true)
    }
    Write-ADLabAtomicText -Path $current -Content (([System.IO.File]::ReadAllText($BackupPath)))
    return $restored
}

function Get-ADLabMockMembers {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$State,
        [Parameter(Mandatory = $true)][string]$GroupId
    )
    $key = $GroupId.ToLowerInvariant()
    if (-not $key.StartsWith('group:')) { $key = 'group:' + $key }
    if (-not $State.objects.groups.ContainsKey($key)) {
        throw "ADLAB_NOT_FOUND: group '$GroupId' is not in the simulated directory."
    }
    $directUsers = New-Object System.Collections.Generic.List[string]
    foreach ($user in @($State.objects.users.Values)) {
        foreach ($membership in @(ConvertTo-ADLabArray $user.groupIds)) {
            if ([string]$membership -eq $key) { $directUsers.Add([string]$user.id) }
        }
    }
    $directGroups = New-Object System.Collections.Generic.List[string]
    foreach ($member in @(ConvertTo-ADLabArray $State.objects.groups[$key].memberIds)) {
        $directGroups.Add([string]$member)
    }
    $seen = @{}
    $transitiveUsers = New-Object System.Collections.Generic.List[string]
    $transitiveGroups = New-Object System.Collections.Generic.List[string]
    $pending = New-Object System.Collections.Generic.Queue[string]
    $pending.Enqueue($key)
    $seen[$key] = $true
    while ($pending.Count -gt 0) {
        $current = $pending.Dequeue()
        foreach ($user in @($State.objects.users.Values)) {
            foreach ($membership in @(ConvertTo-ADLabArray $user.groupIds)) {
                if ([string]$membership -eq $current -and -not $transitiveUsers.Contains([string]$user.id)) {
                    $transitiveUsers.Add([string]$user.id)
                }
            }
        }
        if ($State.objects.groups.ContainsKey($current)) {
            foreach ($member in @(ConvertTo-ADLabArray $State.objects.groups[$current].memberIds)) {
                $memberId = [string]$member
                if (-not $transitiveGroups.Contains($memberId)) { $transitiveGroups.Add($memberId) }
                if (-not $seen.ContainsKey($memberId)) { $seen[$memberId] = $true; $pending.Enqueue($memberId) }
            }
        }
    }
    return [pscustomobject]@{
        groupId           = $key
        directUsers       = @($directUsers.ToArray() | Sort-Object)
        directGroups      = @($directGroups.ToArray() | Sort-Object)
        transitiveUsers   = @($transitiveUsers.ToArray() | Sort-Object)
        transitiveGroups  = @($transitiveGroups.ToArray() | Sort-Object)
    }
}

function Initialize-ADLabDemoStore {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$RepositoryRoot,
        [string]$StoreRoot
    )
    if ([string]::IsNullOrWhiteSpace($StoreRoot)) {
        $StoreRoot = Join-Path $RepositoryRoot 'var/adlab-demo'
    }
    $store = [System.IO.Path]::GetFullPath($StoreRoot)
    if (Test-Path -LiteralPath (Join-Path $store 'state.json')) {
        return [pscustomobject]@{ Action = 'unchanged'; StoreRoot = $store }
    }
    $config = Join-Path $RepositoryRoot 'config'
    Initialize-ADLabMockStore -StoreRoot $store -ConfigRoot $config | Out-Null
    Merge-ADLabDemoProfile -ConfigRoot (Join-Path $store 'desired') -ProfileRoot (Join-Path $config 'profiles/demo') | Out-Null
    $state = Get-ADLabMockState -StoreRoot $store
    $plan = New-ADLabReconciliationPlan -ConfigRoot (Join-Path $store 'desired') -CurrentState $state
    $plan['profile'] = 'demo'
    Save-ADLabReconciliationPlan -StoreRoot $store -Plan $plan | Out-Null
    Invoke-ADLabMockApply -StoreRoot $store -Plan $plan | Out-Null
    return [pscustomobject]@{ Action = 'initialized'; StoreRoot = $store }
}
