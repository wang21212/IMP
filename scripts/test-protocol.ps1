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

# global-rules：重型 Step 骨架
Assert-Text 'core/global-rules.md' '.imp/memory/'
Assert-Text 'core/global-rules.md' 'session-state.md'
Assert-Text 'core/global-rules.md' '## Step 0: 断点恢复'
Assert-Text 'core/global-rules.md' '## Step 1: 问题级别判定'
Assert-Text 'core/global-rules.md' '## Step 2: 强制约束'
Assert-Text 'core/global-rules.md' '## Step 3: 自迭代回路'
Assert-Text 'core/global-rules.md' '## Step 4: 自迭代评估入口'
Assert-Text 'core/global-rules.md' '级判诚实原则'
Assert-Text 'core/global-rules.md' '级别判定是**递归的**'

# Step 2 吸收的 v2 执行契约/证据条款（实证教训，双向合并产物）
Assert-Text 'core/global-rules.md' '执行契约'
Assert-Text 'core/global-rules.md' '不能根据操作名称推断副作用'
Assert-Text 'core/global-rules.md' '未明确授权不得牺牲既有约束'
Assert-Text 'core/global-rules.md' '估算与实测分开'
Assert-Text 'core/global-rules.md' '不能用广义同意替代'
Assert-Text 'core/global-rules.md' '不阻止只读诊断'
Assert-Text 'core/global-rules.md' '不机械全仓扫描'
Assert-Text 'core/global-rules.md' '局部成功不等于目标完成'
Assert-Text 'core/global-rules.md' '回答事实性问题同样适用'
Assert-Text 'core/global-rules.md' '记事件，不记推理'
Assert-Text 'core/global-rules.md' '骨架级禁令'
Assert-Text 'core/global-rules.md' '验证禁令'
Assert-Text 'core/global-rules.md' '影响范围暴露'
Assert-Text 'core/global-rules.md' '级判落盘'
Assert-Text 'core/global-rules.md' '经验扫描'

# imp-experience 软闭环（含众忆借鉴五条）
Assert-Text 'core/imp-experience.md' '软注入契约'
Assert-Text 'core/imp-experience.md' '频次门槛'
Assert-Text 'core/imp-experience.md' '内容保真'

# 重型 skill 全集必须在 core/ 在位（2026-12 双机收敛决策：向完整协议方向对齐）
$required = @('imp-onboard', 'imp-intent', 'imp-feature', 'imp-architect', 'imp-debug', 'imp-verify', 'imp-reflect', 'imp-trace-spec', 'imp-experience')
foreach ($name in $required) {
    if (-not (Test-Path -LiteralPath (Join-Path $root "core/$name.md"))) { throw "Required skill file missing in core/: $name.md" }
    $script:checks++
}

# imp-intent 决策当场记录条款
Assert-Text 'core/imp-intent.md' '备选方案'

Write-Output "PASS: $checks protocol text contracts ($Phase). Static coverage only; live agent compliance is not tested."
