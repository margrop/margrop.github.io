# Windows 11 Interactive Setup Script for REA (morluto/rea)
# Usage: Right-click -> Run with PowerShell, or run in Windows Terminal
$ErrorActionPreference = "Stop"

Write-Host "[1/4] Checking Node.js & npm..." -ForegroundColor Cyan
if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    Write-Host "Node.js not found. Please install Node.js ^22.23.4, ^24.22.1 or >=26.12.1 via winget:" -ForegroundColor Yellow
    Write-Host "  winget install OpenJS.NodeJS.LTS" -ForegroundColor White
    exit 1
}
if (-not (Get-Command npx.cmd -ErrorAction SilentlyContinue)) { throw "Install npm with npx." }
node -e "const [a,b,c]=process.versions.node.split('.').map(Number);process.exit((a===22&&(b>23||b===23&&c>=4)||a===24&&(b>22||b===22&&c>=1)||a===26&&(b>12||b===12&&c>=1)||a>26)?0:1)"
if ($LASTEXITCODE -ne 0) { throw "Use Node.js ^22.23.4, ^24.22.1 or >=26.12.1." }
$nodeVer = node -v
Write-Host "Detected Node.js: $nodeVer" -ForegroundColor Green

Write-Host "[2/4] Creating dedicated REA sandbox directory..." -ForegroundColor Cyan
$sandboxDir = Join-Path $HOME "rea-workspace"
if (-not (Test-Path $sandboxDir)) {
    New-Item -ItemType Directory -Path $sandboxDir | Out-Null
}
Set-Location $sandboxDir

Write-Host "[3/4] Running official REA interactive setup (backs up existing configs)..." -ForegroundColor Cyan
npx.cmd -y rea-agents@7.2.0 setup
if ($LASTEXITCODE -ne 0) { throw "REA setup failed." }

Write-Host "[4/4] Done! Restart your AI Coding Agent (Claude Code / Cursor / Codex) to activate REA." -ForegroundColor Green
