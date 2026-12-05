<#
.SYNOPSIS
Bunny Hands-On Quota & Project-Binding Guard — Windows 11
Zero third-party dependencies (built-in PowerShell 5.1/7)
Privacy Guard: Never emits full IP addresses, computer hostnames, or raw keys.

.EXAMPLE
Human Interactive:
  powershell -ExecutionPolicy Bypass -File .\bunny_handson_guard_windows11.ps1
Agent Automated:
  powershell -ExecutionPolicy Bypass -File .\bunny_handson_guard_windows11.ps1 -Auto -Json -Target . -InitBrief
#>
[CmdletBinding()]
param(
  [string]$Target = ".",
  [int]$MinQuotaPct = 25,
  [switch]$InitBrief,
  [switch]$Auto,
  [switch]$Json
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if ($Json) { $Auto = $true }
if (-not (Test-Path -Path $Target -PathType Container)) {
  Write-Error "Target directory not found: $Target"
  exit 2
}
$TargetAbs = (Resolve-Path -Path $Target).Path
$TargetDisplay = $TargetAbs.Replace($env:USERPROFILE, "~")

if (-not $Auto) {
  Write-Host "=====================================================================" -ForegroundColor Cyan
  Write-Host " Bunny Hands-On Quota & Workspace Guard — Windows 11 (PowerShell)" -ForegroundColor Blue
  Write-Host "=====================================================================" -ForegroundColor Cyan
  $inBrief = Read-Host "Generate .bunny\quota-safe-brief.md in workspace? [Y/n]"
  if ($inBrief -notmatch "^[Nn]") { $InitBrief = $true }
}

$isTmp = ($TargetAbs -match "\\Temp\\")
$hasGit = Test-Path (Join-Path $TargetAbs ".git")
$hasDocs = (Test-Path (Join-Path $TargetAbs "docs")) -or (Test-Path (Join-Path $TargetAbs "README.md"))
$hasTests = (Test-Path (Join-Path $TargetAbs "tests")) -or (Test-Path (Join-Path $TargetAbs "test"))

$insideVer = "not_installed"
foreach ($p in @(
  (Join-Path $env:LOCALAPPDATA "Programs\MiniMax Inside Code\MiniMax Inside Code.exe"),
  (Join-Path $env:LOCALAPPDATA "Programs\MiniMaxEn Inside Code\MiniMaxEn Inside Code.exe")
)) {
  if (Test-Path $p -PathType Leaf) {
    try { $insideVer = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($p).ProductVersion } catch { $insideVer = "unknown" }
    break
  }
}

$pyOk = [bool](Get-Command python -ErrorAction SilentlyContinue) -or [bool](Get-Command python3 -ErrorAction SilentlyContinue)

$briefWritten = $false
if ($InitBrief) {
  $bDir = Join-Path $TargetAbs ".bunny"
  if (-not (Test-Path $bDir)) { New-Item -ItemType Directory -Path $bDir -Force | Out-Null }
  $briefText = @"
# Bunny 实操防爆额事项简报（Quota-Safe Item Brief）

## 1. 绑定说明（必读）
- 创建事项时，务必在「新建事项 -> 关联项目 -> 添加文件夹」选中本目录，避免任务退回到事项目录后靠绝对路径跨目录操作。

## 2. 目标与拆解边界
- 核心交付物：
- 依赖顺序：互不依赖任务并行，总汇总与交付核对放在最后。

## 3. 防 5 小时额度雪崩约束（实测避坑）
- 调试上限：涉及浏览器/Playwright 自检时最多允许 2 轮定位脚本，禁止无限制造临时探针脚本。
- 额度检查：发起并行子任务前确认左下角 5 小时限额剩余 >= $MinQuotaPct%，否则优先串行单任务推进。
"@
  [System.IO.File]::WriteAllText((Join-Path $bDir "quota-safe-brief.md"), $briefText, (New-Object System.Text.UTF8Encoding($false)))
  $briefWritten = $true
}

if ($Json) {
  [ordered]@{
    platform = "Windows 11"
    target_display = $TargetDisplay
    inside_app_version = $insideVer
    is_tmp_ephemeral_path = $isTmp
    git_initialized = $hasGit
    python_available = $pyOk
    has_docs_or_readme = $hasDocs
    has_tests_dir = $hasTests
    recommended_min_5h_quota_pct = $MinQuotaPct
    quota_safe_brief_created = $briefWritten
  } | ConvertTo-Json -Depth 3
} else {
  Write-Host ""
  Write-Host "=== Bunny Hands-On Workspace Guard (Windows 11 · Sanitized) ===" -ForegroundColor Green
  Write-Host "Target Workspace:        $TargetDisplay"
  Write-Host "MiniMax Inside Build:    $insideVer"
  Write-Host "Git Repo / Docs / Tests: git=$hasGit | docs=$hasDocs | tests=$hasTests"
  Write-Host "Tmp Path Warning:        $isTmp"
  Write-Host "5h Quota Threshold Tip:  Keep >= $MinQuotaPct% before launching parallel Playwright subtasks"
  Write-Host "Quota-Safe Brief:        $briefWritten"
}
