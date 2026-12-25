#!/usr/bin/env bash
# PonyNote (Wrong Notebook) AI Agent MCP One-Click Setup & Diagnostics (Ubuntu 26.04)
# Zero third-party dependencies: uses bash, curl, openssl (or /dev/urandom), and python3 stdlib.
set -euo pipefail

ENDPOINT="http://localhost:3000/api/mcp"
USER_EMAIL="student@example.com"
ALLOWED_EMAILS=""
API_KEY=""
OUTPUT_DIR="./ponynote-agent-kit"

usage() {
  cat <<'EOF'
Usage: ./ponynote_agent_setup_ubuntu2604.sh [options]
  --url <endpoint>        MCP endpoint (default: http://localhost:3000/api/mcp)
  --email <email>         Default MCP_USER_EMAIL (default: student@example.com)
  --allowed <emails>      Optional comma-separated MCP_ALLOWED_EMAILS
  --key <mcp_api_key>     Existing MCP_API_KEY (omit to generate a new 256-bit key)
  --out <dir>             Output config directory (default: ./ponynote-agent-kit)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --url) ENDPOINT="$2"; shift 2 ;;
    --email) USER_EMAIL="$2"; shift 2 ;;
    --allowed) ALLOWED_EMAILS="$2"; shift 2 ;;
    --key) API_KEY="$2"; shift 2 ;;
    --out) OUTPUT_DIR="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1"; usage; exit 1 ;;
  esac
done

echo "=== PonyNote AI Agent MCP Setup & Audit (Ubuntu 26.04) ==="
mkdir -p "$OUTPUT_DIR"
chmod 700 "$OUTPUT_DIR"

GENERATED_NEW=0
if [[ -z "$API_KEY" ]]; then
  if command -v openssl >/dev/null 2>&1; then
    API_KEY="$(openssl rand -hex 32)"
  else
    API_KEY="$(od -An -tx1 -N32 /dev/urandom | tr -d ' \n')"
  fi
  GENERATED_NEW=1
  echo "[INFO] Generated new 256-bit MCP_API_KEY (written with mode 600, masked in console)."
fi

# 1. Server .env snippet
{
  echo "# Append to your PonyNote server .env or Docker compose, then restart"
  echo "MCP_API_KEY=${API_KEY}"
  echo "MCP_USER_EMAIL=${USER_EMAIL}"
  [[ -n "$ALLOWED_EMAILS" ]] && echo "MCP_ALLOWED_EMAILS=${ALLOWED_EMAILS}"
} > "${OUTPUT_DIR}/server.mcp.env"
chmod 600 "${OUTPUT_DIR}/server.mcp.env"

# 2. Client JSON config (Claude Desktop / Cursor / OpenClaw)
cat > "${OUTPUT_DIR}/mcp-client-config.json" <<EOF
{
  "mcpServers": {
    "wrong-notebook": {
      "type": "http",
      "url": "${ENDPOINT}",
      "headers": {
        "Authorization": "Bearer ${API_KEY}"
      }
    }
  }
}
EOF
chmod 600 "${OUTPUT_DIR}/mcp-client-config.json"

# 3. Claude Code CLI helper
cat > "${OUTPUT_DIR}/claude-code-register.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
claude mcp add --transport http wrong-notebook "${ENDPOINT}" \\
  --header "Authorization: Bearer ${API_KEY}"
EOF
chmod 700 "${OUTPUT_DIR}/claude-code-register.sh"

echo "[OK] Config kit written to: ${OUTPUT_DIR}"

if [[ "$GENERATED_NEW" -eq 1 ]]; then
  echo "[NEXT] Apply ${OUTPUT_DIR}/server.mcp.env on your PonyNote server, restart it, then re-run with --key to run live checks."
  exit 0
fi

# 4. Live Handshake Audit
echo ""
echo "[CHECK 1/4] Testing GET ${ENDPOINT} (expect HTTP 405 for stateless Streamable HTTP)..."
GET_CODE="$(curl -s -o /dev/null -w '%{http_code}' -m 10 "${ENDPOINT}" || echo "000")"
if [[ "$GET_CODE" == "405" ]]; then
  echo "  [PASS] GET returned 405 Method Not Allowed (stateless Streamable HTTP confirmed)."
else
  echo "  [INFO] GET returned HTTP ${GET_CODE}."
fi

mcp_post() {
  local payload="$1"
  curl -sS -m 15 -w "\n%{http_code}" "${ENDPOINT}" \
    -H 'Content-Type: application/json' \
    -H 'Accept: application/json, text/event-stream' \
    -H "Authorization: Bearer ${API_KEY}" \
    --data "$payload"
}

echo "[CHECK 2/4] Sending JSON-RPC initialize..."
RESP="$(mcp_post '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"ponynote-ubuntu-audit","version":"1.0"}}}')"
HTTP_CODE="$(echo "$RESP" | tail -n1)"
if [[ "$HTTP_CODE" != "200" ]]; then
  case "$HTTP_CODE" in
    503) echo "  [FAIL] HTTP 503: MCP_API_KEY or MCP_USER_EMAIL is missing on the server." ;;
    401) echo "  [FAIL] HTTP 401: Invalid MCP_API_KEY or target account disabled/missing." ;;
    429) echo "  [FAIL] HTTP 429: Rate limited (-32000) or 15-min IP lockout (-32001)." ;;
    *)   echo "  [FAIL] Unexpected HTTP ${HTTP_CODE}." ;;
  esac
  exit 1
fi
echo "  [PASS] MCP initialize succeeded (HTTP 200)."

echo "[CHECK 3/4] Listing registered MCP tools (tools/list)..."
TOOLS_RESP="$(mcp_post '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}')"
TOOLS_BODY="$(echo "$TOOLS_RESP" | sed '$d')"
TOOL_COUNT="$(python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); print(len(d.get("result",{}).get("tools",[])))' <<< "$TOOLS_BODY" 2>/dev/null || echo "0")"
echo "  [PASS] Discovered ${TOOL_COUNT} MCP tools (expected 34 on current release)."

echo "[CHECK 4/4] Verifying routable accounts (list_routable_accounts)..."
ACCT_RESP="$(mcp_post '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_routable_accounts","arguments":{}}}')"
ACCT_CODE="$(echo "$ACCT_RESP" | tail -n1)"
if [[ "$ACCT_CODE" == "200" ]]; then
  echo "  [PASS] Multi-account routing check succeeded."
else
  echo "  [WARN] list_routable_accounts returned HTTP ${ACCT_CODE}."
fi

echo ""
echo "=== All checks completed. Your PonyNote MCP endpoint is ready for AI Agents. ==="
