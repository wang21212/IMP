# IMP → Devin 部署脚本
# Devin 是云端 agent，skills 在项目级 .devin/skills/ 下发现
# global rules → .devin/skills/imp/SKILL.md (入口 skill，含 global-rules)
# optional skills → .devin/skills/imp-*/SKILL.md
# deploy-experience-hook: 用户级经验注入（~/.imp/experience + Devin UserPromptSubmit hook）

param([string]$CoreDir, [string]$AgentsDir, [switch]$DryRun, [string]$Action = "deploy", [string]$TargetDir = ".")

. "$AgentsDir/_common.ps1"

switch ($Action) {
  "detect" {
    # Devin CLI 检测
    if ((Get-Command devin -ErrorAction SilentlyContinue) -or (Test-Path (Expand-Path "~/.config/devin"))) {
      Write-Output "found"
    } else {
      Write-Output "notfound"
    }
    exit 0
  }

  "deploy" {
    Write-Host "=== Deploying IMP to Devin (project-level: $TargetDir) ===" -ForegroundColor Cyan

    $skillsDir = "$TargetDir/.devin/skills"

    # 1. 入口 skill: imp (global-rules 内容)
    $globalRules = Get-CoreGlobalRules $CoreDir
    $impFrontmatter = "---`nname: imp`ndescription: IMP（Intent Management Protocol）全局规则 — 每次对话自动加载：断点恢复、执行契约、证据门槛与结构性变更确认。`n---`n`n"
    $impContent = $impFrontmatter + $globalRules
    $impPath = "$skillsDir/imp/SKILL.md"
    if (-not $DryRun) {
      Write-File $impPath $impContent
    }
    Write-Host "  [entry-skill] imp → $impPath" -ForegroundColor Green

    # 2. optional skills（当前仅 imp-experience）
    $skills = Get-CoreSkills $CoreDir
    foreach ($skill in $skills) {
      $fm = Build-Frontmatter $skill.Frontmatter @("name", "description")
      $content = $fm + $skill.Body
      $skillPath = "$skillsDir/$($skill.Name)/SKILL.md"
      if (-not $DryRun) {
        Write-File $skillPath $content
      }
      Write-Host "  [skill] $($skill.Name) → $skillPath" -ForegroundColor Green
    }

    Write-Host "Done. Devin 在此项目中自动发现 .devin/skills/ 下的 IMP 技能。" -ForegroundColor Yellow
    Write-Host "注意：Devin 是项目级部署，需要在每个项目中跑此脚本。" -ForegroundColor Yellow
  }

  "deploy-experience-hook" {
    Write-Host "=== Deploying IMP experience hook (Devin user-level) ===" -ForegroundColor Cyan

    $homeDir = Get-HomeDir
    $expRoot = "$homeDir/.imp/experience"

    # 1. 经验库目录 + 注入脚本
    foreach ($d in @("norms", "lessons", "bin")) {
      if (-not $DryRun) { New-Item -ItemType Directory -Force -Path "$expRoot/$d" | Out-Null }
    }
    $src = "$AgentsDir/devin-extras/imp-experience-inject.ps1"
    $dst = "$expRoot/bin/imp-experience-inject.ps1"
    if (-not (Test-Path $src)) { throw "inject script not found: $src" }
    if (-not $DryRun) {
      Copy-Item $src $dst -Force
      # 部署副本写 UTF-8 BOM，兼容无 pwsh 时退回 Windows PowerShell 5.1 的中文解析
      $txt = [System.IO.File]::ReadAllText($dst, [System.Text.Encoding]::UTF8)
      $utf8Bom = New-Object System.Text.UTF8Encoding($true)
      [System.IO.File]::WriteAllText($dst, $txt, $utf8Bom)
    }
    Write-Host "  [inject-script] → $dst" -ForegroundColor Green

    # 2. 选择 shell（pwsh 优先，退回 Windows PowerShell）
    $shell = if (Get-Command pwsh -ErrorAction SilentlyContinue) { "pwsh" } else { "powershell" }
    $hookCmd = "$shell -NoProfile -ExecutionPolicy Bypass -File `"$dst`""

    # 3. 定位用户级 config
    if ($env:APPDATA) { $cfgPath = "$env:APPDATA/devin/config.json" } else { $cfgPath = "$homeDir/.config/devin/config.json" }

    # 4. 备份 + merge（不覆盖既有配置）
    if (Test-Path $cfgPath) {
      $bak = "$cfgPath.bak-$(Get-Date -Format yyyyMMdd-HHmmss)"
      if (-not $DryRun) { Copy-Item $cfgPath $bak }
      Write-Host "  [backup] → $bak" -ForegroundColor Green
      $cfg = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } else {
      $cfg = [pscustomobject]@{ version = 1 }
    }
    if (-not $cfg.PSObject.Properties['hooks']) {
      $cfg | Add-Member -MemberType NoteProperty -Name hooks -Value ([pscustomobject]@{})
    }
    if (-not $cfg.hooks.PSObject.Properties['UserPromptSubmit']) {
      $cfg.hooks | Add-Member -MemberType NoteProperty -Name UserPromptSubmit -Value @()
    }

    # 幂等：已有 imp-experience-inject hook 则跳过
    $already = $false
    foreach ($group in @($cfg.hooks.UserPromptSubmit)) {
      foreach ($h in @($group.hooks)) {
        if ($h.command -like '*imp-experience-inject*') { $already = $true }
      }
    }
    if ($already) {
      Write-Host "  [hook] imp-experience-inject 已存在，跳过 merge" -ForegroundColor Yellow
    } else {
      $entry = [pscustomobject]@{
        matcher = ""
        hooks = @([pscustomobject]@{ type = "command"; command = $hookCmd; timeout = 10 })
      }
      $cfg.hooks.UserPromptSubmit = @($cfg.hooks.UserPromptSubmit) + @($entry)
      if (-not $DryRun) {
        $json = $cfg | ConvertTo-Json -Depth 10
        [System.IO.File]::WriteAllText($cfgPath, $json, (New-Object System.Text.UTF8Encoding($false)))
      }
      Write-Host "  [hook] UserPromptSubmit → $cfgPath" -ForegroundColor Green
    }

    Write-Host "Done. 下次 Devin 会话提交 prompt 时自动软注入匹配的经验/规范。" -ForegroundColor Yellow
    Write-Host "验证：devin 会话内 /hooks 查看加载的 hook；回滚：-Action remove-experience-hook 或恢复 .bak" -ForegroundColor Yellow
  }

  "remove-experience-hook" {
    Write-Host "=== Removing IMP experience hook (Devin user-level) ===" -ForegroundColor Cyan
    $homeDir = Get-HomeDir
    if ($env:APPDATA) { $cfgPath = "$env:APPDATA/devin/config.json" } else { $cfgPath = "$homeDir/.config/devin/config.json" }
    if (-not (Test-Path $cfgPath)) { Write-Host "  config 不存在，无需移除" -ForegroundColor Yellow; exit 0 }

    $bak = "$cfgPath.bak-$(Get-Date -Format yyyyMMdd-HHmmss)"
    if (-not $DryRun) { Copy-Item $cfgPath $bak }
    Write-Host "  [backup] → $bak" -ForegroundColor Green

    $cfg = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($cfg.PSObject.Properties['hooks'] -and $cfg.hooks.PSObject.Properties['UserPromptSubmit']) {
      $kept = @()
      foreach ($group in @($cfg.hooks.UserPromptSubmit)) {
        $keptHooks = @($group.hooks | Where-Object { $_.command -notlike '*imp-experience-inject*' })
        if ($keptHooks.Count -gt 0) { $group.hooks = $keptHooks; $kept += $group }
      }
      $cfg.hooks.UserPromptSubmit = $kept
      if (-not $DryRun) {
        $json = $cfg | ConvertTo-Json -Depth 10
        [System.IO.File]::WriteAllText($cfgPath, $json, (New-Object System.Text.UTF8Encoding($false)))
      }
      Write-Host "  [hook] 已从 UserPromptSubmit 移除 imp-experience-inject" -ForegroundColor Green
    } else {
      Write-Host "  config 中无 UserPromptSubmit hooks" -ForegroundColor Yellow
    }
  }
}
