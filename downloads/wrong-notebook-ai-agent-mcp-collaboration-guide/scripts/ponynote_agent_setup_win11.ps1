<#
.SYNOPSIS
  PonyNote (Wrong Notebook) AI Agent MCP One-Click Setup & Diagnostics (Windows 11)
  Zero third-party dependencies: uses built-in PowerShell + .NET Crypto + Invoke-WebRequest.
.EXAMPLE
  .\ponynote_agent_setup_win11.ps1 -Endpoint "http://localhost:3000/api/mcp" -UserEmail "student@example.com"
#>
[CmdletBinding()]
param(
  [string]$Endpoint = "http://localhost:3000/api/mcp",
  [string]$UserEmail = "student@example.com",
  [string]$AllowedEmails = "",
  [string]$ApiKey = "",
  [string]$OutputDir = ".\ponynote-agent-kit"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function New-HexSecret {
  $bytes = New-Object byte[] 32
  [System.Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
  return ($bytes | ForEach-Object { $_.ToString("x2") }) -join ""
}

Write-Host "=== PonyNote AI Agent MCP Setup & Audit (Windows 11) ===" -ForegroundColor Cyan

if ([string]::IsNullOrWhiteSpace($ApiKey)) {
  $ApiKey = New-HexSecret
  Write-Host "[INFO] Generated new 256-bit MCP_API_KEY (saved to output kit, masked in console)." -ForegroundColor Yellow
  $generatedNew = $true
} else {
  $generatedNew = $false
}

New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null

# 1. Generate server .env snippet
$envLines = @(
  "# Append to your PonyNote server .env or Docker environment, then restart the service",
  "MCP_API_KEY=$ApiKey",
  "MCP_USER_EMAIL=$UserEmail"
)
if (-not [string]::IsNullOrWhiteSpace($AllowedEmails)) {
  $envLines += "MCP_ALLOWED_EMAILS=$AllowedEmails"
}
$envPath = Join-Path $OutputDir "server.mcp.env"
$envLines -join "`n" | Set-Content -Path $envPath -Encoding UTF8

# 2. Generate MCP JSON config for Claude Desktop / Cursor / Windsurf
$mcpConfig = @{
  mcpServers = @{
    "wrong-notebook" = @{
      type = "http"
      url = $Endpoint
      headers = @{
        Authorization = "Bearer $ApiKey"
      }
    }
  }
} | ConvertTo-Json -Depth 5
$jsonPath = Join-Path $OutputDir "mcp-client-config.json"
$mcpConfig | Set-Content -Path $jsonPath -Encoding UTF8

# 3. Generate Claude Code CLI one-liner
$cliCmd = "claude mcp add --transport http wrong-notebook `"$Endpoint`" --header `"Authorization: Bearer `$env:MCP_API_KEY`""
$cliPath = Join-Path $OutputDir "claude-code-register.ps1"
@(
  "`$env:MCP_API_KEY = `"$ApiKey`"",
  $cliCmd
) -join "`n" | Set-Content -Path $cliPath -Encoding UTF8

Write-Host "[OK] Wrote config kit to: $OutputDir" -ForegroundColor Green

if ($generatedNew) {
  Write-Host "[NEXT] Apply $envPath to your PonyNote server, restart it, then re-run this script with -ApiKey to run live handshake checks." -ForegroundColor Yellow
  exit 0
}

# 4. Live Protocol Diagnostics
Write-Host "`n[CHECK 1/4] Testing GET $Endpoint (expect HTTP 405 for stateless Streamable HTTP)..."
try {
  $null = Invoke-WebRequest -Uri $Endpoint -Method Get -UseBasicParsing -TimeoutSec 10
  Write-Host "  [WARN] GET returned 2xx; verify endpoint path is /api/mcp." -ForegroundColor Yellow
} catch {
  $status = $_.Exception.Response.StatusCode.value__
  if ($status -eq 405) {
    Write-Host "  [PASS] GET returned 405 Method Not Allowed (stateless Streamable HTTP confirmed)." -ForegroundColor Green
  } else {
    Write-Host "  [INFO] GET returned HTTP $status." -ForegroundColor Yellow
  }
}

$headers = @{
  "Content-Type"  = "application/json"
  "Accept"        = "application/json, text/event-stream"
  "Authorization" = "Bearer $ApiKey"
}

function Invoke-McpRpc([string]$Method, [hashtable]$Params, [int]$Id) {
  $body = @{ jsonrpc = "2.0"; id = $Id; method = $Method; params = $Params } | ConvertTo-Json -Depth 10 -Compress
  try {
    $resp = Invoke-RestMethod -Uri $Endpoint -Method Post -Headers $headers -Body $body -TimeoutSec 15
    return @{ ok = $true; data = $resp }
  } catch {
    $code = 0
    if ($_.Exception.Response) { $code = $_.Exception.Response.StatusCode.value__ }
    return @{ ok = $false; status = $code; error = $_.Exception.Message }
  }
}

Write-Host "[CHECK 2/4] Sending JSON-RPC initialize..."
$init = Invoke-McpRpc "initialize" @{ protocolVersion = "2025-06-18"; capabilities = @{}; clientInfo = @{ name = "ponynote-win11-audit"; version = "1.0" } } 1
if (-not $init.ok) {
  switch ($init.status) {
    503 { Write-Host "  [FAIL] HTTP 503: MCP_API_KEY or MCP_USER_EMAIL is empty on server." -ForegroundColor Red }
    401 { Write-Host "  [FAIL] HTTP 401: Invalid MCP_API_KEY or target account disabled/missing." -ForegroundColor Red }
    429 { Write-Host "  [FAIL] HTTP 429: Rate limited (-32000) or 15-min auth lockout (-32001)." -ForegroundColor Red }
    default { Write-Host "  [FAIL] HTTP $($init.status): $($init.error)" -ForegroundColor Red }
  }
  exit 1
}
Write-Host "  [PASS] MCP initialize succeeded." -ForegroundColor Green

Write-Host "[CHECK 3/4] Listing registered MCP tools (tools/list)..."
$tools = Invoke-McpRpc "tools/list" @{} 2
if ($tools.ok -and $tools.data.result.tools) {
  $count = @($tools.data.result.tools).Count
  Write-Host "  [PASS] Discovered $count MCP tools (expected 34 on current release)." -ForegroundColor Green
} else {
  Write-Host "  [FAIL] Could not enumerate tools." -ForegroundColor Red
  exit 1
}

Write-Host "[CHECK 4/4] Verifying routable accounts (list_routable_accounts)..."
$accts = Invoke-McpRpc "tools/call" @{ name = "list_routable_accounts"; arguments = @{} } 3
if ($accts.ok) {
  Write-Host "  [PASS] Multi-account routing check succeeded." -ForegroundColor Green
} else {
  Write-Host "  [WARN] list_routable_accounts failed with HTTP $($accts.status)." -ForegroundColor Yellow
}

Write-Host "`n=== All checks completed. Your PonyNote MCP endpoint is ready for AI Agents. ===" -ForegroundColor Cyan
