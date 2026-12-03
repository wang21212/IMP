$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$repo = Split-Path -Parent $PSScriptRoot
$updater = Join-Path $PSScriptRoot 'sync-installed.ps1'
if (-not (Test-Path -LiteralPath $updater -PathType Leaf)) { throw 'RED: sync-installed.ps1 does not exist' }
. (Join-Path $repo 'agents/_common.ps1')
$tempParent = [IO.Path]::GetTempPath()
if (-not (Test-Path -LiteralPath $tempParent -PathType Container)) { throw 'Temporary parent missing' }
$sandbox = Join-Path $tempParent ('imp-sync-test-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $sandbox
$checks = 0
$skips = [Collections.Generic.List[string]]::new()
function Assert-Test([bool]$Condition, [string]$Label) {
    if (-not $Condition) {
        if (Get-Variable -Name lastPlan -Scope Script -ErrorAction SilentlyContinue) { Write-Output ($script:lastPlan | ConvertTo-Json -Depth 7 -Compress) }
        throw "FAIL: $Label"
    }
    $script:checks++
}
function Put([string]$Path, [string]$Text, [bool]$Bom = $false) {
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) { $null = New-Item -ItemType Directory -Path $parent }
    [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($Bom))
}
function Hash([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Invoke-Sync([hashtable]$Parameters) {
    $json = ConvertTo-Json -InputObject $Parameters -Compress
    $payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
    $scriptPath = $updater.Replace("'", "''")
    $command = "`$p = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$payload')) | ConvertFrom-Json -AsHashtable; & '$scriptPath' @p"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    $output = & pwsh -NoLogo -NoProfile -NonInteractive -EncodedCommand $encoded
    $code = $LASTEXITCODE
    try { $plan = ($output -join "`n") | ConvertFrom-Json } catch { throw 'Updater did not return JSON' }
    $script:lastPlan = $plan
    return @{ Code = $code; Plan = $plan }
}
function Historical-Entry {
    $path = 'core/global-rules.md'
    $current = [IO.File]::ReadAllText((Join-Path $repo $path)).Replace("`r`n", "`n").TrimEnd()
    $commits = @(& git -C $repo log --format=%H HEAD -- $path)
    if ($LASTEXITCODE -ne 0) { throw 'Fixture git log failed' }
    foreach ($commit in $commits) {
        $raw = (@(& git -C $repo show "${commit}:$path") -join "`n").TrimEnd()
        if ($LASTEXITCODE -ne 0) { throw 'Fixture git show failed' }
        if ($raw -cne $current) { return $raw }
    }
    return $null
}
try {
    $backup = Join-Path $sandbox 'backups'
    $entry = Join-Path $sandbox 'rules.md'
    $other = Join-Path $sandbox 'unrelated.md'
    $null = New-Item -ItemType Directory -Path $backup
    $oldEntry = Historical-Entry
    if ($null -eq $oldEntry) { $skips.Add('No historical entry fixture; entry-update cases skipped') }
    Put $other 'unrelated file'
    $otherHash = Hash $other
    if ($null -ne $oldEntry) {
        Put $entry $oldEntry $true
        $before = @{ $entry = (Hash $entry) }
        $parameters = @{ EntryPaths = @($entry) }
        $result = Invoke-Sync $parameters
        Assert-Test ($result.Code -eq 0 -and $result.Plan.counts.update -eq 1) 'dry-run plans entry update'
        Assert-Test ((Hash $entry) -eq $before[$entry] -and (Hash $other) -eq $otherHash) 'dry-run unchanged bytes'
        Assert-Test (@(Get-ChildItem -LiteralPath $backup -Force).Count -eq 0) 'dry-run no backups'
        $result = Invoke-Sync (@{ Apply = $true } + $parameters)
        Assert-Test ($result.Code -ne 0) 'apply needs explicit backup root'
        $result = Invoke-Sync (@{ Apply = $true; BackupRoot = (Join-Path $sandbox 'missing-backup') } + $parameters)
        Assert-Test ($result.Code -ne 0 -and -not (Test-Path -LiteralPath (Join-Path $sandbox 'missing-backup'))) 'backup root must exist'
        foreach ($unowned in @(("custom prefix`n" + $oldEntry), ($oldEntry + "`ncustom suffix"), '', '# unrelated rules')) {
            Put $entry $unowned
            $unownedHash = Hash $entry
            $result = Invoke-Sync (@{ Apply = $true; BackupRoot = $backup } + $parameters)
            Assert-Test ($result.Code -ne 0 -and $result.Plan.issues.Count -gt 0) 'unowned or mixed entry blocked'
            Assert-Test ((Hash $entry) -eq $unownedHash) 'validation failure leaves entry bytes'
            Assert-Test (@(Get-ChildItem -LiteralPath $backup -Force).Count -eq 0) 'validation failure creates no backups'
        }
        Put $entry $oldEntry $true
        $result = Invoke-Sync (@{ Apply = $true; BackupRoot = $backup } + $parameters)
        Assert-Test ($result.Code -eq 0 -and $result.Plan.counts.applied -eq 1) 'historical apply succeeds'
        Assert-Test ($null -ne $result.Plan.backupDirectory -and (Test-Path -LiteralPath $result.Plan.backupDirectory)) 'new backup directory reported'
        $manifest = [IO.File]::ReadAllText((Join-Path $result.Plan.backupDirectory 'manifest.json')) | ConvertFrom-Json
        Assert-Test ($manifest.files.Count -eq 1) 'manifest contains changed target'
        Assert-Test ($manifest.files[0].beforeHash -eq $before[$entry] -and (Hash $manifest.files[0].backupPath) -eq $manifest.files[0].beforeHash) 'backup byte hash matches original'
        Assert-Test ((Hash $entry) -eq $manifest.files[0].afterHash -and $manifest.files[0].source -like 'core/*') 'manifest generated hash and source'
        Assert-Test ([IO.File]::ReadAllText($entry).Replace("`r`n", "`n").TrimEnd() -ceq (Get-CoreGlobalRules (Join-Path $repo 'core')).Replace("`r`n", "`n")) 'entry becomes complete current core rules'
        $afterHash = Hash $entry
        $result = Invoke-Sync (@{ Apply = $true; BackupRoot = $backup } + $parameters)
        Assert-Test ($result.Code -eq 0 -and $result.Plan.counts.update -eq 0 -and $result.Plan.counts.unchanged -eq 1 -and $null -eq $result.Plan.backupDirectory) 'idempotent apply needs no new backup'
        Assert-Test ((Hash $entry) -eq $afterHash -and @(Get-ChildItem -LiteralPath $backup -Directory).Count -eq 1) 'idempotent bytes and backup count'
    }
    $missingEntry = Join-Path $sandbox 'missing-entry.md'
    $result = Invoke-Sync @{ EntryPaths = @($missingEntry); Apply = $true; BackupRoot = $backup }
    Assert-Test ($result.Code -ne 0 -and -not (Test-Path -LiteralPath $missingEntry)) 'missing entry refused, never created'
    $result = Invoke-Sync @{ EntryPaths = @($entry, $entry) }
    Assert-Test ($result.Code -ne 0) 'duplicate entry targets blocked'
    $skillRoot = Join-Path $sandbox 'skills'
    $null = New-Item -ItemType Directory -Path $skillRoot
    $result = Invoke-Sync @{ SkillRoots = @($skillRoot); EntryPaths = @() }
    Assert-Test ($result.Code -eq 0 -and $result.Plan.counts.missing -eq 1 -and $result.Plan.counts.update -eq 0) 'optional imp-experience target detected as missing'
    $linkedEntry = Join-Path $sandbox 'linked-entry.md'
    $linkCreated = $false
    try { $null = New-Item -ItemType SymbolicLink -Path $linkedEntry -Target $entry; $linkCreated = $true } catch { $skips.Add('File symlink creation unavailable') }
    if ($linkCreated) {
        $result = Invoke-Sync @{ EntryPaths = @($linkedEntry) }
        Assert-Test ($result.Code -ne 0) 'symlink target rejected'
    }
    $hardEntry = Join-Path $sandbox 'hardlinked-entry.md'
    $linkCreated = $false
    try { $null = New-Item -ItemType HardLink -Path $hardEntry -Target $entry; $linkCreated = $true } catch { $skips.Add('Hardlink creation unavailable') }
    if ($linkCreated) {
        $result = Invoke-Sync @{ EntryPaths = @($hardEntry) }
        Assert-Test ($result.Code -ne 0 -and 'LinkedPathRequiresReview' -in $result.Plan.issues.code) 'hardlinked target rejected'
    }
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($updater, [ref]$tokens, [ref]$errors)
    Assert-Test ($errors.Count -eq 0) 'updater parses'
    $hashCheck = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Assert-StreamHash' }, $true)
    Assert-Test ($null -ne $hashCheck) 'stream hash recheck helper exists'
    . ([scriptblock]::Create($hashCheck.Extent.Text))
    $stream = [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes('concurrently changed bytes'), $true)
    try {
        $rejected = $false
        try { Assert-StreamHash $stream ('0' * 64) } catch { $rejected = $true }
        Assert-Test ($rejected -and [Text.Encoding]::UTF8.GetString($stream.ToArray()) -ceq 'concurrently changed bytes') 'hash recheck refuses changed stream without truncation'
    } finally { $stream.Dispose() }
    Write-Output (ConvertTo-Json -Compress @{ status = 'PASS'; checks = $checks; skips = @($skips); scope = 'Isolated fixtures only; no real global configuration accessed' })
} finally {
    Remove-Item -LiteralPath $sandbox -Recurse -Force
}
