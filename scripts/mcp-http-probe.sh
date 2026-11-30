#!/usr/bin/env bash
# Prove the app's external-agent MCP bridge answers over streamable HTTP.
#
# Prerequisite: MiniMax Design running with "Use via External Agent" enabled
# (Settings -> Enable Local Connection). The bridge listens on loopback only.
#
#   scripts/mcp-http-probe.sh [url] [tool]
#   scripts/mcp-http-probe.sh                      # list_projects on :18810
#   scripts/mcp-http-probe.sh http://127.0.0.1:18810/mcp capability_list
#
# Exit 0 = initialized, tools listed, tool call returned a result.
set -euo pipefail

URL="${1:-http://127.0.0.1:18810/mcp}"
TOOL="${2:-list_projects}"
HDR="$(mktemp)"
trap 'rm -f "$HDR"' EXIT

# SSE frames: keep only the JSON payload of each `data:` line.
payload() { sed -n 's/^data: //p'; }

post() { # $1=json  [$2=session id]
  if [ -n "${2:-}" ]; then
    curl -s -m 60 -X POST "$URL" \
      -H 'Content-Type: application/json' \
      -H 'Accept: application/json, text/event-stream' \
      -H "Mcp-Session-Id: $2" -d "$1"
  else
    curl -s -m 60 -D "$HDR" -X POST "$URL" \
      -H 'Content-Type: application/json' \
      -H 'Accept: application/json, text/event-stream' -d "$1"
  fi
}

init=$(post '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"mcp-http-probe","version":"1.0"}}}')
SID=$(sed -n 's/^mcp-session-id: //Ip' "$HDR" | tr -d '\r')
[ -n "$SID" ] || { echo "FAIL: no mcp-session-id header — is the app running with the local connection enabled?" >&2; exit 1; }
echo "session = $SID"
echo "server  = $(payload <<<"$init" | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["serverInfo"])')"

post '{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}' "$SID" >/dev/null || true

list=$(post '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' "$SID")
payload <<<"$list" | python3 -c 'import json,sys; t=json.load(sys.stdin)["result"]["tools"]; print(f"tools   = {len(t)}"); print("has tool =", any(x["name"]=="'"$TOOL"'" for x in t))'

call=$(post '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"'"$TOOL"'","arguments":{}}}' "$SID")
payload <<<"$call" | python3 -c '
import json,sys
m=json.load(sys.stdin)
if "error" in m: print("FAIL: error from server:", json.dumps(m["error"])[:400]); sys.exit(1)
r=m["result"]
print("isError =", bool(r.get("isError")))
print(json.dumps(r.get("structuredContent", r.get("content")), indent=2)[:1500])
'
