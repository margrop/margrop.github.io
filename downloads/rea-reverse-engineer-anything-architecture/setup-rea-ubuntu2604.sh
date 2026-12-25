#!/usr/bin/env bash
# Ubuntu 26.04 Interactive Setup Script for REA (morluto/rea)
set -euo pipefail

echo "[1/4] Checking Node.js, npm, and procps..."
if ! command -v node >/dev/null 2>&1; then
  echo "Node.js not found. Install Node.js ^22.23.4, ^24.22.1 or >=26.12.1 first (e.g., via apt or nvm)."
  exit 1
fi
if ! command -v ps >/dev/null 2>&1; then
  echo "Warning: procps (ps) is required on Linux for Ghidra/JADX/static JS analysis."
  echo "Run: sudo apt update && sudo apt install -y procps"
fi
command -v npx >/dev/null || { echo "Install npm with npx."; exit 1; }
node -e "const [a,b,c]=process.versions.node.split('.').map(Number);process.exit((a===22&&(b>23||b===23&&c>=4)||a===24&&(b>22||b===22&&c>=1)||a===26&&(b>12||b===12&&c>=1)||a>26)?0:1)" || { echo "Use Node.js ^22.23.4, ^24.22.1 or >=26.12.1."; exit 1; }
echo "Detected Node.js: $(node -v)"

echo "[2/4] Preparing dedicated REA workspace..."
SANDBOX_DIR="${HOME}/rea-workspace"
mkdir -p "${SANDBOX_DIR}"
cd "${SANDBOX_DIR}"

echo "[3/4] Launching official REA setup (with automatic config backup)..."
npx -y rea-agents@7.2.0 setup

echo "[4/4] Done! Restart your AI Coding Agent to load the REA MCP server and Skills."
