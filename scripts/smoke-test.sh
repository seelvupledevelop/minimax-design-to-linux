#!/usr/bin/env bash
# Verify the ported native modules load under the pinned Electron's Node ABI,
# and that the gateway natives load under system Node.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EV=$(cat "$ROOT/work/electron-version.txt")
ELECTRON="$ROOT/node_modules/electron/dist/electron"
[ -x "$ELECTRON" ] || { echo "Electron dist missing — run: npm install --no-save electron@$EV"; exit 1; }

echo "== Main-app native check (Electron $EV ABI) =="
cd "$ROOT/app"
ELECTRON_RUN_AS_NODE=1 "$ELECTRON" -e '
try {
  const path = require("path");
  let mod = null, err = null;
  try { mod = require("node-screenshots"); } catch (e) { err = e; }
  if (err) { console.error("SMOKE FAIL: node-screenshots:", err.message); process.exit(1); }
  console.log("SMOKE OK: node-screenshots loads under Electron ABI");
} catch (e) { console.error("SMOKE FAIL:", e.message); process.exit(1); }
'

echo "== Gateway native check (system Node) =="
cd "$ROOT/resources-extra/gateway"
node -e '
try {
  const Database = require("better-sqlite3");
  new Database(":memory:").exec("select 1");
  require("sharp");
  require("@napi-rs/canvas");
  require("@node-rs/xxhash");
  console.log("SMOKE OK: better-sqlite3, sharp, canvas, xxhash load under Node");
} catch (e) { console.error("SMOKE FAIL:", e.message); process.exit(1); }
'

echo "== Gateway module graph check =="
# The gateway is ESM and imports ws/undici; npm run in its dir with no declared
# deps prunes them, which crashed the sidecar at boot. Verify every runtime
# module the entry point needs is still on disk.
for dep in ws undici semver detect-libc better-sqlite3 sharp @napi-rs/canvas @node-rs/xxhash; do
  [ -e "$ROOT/resources-extra/gateway/node_modules/$dep" ] || {
    echo "SMOKE FAIL: gateway runtime module missing: $dep"; exit 1;
  }
done
(cd "$ROOT/resources-extra/gateway" && node --input-type=module -e "import('ws'); import('undici');")
echo "SMOKE OK: gateway runtime modules present and importable"

echo "== VeloPack updater disabled on Linux check =="
# VeloPack only supports AppImage installs on Linux; the deb must not try to
# load it ("not properly installed" log noise). isVelopackUpdaterRuntime must
# return false for linux so the updater falls back to the inert transport.
grep -q 'if(process.platform===`linux`)return!1' "$ROOT/app/out/main/index.js" || {
  echo "SMOKE FAIL: velopack linux patch missing from app/out/main/index.js"; exit 1;
}
echo "SMOKE OK: velopack disabled on linux (inert updater transport)"

echo "== Sidecar check =="
[ -x "$ROOT/resources-extra/opencode/opencode" ] && "$ROOT/resources-extra/opencode/opencode" --version >/dev/null 2>&1 || "$ROOT/resources-extra/opencode/opencode" --help >/dev/null 2>&1
[ -x "$ROOT/resources-extra/opencode/rg" ] && "$ROOT/resources-extra/opencode/rg" --version >/dev/null 2>&1
[ -x "$ROOT/resources-extra/ffmpeg/ffmpeg" ] && "$ROOT/resources-extra/ffmpeg/ffmpeg" -version >/dev/null 2>&1
[ -x "$ROOT/resources-extra/ffmpeg/ffprobe" ] && "$ROOT/resources-extra/ffmpeg/ffprobe" -version >/dev/null 2>&1
echo "SMOKE OK: sidecars run"
echo "== All smoke tests passed =="
