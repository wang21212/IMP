[CmdletBinding()]
param(
    [string[]]$SkillRoots = @(),
    [string[]]$EntryPaths = @(),
    [switch]$Apply,
    [string]$BackupRoot
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$repo = Split-Path -Parent $PSScriptRoot
$utf8 = [Text.UTF8Encoding]::new($false, $true)
$names = @('imp-experience')
$issues = [Collections.Generic.List[object]]::new()
$targets = [Collections.Generic.List[object]]::new()
$sources = @{}
$seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$rootsSeen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$handles = [Collections.Generic.List[object]]::new()
$backupDirectory = $null
$manifestPath = $null
$phase = 'validation'
$currentPath = $null

function Get-CheckedPath([string]$Path, [string]$Kind, [switch]$AllowMissing) {
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'EmptyPath' }
    $full = [IO.Path]::GetFullPath($Path, (Get-Location).ProviderPath)
    if ($IsWindows -and ($full -match '^\\\\[?.]\\' -or $full.Substring(2).Contains(':') -or $full -match '[. ](?:[\\/]|$)')) { throw 'UnsupportedPathSpelling' }
    $full = [IO.Path]::TrimEndingDirectorySeparator($full)
    $cursor = $full
    $exists = $false
    while ($cursor) {
        $item = $null
        try { $item = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop }
        catch [Management.Automation.ItemNotFoundException] {
            if (-not $AllowMissing) { throw 'MissingPath' }
        }
        if ($null -ne $item) {
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'ReparsePointRequiresReview' }
            $linkProperty = $item.PSObject.Properties['LinkType']
            if ($null -ne $linkProperty -and $linkProperty.Value) { throw 'LinkedPathRequiresReview' }
            if ($cursor -ceq $full) {
                $exists = $true
                if ($Kind -eq 'File' -and $item.PSIsContainer) { throw 'ExpectedFile' }
                if ($Kind -eq 'Directory' -and -not $item.PSIsContainer) { throw 'ExpectedDirectory' }
            } elseif (-not $item.PSIsContainer) { throw 'AncestorIsNotDirectory' }
        }
        $parent = [IO.Directory]::GetParent($cursor)
        $cursor = if ($null -eq $parent) { $null } else { $parent.FullName }
    }
    if (-not $exists -and -not $AllowMissing) { throw 'MissingPath' }
    return @{ Path = $full; Exists = $exists }
}

function Get-ByteHash([byte[]]$Bytes) {
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}

function Assert-StreamHash([IO.Stream]$Stream, [string]$ExpectedHash) {
    $Stream.Position = 0
    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Stream)).ToLowerInvariant()
    $Stream.Position = 0
    if ($hash -cne $ExpectedHash) { throw 'TargetChangedSinceValidation' }
}

function Decode-Text([byte[]]$Bytes) {
    $text = $utf8.GetString($Bytes)
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    if ($text.Contains([char]0)) { throw 'UnsupportedTextEncoding' }
    return $text
}

function Normalize-Body([string]$Text) {
    return $Text.Replace("`r`n", "`n").Trim([char[]]"`n")
}

function Entry-Key([string]$Text) {
    return (Normalize-Body $Text).Replace('dsh/migrate-memory.ps1', 'scripts/migrate-memory.ps1')
}

function Parse-Skill([string]$Text) {
    $normalized = $Text.Replace("`r`n", "`n")
    if ($normalized.Contains("`r")) { throw 'UnsupportedLineEndings' }
    $match = [regex]::Match($normalized, '\A---\n(?<header>.*?)\n---(?<gap>\n+)(?<body>.*)\z', 'Singleline')
    if (-not $match.Success) { throw 'UnsupportedFrontmatter' }
    $values = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    $tokens = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    $keys = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $lines = @($match.Groups['header'].Value -split "`n")
    foreach ($line in $lines) {
        $field = [regex]::Match($line, '\A(?<key>[A-Za-z][A-Za-z0-9_-]*): +(?<value>\S(?:.*\S)?)\z')
        if (-not $field.Success) { throw 'UnsupportedFrontmatter' }
        $key = $field.Groups['key'].Value
        $token = $field.Groups['value'].Value
        if (-not $keys.Add($key)) { throw 'DuplicateFrontmatterKey' }
        if ($token -match "^'(?:[^']|'')*'$") {
            $value = $token.Substring(1, $token.Length - 2).Replace("''", "'")
        } elseif ($token -match '^"[^"\\]*"$') {
            $value = $token.Substring(1, $token.Length - 2)
        } else {
            if ($token -match '^[!&*{}\[\],#|>@`"''%?\-:]' -or $token -match ':\s|\s#|[\x00-\x1f]') { throw 'UnsupportedFrontmatterScalar' }
            $value = $token
        }
        $values.Add($key, $value)
        $tokens.Add($key, $token)
    }
    if (-not $values.ContainsKey('name') -or -not $values.ContainsKey('description')) { throw 'MissingSkillIdentity' }
    return @{ Values = $values; Tokens = $tokens; Lines = $lines; Gap = $match.Groups['gap'].Value; Body = (Normalize-Body $match.Groups['body'].Value) }
}

function Invoke-LocalGit([string[]]$Arguments) {
    $start = [Diagnostics.ProcessStartInfo]::new('git')
    $start.UseShellExecute = $false
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = $utf8
    $start.StandardErrorEncoding = $utf8
    foreach ($argument in @('--no-pager', '-C', $repo, '-c', 'core.fsmonitor=false') + $Arguments) { $start.ArgumentList.Add($argument) }
    foreach ($variable in @('GIT_DIR', 'GIT_WORK_TREE', 'GIT_COMMON_DIR', 'GIT_OBJECT_DIRECTORY', 'GIT_ALTERNATE_OBJECT_DIRECTORIES')) { $null = $start.Environment.Remove($variable) }
    $start.Environment['GIT_NO_LAZY_FETCH'] = '1'
    $start.Environment['GIT_TERMINAL_PROMPT'] = '0'
    $start.Environment['GIT_OPTIONAL_LOCKS'] = '0'
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $start
    try {
        $null = $process.Start()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        $text = $stdout.GetAwaiter().GetResult()
        $null = $stderr.GetAwaiter().GetResult()
        if ($process.ExitCode -ne 0) { throw 'LocalGitHistoryUnavailable' }
        return $text
    } finally { $process.Dispose() }
}

function Get-Source([string]$Name) {
    if ($sources.ContainsKey($Name)) { return $sources[$Name] }
    if ($Name -cne 'global-rules' -and $Name -cnotin $names) { throw 'SourceOutsideAllowlist' }
    $relative = "core/$Name.md"
    $path = (Get-CheckedPath (Join-Path $repo $relative) 'File').Path
    $bytes = [IO.File]::ReadAllBytes($path)
    $text = Decode-Text $bytes
    $isEntry = $Name -ceq 'global-rules'
    $parsed = if ($isEntry) { $null } else { Parse-Skill $text }
    if (-not $isEntry -and $parsed.Values['name'] -cne $Name) { throw 'SourceNameMismatch' }
    if ($isEntry -and -not $text.StartsWith("# IMP 全局入口规则（核心协议）`n") -and -not $text.StartsWith("# IMP 全局入口规则（核心协议）`r`n")) { throw 'SourceEntryTitleMismatch' }
    $known = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $key = if ($isEntry) { Entry-Key $text } else { $parsed.Body }
    $null = $known.Add($key)
    $commits = (Invoke-LocalGit @('log', '--max-count=512', '--format=%H', 'HEAD', '--', $relative)) -split '\r?\n'
    foreach ($commit in $commits) {
        if (-not $commit) { continue }
        if ($commit -cnotmatch '^[0-9a-f]{40,64}$') { throw 'UnexpectedGitHistory' }
        $historical = Invoke-LocalGit @('show', '--no-ext-diff', "${commit}:$relative")
        if ($isEntry) {
            $null = $known.Add((Entry-Key $historical))
        } elseif ($historical.StartsWith('# IMP ')) {
            $null = $known.Add((Normalize-Body $historical))
        } else {
            $old = Parse-Skill $historical
            if ($old.Values['name'] -ceq $Name) { $null = $known.Add($old.Body) }
        }
    }
    $source = @{ Path = $path; Relative = $relative; Hash = (Get-ByteHash $bytes); Text = $text; Parsed = $parsed; Known = $known }
    $sources[$Name] = $source
    return $source
}

function Make-Target([string]$Path, [string]$Name, [switch]$AllowMissing) {
    $checked = Get-CheckedPath $Path 'File' -AllowMissing:$AllowMissing
    if (-not $seen.Add($checked.Path)) { throw 'DuplicateTarget' }
    $target = [ordered]@{ path = $checked.Path; source = "core/$Name.md"; action = 'missing'; beforeHash = $null; afterHash = $null; sourceHash = $null; status = 'not-written'; backupPath = $null; original = $null; replacement = $null }
    if (-not $checked.Exists) { $targets.Add($target); return }
    $bytes = [IO.File]::ReadAllBytes($checked.Path)
    $text = Decode-Text $bytes
    $source = Get-Source $Name
    $normalized = $text.Replace("`r`n", "`n")
    if ($normalized.Contains("`r")) { throw 'UnsupportedLineEndings' }
    $eol = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    if ($eol -eq "`r`n" -and $text.Replace("`r`n", '').Contains("`n")) { throw 'MixedLineEndingsRequireReview' }
    $tail = [regex]::Match($normalized, '\n*\z').Value
    if ($Name -ceq 'global-rules') {
        if (-not $normalized.StartsWith("# IMP 全局入口规则（核心协议）`n")) { throw 'EntryOwnershipRequiresReview' }
        if (-not $source.Known.Contains((Entry-Key $text))) { throw 'EntryOwnershipRequiresReview' }
        $newText = (Normalize-Body $source.Text) + $tail
        if ((Normalize-Body $text) -ceq (Normalize-Body $source.Text)) { $newText = $normalized }
    } else {
        $parsed = Parse-Skill $text
        if ($parsed.Values['name'] -cne $Name) { throw 'InstalledSkillNameMismatch' }
        if (-not $source.Known.Contains($parsed.Body)) { throw 'SkillBodyOwnershipRequiresReview' }
        $lines = foreach ($line in $parsed.Lines) {
            $key = $line.Substring(0, $line.IndexOf(':'))
            if ($key -cin @('description', 'whenToUse') -and $parsed.Values[$key] -cne $source.Parsed.Values[$key]) {
                $prefix = [regex]::Match($line, '^[^:]+: +').Value
                $prefix + $source.Parsed.Tokens[$key]
            } else { $line }
        }
        $newText = "---`n" + ($lines -join "`n") + "`n---" + $parsed.Gap + $source.Parsed.Body + $tail
        if ($parsed.Body -ceq $source.Parsed.Body -and ($lines -join "`n") -ceq ($parsed.Lines -join "`n")) { $newText = $normalized }
    }
    $newText = $newText.Replace("`n", $eol)
    $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191
    if ($bom) { $newText = [string][char]0xFEFF + $newText }
    $replacement = $utf8.GetBytes($newText)
    $target.beforeHash = Get-ByteHash $bytes
    $target.afterHash = Get-ByteHash $replacement
    $target.sourceHash = $source.Hash
    $target.action = if ($target.beforeHash -ceq $target.afterHash) { 'unchanged' } else { 'update' }
    $target.original = $bytes
    $target.replacement = $replacement
    $targets.Add($target)
}

function Add-Issue([string]$Path, [string]$Stage, $ErrorRecord) {
    $message = $ErrorRecord.Exception.Message
    $code = if ($message -cmatch '^[A-Za-z]+$') { $message } else { $ErrorRecord.Exception.GetType().Name }
    $issues.Add([ordered]@{ path = $Path; phase = $Stage; code = $code; requiresReview = $true })
}

function Write-NewBytes([string]$Path, [byte[]]$Bytes) {
    $null = Get-CheckedPath (Split-Path -Parent $Path) 'Directory'
    $stream = [IO.File]::Open($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        $stream.Write($Bytes, 0, $Bytes.Length)
        $stream.Flush($true)
    } finally { $stream.Dispose() }
    if ((Get-ByteHash ([IO.File]::ReadAllBytes($Path))) -cne (Get-ByteHash $Bytes)) { throw 'BackupVerificationFailed' }
}

try {
    if ($SkillRoots.Count -eq 0 -and $EntryPaths.Count -eq 0) { throw 'ExplicitTargetsRequired' }
    if ($Apply -and [string]::IsNullOrWhiteSpace($BackupRoot)) { throw 'ApplyRequiresExistingBackupRoot' }
    if ($BackupRoot) { $BackupRoot = (Get-CheckedPath $BackupRoot 'Directory').Path }
    foreach ($root in $SkillRoots) {
        $currentPath = $root
        try {
            $rootPath = (Get-CheckedPath $root 'Directory').Path
            if (-not $rootsSeen.Add($rootPath)) { throw 'DuplicateSkillRoot' }
            foreach ($name in $names) {
                $currentPath = Join-Path $rootPath "$name/SKILL.md"
                try { Make-Target $currentPath $name -AllowMissing } catch { Add-Issue $currentPath $phase $_ }
            }
        } catch { Add-Issue $currentPath $phase $_ }
    }
    foreach ($entry in $EntryPaths) {
        $currentPath = $entry
        try { Make-Target $entry 'global-rules' } catch { Add-Issue $entry $phase $_ }
    }
    $changes = @($targets | Where-Object { $_.action -eq 'update' })
    if ($Apply -and $issues.Count -eq 0 -and $changes.Count -gt 0) {
        $phase = 'lock-and-recheck'
        foreach ($target in $targets) {
            $currentPath = $target.path
            $checked = Get-CheckedPath $target.path 'File' -AllowMissing:($target.action -eq 'missing')
            if ($target.action -eq 'missing') {
                if ($checked.Exists) { throw 'MissingTargetAppearedSinceValidation' }
                continue
            }
            $access = if ($target.action -eq 'update') { [IO.FileAccess]::ReadWrite } else { [IO.FileAccess]::Read }
            $stream = [IO.File]::Open($target.path, [IO.FileMode]::Open, $access, [IO.FileShare]::None)
            $handles.Add(@{ Target = $target; Stream = $stream })
            $null = Get-CheckedPath $target.path 'File'
            Assert-StreamHash $stream $target.beforeHash
        }
        foreach ($source in $sources.Values) {
            $currentPath = $source.Path
            $null = Get-CheckedPath $source.Path 'File'
            if ((Get-ByteHash ([IO.File]::ReadAllBytes($source.Path))) -cne $source.Hash) { throw 'SourceChangedSinceValidation' }
        }
        $phase = 'backup'
        $currentPath = $BackupRoot
        $null = Get-CheckedPath $BackupRoot 'Directory'
        $backupDirectory = Join-Path $BackupRoot ('imp-sync-' + [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ') + '-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $backupDirectory -ErrorAction Stop
        $null = Get-CheckedPath $backupDirectory 'Directory'
        $index = 0
        foreach ($target in $changes) {
            $currentPath = $target.path
            $target.backupPath = Join-Path $backupDirectory ((++$index).ToString('D3') + '.original')
            Write-NewBytes $target.backupPath $target.original
            $target.status = 'backed-up'
        }
        $manifestPath = Join-Path $backupDirectory 'manifest.json'
        $manifest = [ordered]@{
            version = 1
            createdUtc = [DateTime]::UtcNow.ToString('o')
            files = @($changes | ForEach-Object { [ordered]@{ path = $_.path; beforeHash = $_.beforeHash; afterHash = $_.afterHash; source = $_.source; sourceHash = $_.sourceHash; backupPath = $_.backupPath } })
        }
        Write-NewBytes $manifestPath ($utf8.GetBytes(($manifest | ConvertTo-Json -Depth 6)))
        $phase = 'apply'
        foreach ($handle in $handles) {
            $target = $handle.Target
            if ($target.action -ne 'update') { continue }
            $currentPath = $target.path
            $null = Get-CheckedPath $target.path 'File'
            Assert-StreamHash $handle.Stream $target.beforeHash
            $target.status = 'write-started'
            $handle.Stream.Write($target.replacement, 0, $target.replacement.Length)
            $handle.Stream.SetLength($target.replacement.Length)
            $handle.Stream.Flush($true)
            Assert-StreamHash $handle.Stream $target.afterHash
            $target.status = 'applied'
        }
    }
} catch {
    Add-Issue $currentPath $phase $_
} finally {
    foreach ($handle in $handles) { $handle.Stream.Dispose() }
}

$plan = [ordered]@{
    mode = if ($Apply) { 'apply' } else { 'dry-run' }
    safe = $issues.Count -eq 0
    counts = [ordered]@{
        targets = $targets.Count
        update = @($targets | Where-Object { $_.action -eq 'update' }).Count
        unchanged = @($targets | Where-Object { $_.action -eq 'unchanged' }).Count
        missing = @($targets | Where-Object { $_.action -eq 'missing' }).Count
        applied = @($targets | Where-Object { $_.status -eq 'applied' }).Count
        issues = $issues.Count
    }
    backupDirectory = $backupDirectory
    manifestPath = $manifestPath
    targets = @($targets | ForEach-Object { [ordered]@{ path = $_.path; source = $_.source; sourceHash = $_.sourceHash; action = $_.action; beforeHash = $_.beforeHash; afterHash = $_.afterHash; status = $_.status; backupPath = $_.backupPath } })
    issues = @($issues)
}
$plan | ConvertTo-Json -Depth 7 -Compress
if ($issues.Count -gt 0) { exit 1 }
exit 0
