<#
.SYNOPSIS
MiniMax Inside Code & Bunny Preflight / Setup Toolkit — Windows 11
Zero third-party dependencies (built-in PowerShell 5.1/7 + .NET)
Privacy Guard: Never emits full IP addresses, computer hostnames, or raw keys.

.EXAMPLE
Human Interactive:
  powershell -ExecutionPolicy Bypass -File .\bunny_inside_toolkit_windows11.ps1
Agent Automated:
  powershell -ExecutionPolicy Bypass -File .\bunny_inside_toolkit_windows11.ps1 -Auto -Json -Lang zh -ScaffoldBrief -Target .
#>
[CmdletBinding()]
param(
  [string]$Target = ".",
  [ValidateSet("zh", "en")][string]$Lang = "zh",
  [switch]$Download,
  [switch]$ScaffoldBrief,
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

if (-not $Auto) {
  Write-Host "=====================================================================" -ForegroundColor Cyan
  Write-Host " MiniMax Inside Code & Bunny Setup Guard — Windows 11 (PowerShell)" -ForegroundColor Blue
  Write-Host "=====================================================================" -ForegroundColor Cyan
  $inLang = Read-Host "Inside edition language [zh / en] (default: $Lang)"
  if ($inLang -eq "zh" -or $inLang -eq "en") { $Lang = $inLang }
  $inDl = Read-Host "Download matching official Inside EXE to Downloads? [y/N]"
  if ($inDl -match "^[Yy]") { $Download = $true }
  $inSc = Read-Host "Scaffold .bunny\item-brief-template.md in workspace? [y/N]"
  if ($inSc -match "^[Yy]") { $ScaffoldBrief = $true }
}

# Detect native Windows architecture reliably (handles WOW64)
$rawArch = $env:PROCESSOR_ARCHITEW6432
if ([string]::IsNullOrWhiteSpace($rawArch)) { $rawArch = $env:PROCESSOR_ARCHITECTURE }
$isArm64 = ($rawArch -match "ARM64")
$archLabel = if ($isArm64) { "windows-arm64" } else { "windows-x64" }

if ($Lang -eq "zh") {
  $expectedBuild = "3.1.23-inside.181"
  $installerFile = if ($isArm64) { "MiniMax Inside Code Setup 3.1.23-inside.181-arm64.exe" } else { "MiniMax Inside Code Setup 3.1.23-inside.181-x64.exe" }
  $installerUrl = if ($isArm64) {
    "https://filecdn.minimax.chat/public/minimax-agent-prod-inside/release/MiniMax%20Inside%20Code%20Setup%203.1.23-inside.181-arm64.exe"
  } else {
    "https://filecdn.minimax.chat/public/minimax-agent-prod-inside/release/MiniMax%20Inside%20Code%20Setup%203.1.23-inside.181-x64.exe"
  }
  $apiCheckUrl = "https://agent.minimaxi.com"
} else {
  $expectedBuild = "3.1.23-inside.180"
  $installerFile = if ($isArm64) { "MiniMaxEn Inside Code Setup 3.1.23-inside.180-arm64.exe" } else { "MiniMaxEn Inside Code Setup 3.1.23-inside.180-x64.exe" }
  $installerUrl = if ($isArm64) {
    "https://file.cdn.minimax.io/public/minimax-agent-prod-inside/release/MiniMaxEn%20Inside%20Code%20Setup%203.1.23-inside.180-arm64.exe"
  } else {
    "https://file.cdn.minimax.io/public/minimax-agent-prod-inside/release/MiniMaxEn%20Inside%20Code%20Setup%203.1.23-inside.180-x64.exe"
  }
  $apiCheckUrl = "https://agent.minimax.io"
}

$candidateExes = @(
  (Join-Path $env:LOCALAPPDATA "Programs\MiniMax Inside Code\MiniMax Inside Code.exe"),
  (Join-Path $env:LOCALAPPDATA "Programs\MiniMaxEn Inside Code\MiniMaxEn Inside Code.exe"),
  (Join-Path $env:LOCALAPPDATA "Programs\MiniMax Code\MiniMax Code.exe"),
  (Join-Path $env:ProgramFiles "MiniMax Inside Code\MiniMax Inside Code.exe"),
  (Join-Path $env:ProgramFiles "MiniMaxEn Inside Code\MiniMaxEn Inside Code.exe"),
  (Join-Path $env:ProgramFiles "MiniMax Code\MiniMax Code.exe")
)

$appFound = $false
$appExeName = "none"
$appVersion = "not_installed"
foreach ($exe in $candidateExes) {
  if (Test-Path -Path $exe -PathType Leaf) {
    $appFound = $true
    $appExeName = Split-Path -Path $exe -Leaf
    try {
      $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
      $appVersion = if ($vi.ProductVersion) { $vi.ProductVersion } else { $vi.FileVersion }
    } catch {
      $appVersion = "unknown"
    }
    break
  }
}

$dataDirExists = (Test-Path (Join-Path $env:APPDATA "MiniMax")) -or (Test-Path (Join-Path $env:APPDATA "MiniMaxEn"))

$nodeVer = "missing"
if (Get-Command node -ErrorAction SilentlyContinue) {
  try { $nodeVer = (& node -v 2>$null).Trim() } catch { $nodeVer = "unknown" }
}
$gitVer = "missing"
if (Get-Command git -ErrorAction SilentlyContinue) {
  try { $gitVer = ((& git --version 2>$null) -replace "git version ", "").Trim() } catch { $gitVer = "unknown" }
}
$mcodeVer = "missing"
if (Get-Command mcode -ErrorAction SilentlyContinue) {
  try { $mcodeVer = ((& mcode --version 2>$null) | Select-Object -First 1).Trim() } catch { $mcodeVer = "installed" }
}

$endpointReachable = $false
try {
  $resp = Invoke-WebRequest -Uri $apiCheckUrl -Method Head -TimeoutSec 6 -UseBasicParsing
  if ($resp.StatusCode -ge 200 -and $resp.StatusCode -lt 400) { $endpointReachable = $true }
} catch {
  $endpointReachable = $false
}

$envConflictFound = $false
foreach ($vName in @("ANTHROPIC_BASE_URL", "ANTHROPIC_API_KEY", "CLAUDE_CODE_EFFORT_LEVEL")) {
  if (-not [string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable($vName, "User"))) { $envConflictFound = $true }
  if (-not [string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable($vName, "Machine"))) { $envConflictFound = $true }
}

$downloadedExe = "none"
if ($Download) {
  $dlDir = Join-Path $env:USERPROFILE "Downloads"
  $destExe = Join-Path $dlDir $installerFile
  try {
    Invoke-WebRequest -Uri $installerUrl -OutFile $destExe -UseBasicParsing
    $downloadedExe = "~/Downloads/$installerFile"
  } catch {
    $downloadedExe = "download_failed"
  }
}

$briefCreated = $false
if ($ScaffoldBrief) {
  $bunnyDir = Join-Path $TargetAbs ".bunny"
  if (-not (Test-Path $bunnyDir)) { New-Item -ItemType Directory -Path $bunnyDir -Force | Out-Null }
  $briefContent = @"
# Bunny 事项简报模板（Item Context Brief）

## 1. 事项名称与最终目标（Goal）
- 事项名称：
- 最终交付物（What & Why）：
- 完成验收标准（如何判定已经做对）：

## 2. 关联项目与参考资料（Linked Projects & Materials）
- 本地关联仓库 / 目录：.
- 必读文档或历史约束：

## 3. Bunny 调度与权限边界
- 权限模式建议：默认「询问 (Ask first)」或「智能授权 (Smart authorization)」
- Bunny 助手模型建议：均衡 / 极速（负责沟通、拆解与进度跟踪）
- 任务执行模型建议：复杂编码/方案审查用 M4，常规读写/批处理用 M3.1 Flash
- 禁止触碰的红线：不修改生产凭据、不擅自 force push、不删除未备份目录
"@
  [System.IO.File]::WriteAllText((Join-Path $bunnyDir "item-brief-template.md"), $briefContent, (New-Object System.Text.UTF8Encoding($false)))
  $briefCreated = $true
}

if ($Json) {
  $report = [ordered]@{
    platform = "Windows 11"
    cpu_arch = $archLabel
    lang_edition = $Lang
    expected_inside_build = $expectedBuild
    app_found = $appFound
    app_executable = $appExeName
    app_version = $appVersion
    local_data_dir_exists = $dataDirExists
    node_version = $nodeVer
    git_version = $gitVer
    mcode_cli = $mcodeVer
    endpoint_reachable = $endpointReachable
    env_conflict_found = $envConflictFound
    recommended_installer_url = $installerUrl
    downloaded_exe = $downloadedExe
    brief_template_created = $briefCreated
  }
  $report | ConvertTo-Json -Depth 3
} else {
  Write-Host ""
  Write-Host "=== MiniMax Inside Code & Bunny Diagnostic (Windows 11 · Sanitized) ===" -ForegroundColor Green
  Write-Host "CPU Arch:               $archLabel"
  Write-Host "Edition / Target Build: $Lang / $expectedBuild"
  Write-Host "Installed App:          found=$appFound | exe=$appExeName | ver=$appVersion"
  Write-Host "Local Data Dir:         $dataDirExists"
  Write-Host "Toolchain:              node=$nodeVer | git=$gitVer | mcode=$mcodeVer"
  Write-Host "Endpoint Reachable:     $endpointReachable ($apiCheckUrl)"
  Write-Host "Env Conflicts:          $envConflictFound"
  Write-Host "Matched Official EXE:   $installerUrl"
  Write-Host "Downloaded / Brief:     exe=$downloadedExe | brief_scaffolded=$briefCreated"
}
