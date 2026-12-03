$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'agents/_common.ps1')
$tempParent = [System.IO.Path]::GetTempPath()
if (-not (Test-Path -LiteralPath $tempParent -PathType Container)) { throw 'Temporary parent missing' }
$sandbox = Join-Path $tempParent ('imp-adapter-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $sandbox | Out-Null
$checks = 0
try {
    $sentinel = Join-Path $sandbox 'unrelated.txt'
    [System.IO.File]::WriteAllText($sentinel, 'preserve unrelated project content')
    $before = (Get-FileHash -LiteralPath $sentinel).Hash
    $coreDir = Join-Path $root 'core'
    $agentsDir = Join-Path $root 'agents'
    $adapter = Join-Path $agentsDir 'devin.ps1'
    & pwsh -NoProfile -File $adapter -CoreDir $coreDir -AgentsDir $agentsDir -Action deploy -DryRun -TargetDir $sandbox
    if ($LASTEXITCODE -ne 0) { throw 'Adapter dry-run failed' }
    if (Test-Path -LiteralPath (Join-Path $sandbox '.devin')) { throw 'Dry-run wrote files' }
    $checks++
    & pwsh -NoProfile -File $adapter -CoreDir $coreDir -AgentsDir $agentsDir -Action deploy -TargetDir $sandbox
    if ($LASTEXITCODE -ne 0) { throw 'Adapter generation failed' }
    $entry = Parse-CoreFile (Join-Path $sandbox '.devin/skills/imp/SKILL.md')
    if ($entry.Body.TrimEnd() -ne (Get-CoreGlobalRules $coreDir)) { throw 'Entry rules differ from core' }
    $checks++
    foreach ($skill in @(Get-CoreSkills $coreDir)) {
        $path = Join-Path $sandbox ".devin/skills/$($skill.Name)/SKILL.md"
        $generated = Parse-CoreFile $path
        if ($generated.Body.TrimEnd() -ne $skill.Body.TrimEnd()) { throw "Body mismatch: $($skill.Name)" }
        if ($generated.Frontmatter.name -ne $skill.Name) { throw "Name mismatch: $($skill.Name)" }
        if ($generated.Frontmatter.description -ne $skill.Frontmatter.description) { throw "Description mismatch: $($skill.Name)" }
        $checks++
    }
    if ((Get-FileHash -LiteralPath $sentinel).Hash -ne $before) { throw 'Unrelated content changed' }
    $checks++
    Write-Output "PASS: $checks adapter checks. Isolated generated content only; global installation and live agent loading are not tested."
} finally {
    Remove-Item -LiteralPath $sandbox -Recurse -Force
}
