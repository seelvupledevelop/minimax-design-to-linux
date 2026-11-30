#!/usr/bin/env bash
# Launch the MCP server that ships inside MiniMax Design, for use by any MCP
# client (Freebuff, Claude Desktop, Cline, etc.).
#
# The app already contains this server; this wrapper only locates it and makes
# sure it runs against the right gateway. Nothing is patched.
#
# Usage:
#   minimax-design-mcp.sh            # stdio MCP server on stdout
#   minimax-design-mcp.sh --where    # print the resolved server + gateway
#
# Environment:
#   GATEWAY_URL   app gateway (default http://127.0.0.1:8001)
#   NODE_BIN      node executable (default: node from PATH, needs >= 20)
set -euo pipefail

CANDIDATES=(
  "${MINIMAX_DESIGN_HOME:-}"
  "/opt/MiniMax Design"
  "/opt/MiniMax Design Freebuff"
  "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/packages/linux-unpacked"
  "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/packages-freebuff/linux-unpacked"
)

APP_DIR=""
for dir in "${CANDIDATES[@]}"; do
  [ -n "$dir" ] || continue
  if [ -f "$dir/resources/mcp-tools/dist/main.js" ]; then
    APP_DIR="$dir"
    break
  fi
done

if [ -z "$APP_DIR" ]; then
  echo "minimax-design-mcp: cannot find MiniMax Design (resources/mcp-tools/dist/main.js)" >&2
  echo "  looked in: ${CANDIDATES[*]}" >&2
  echo "  install the .deb, or set MINIMAX_DESIGN_HOME to the app directory" >&2
  exit 1
fi

SERVER="$APP_DIR/resources/mcp-tools/dist/main.js"
GATEWAY="${GATEWAY_URL:-http://127.0.0.1:8001}"
NODE_BIN="${NODE_BIN:-node}"

if ! command -v "$NODE_BIN" >/dev/null 2>&1; then
  echo "minimax-design-mcp: '$NODE_BIN' not found on PATH (needs Node.js >= 20)" >&2
  exit 1
fi

if [ "${1:-}" = "--where" ]; then
  echo "app:     $APP_DIR"
  echo "server:  $SERVER"
  echo "gateway: $GATEWAY"
  echo "node:    $($NODE_BIN --version)"
  exit 0
fi

# Health is advisory only: the server is also useful for reading capabilities.
# Keep it on stderr so the MCP stdio channel stays clean.
if ! curl -sf -o /dev/null --max-time 2 "$GATEWAY/api/health/live" 2>/dev/null; then
  echo "minimax-design-mcp: warning: gateway not answering at $GATEWAY — is MiniMax Design running?" >&2
fi

export GATEWAY_URL="$GATEWAY"
exec "$NODE_BIN" "$SERVER" "$@"
