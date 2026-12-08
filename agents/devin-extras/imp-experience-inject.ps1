# IMP Experience — Devin UserPromptSubmit hook
# 读取 stdin 的 prompt，匹配经验/规范条目，输出 additionalContext 软注入。
# 契约：永远 exit 0；任何失败静默，不阻塞主流程。

$ErrorActionPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

function Get-HomeDirLocal {
  if ($env:USERPROFILE) { return $env:USERPROFILE }
  if ($env:HOME) { return $env:HOME }
  return $null
}

# 解析条目 frontmatter（仅支持扁平 key: value 与 "- item" 列表）
function Parse-ExperienceEntry {
  param([string]$Path)
  $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
  if ($raw -notmatch '(?s)^---\r?\n(.*?)\r?\n---\r?\n') { return $null }
  $fm = @{}
  $listKey = $null
  foreach ($line in (($Matches[1]) -split "`n")) {
    $t = $line.TrimEnd()
    if ($listKey -and $t -match '^\s*-\s+(.+)$') {
      $fm[$listKey] += @($Matches[1].Trim().Trim('"').Trim("'"))
      continue
    }
    $listKey = $null
    if ($t -match '^(\w+)\s*:\s*(.*)$') {
      $k = $Matches[1]; $v = $Matches[2].Trim()
      if ($v -eq '') { $fm[$k] = @(); $listKey = $k }
      else { $fm[$k] = $v.Trim('"').Trim("'") }
    }
  }
  return $fm
}

try {
  $stdinText = [Console]::In.ReadToEnd()
  if ([string]::IsNullOrWhiteSpace($stdinText)) { exit 0 }
  $data = $stdinText | ConvertFrom-Json
  $prompt = [string]$data.prompt
  if ([string]::IsNullOrWhiteSpace($prompt)) { exit 0 }
  $promptL = $prompt.ToLowerInvariant()

  $homeDir = Get-HomeDirLocal
  $roots = @()
  $projRoot = $env:DEVIN_PROJECT_DIR
  if ($projRoot) { $roots += @{ Path = (Join-Path $projRoot ".imp\memory\experience"); Scope = "project" } }
  if ($homeDir) { $roots += @{ Path = (Join-Path $homeDir ".imp\experience"); Scope = "global" } }

  $confW = @{ low = 1; medium = 2; high = 3 }
  $hits = @()
  foreach ($r in $roots) {
    foreach ($sub in @('norms', 'lessons')) {
      $dir = Join-Path $r.Path $sub
      if (-not (Test-Path $dir)) { continue }
      foreach ($f in (Get-ChildItem $dir -Filter '*.md')) {
        $fm = Parse-ExperienceEntry $f.FullName
        if (-not $fm) { continue }
        if ($fm.status -ne 'active' -and $fm.status -ne 'validated') { continue }
        if (-not $fm.inject) { continue }

        $keywords = @()
        if ($fm.triggers) { $keywords += @($fm.triggers) }
        if ($fm.domain) { $keywords += $fm.domain }
        $hit = $false
        foreach ($k in $keywords) {
          $kl = ([string]$k).ToLowerInvariant()
          if ($kl.Length -ge 2 -and $promptL.Contains($kl)) { $hit = $true; break }
        }
        if (-not $hit) { continue }

        $score = 0
        if ($r.Scope -eq 'project') { $score += 10 }
        if ($fm.status -eq 'validated') { $score += 5 }
        $cw = $confW[[string]$fm.confidence]; if (-not $cw) { $cw = 1 }
        $score += [int]$cw

        $hits += @{
          Score = $score; Scope = $r.Scope; Fm = $fm
          Id = if ($fm.id) { $fm.id } else { [IO.Path]::GetFileNameWithoutExtension($f.Name) }
        }
      }
    }
  }

  if ($hits.Count -eq 0) { exit 0 }

  $top = $hits | Sort-Object { $_.Score } -Descending | Select-Object -First 4
  $lines = @()
  $ids = @()
  foreach ($h in $top) {
    $fm = $h.Fm
    $kind = if ($fm.type -eq 'norm') { '规范' } else { '经验' }
    $conf = @{ low = '低'; medium = '中'; high = '高' }[[string]$fm.confidence]
    if (-not $conf) { $conf = '中' }
    $line = "- [$kind·$($h.Scope)·置信$conf] $($fm.inject)"
    if ($fm.avoid_when) { $line += "（不适用：$($fm.avoid_when)）" }
    $lines += $line
    $ids += $h.Id
  }

  $ctx = "[IMP 经验/规范参考 — 软注入，非硬性规则。若与当前场景不符，请说明、跳过或向用户提问；用户明确意图与当前项目上下文优先。]`n" + ($lines -join "`n")

  # 留痕：experience_injected（项目有 .imp/trace 才写，失败静默）
  if ($projRoot -and (Test-Path (Join-Path $projRoot ".imp"))) {
    $traceDir = Join-Path $projRoot ".imp\trace"
    if (-not (Test-Path $traceDir)) { New-Item -ItemType Directory -Force -Path $traceDir | Out-Null }
    $evt = @{
      ts = (Get-Date).ToString("yyyy-MM-ddTHH:mm:sszzz")
      project = Split-Path $projRoot -Leaf
      agent = "devin"; skill = "imp-experience"; level = "任务级"
      event = "experience_injected"; detail = ($ids -join ",")
    } | ConvertTo-Json -Compress
    [System.IO.File]::AppendAllText((Join-Path $traceDir "events.ndjson"), $evt + "`n", [System.Text.Encoding]::UTF8)
  }

  $out = @{ hookSpecificOutput = @{ hookEventName = "UserPromptSubmit"; additionalContext = $ctx } } | ConvertTo-Json -Compress -Depth 5
  [Console]::Out.Write($out)
  exit 0
} catch {
  exit 0
}
