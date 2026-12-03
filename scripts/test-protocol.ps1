param([ValidateSet('All')][string]$Phase = 'All')

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$checks = 0

function Assert-Text([string]$File, [string]$Text) {
    $path = Join-Path $root $File
    $content = Get-Content -LiteralPath $path -Raw -Encoding utf8
    if (-not $content.Contains($Text)) { throw "Missing protocol contract in ${File}: $Text" }
    $script:checks++
}

Assert-Text 'core/global-rules.md' '.imp/memory/'
Assert-Text 'core/global-rules.md' 'session-state.md'
Assert-Text 'core/global-rules.md' '## 执行契约（跨任务保留）'
Assert-Text 'core/global-rules.md' '不能根据操作名称推断副作用'
Assert-Text 'core/global-rules.md' '未明确授权不得牺牲既有约束'
Assert-Text 'core/global-rules.md' '估算与实测分开'
Assert-Text 'core/global-rules.md' '不能用广义同意替代'
Assert-Text 'core/global-rules.md' '不阻止只读诊断'
Assert-Text 'core/global-rules.md' '局部成功不等于目标完成'
Assert-Text 'core/global-rules.md' '回答事实性问题同样适用'
Assert-Text 'core/global-rules.md' '## 结构性变更禁令'
Assert-Text 'core/global-rules.md' '直接影响、间接影响和没查的项'
Assert-Text 'core/global-rules.md' '## 经验扫描'
Assert-Text 'core/global-rules.md' '记事件，不记推理'
Assert-Text 'core/imp-experience.md' '软注入契约'

$retired = @('imp-onboard', 'imp-intent', 'imp-feature', 'imp-architect', 'imp-debug', 'imp-verify', 'imp-reflect', 'imp-trace-spec')
foreach ($name in $retired) {
    if (Test-Path -LiteralPath (Join-Path $root "core/$name.md")) { throw "Retired skill file still in core/: $name.md" }
    $script:checks++
}

Write-Output "PASS: $checks protocol text contracts ($Phase). Static coverage only; live agent compliance is not tested."
