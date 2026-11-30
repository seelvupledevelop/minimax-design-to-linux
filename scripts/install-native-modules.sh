#!/usr/bin/env bash
# Install the native npm modules with linux-x64 binaries and make them load
# under the bundled Electron's Node ABI (pinned in work/electron-version.txt).
#
# Two native groups:
#   1. Main app (app/node_modules): node-screenshots (screenshots for agent
#      tooling). The DMG ships node-screenshots-darwin-x64 only; the JS wrapper
#      (node-screenshots 0.2.8) loads @native/. The Linux prebuilt is compiled
#      from source against Electron headers (no official linux prebuild).
#   2. Gateway sidecar (resources-extra/gateway/node_modules): better-sqlite3,
#      sharp, @napi-rs/canvas, @node-rs/xxhash — all have official linux-x64
#      npm builds. They are installed in a scratch dir and only the package
#      dirs are copied in: the gateway's package.json declares NO dependencies,
#      so running npm in place would prune the runtime modules it needs
#      (ws, undici, semver, detect-libc). The gateway runs under system Node,
#      so npx electron-rebuild is not needed there.
#
# Runs AFTER scripts/port-app-dir.sh and after `npm install electron@$EV`.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
EV=$(cat work/electron-version.txt)

[ -f node_modules/electron/package.json ] || {
  echo "Electron $EV runtime missing — installing";
  npm install --no-save --no-audit --no-fund "electron@$EV";
}

echo "== Gateway natives (official linux-x64 npm builds) =="
GW="$ROOT/resources-extra/gateway"
BS3=$(node -e "console.log(require('$GW/node_modules/better-sqlite3/package.json').version)")
SHV=$(node -e "console.log(require('$GW/node_modules/sharp/package.json').version)")
CNV=$(node -e "console.log(require('$GW/node_modules/@napi-rs/canvas/package.json').version)")
XXV=$(node -e "console.log(require('$GW/node_modules/@node-rs/xxhash/package.json').version)")
echo "better-sqlite3@$BS3 sharp@$SHV canvas@$CNV xxhash@$XXV"
GW_TMP=$(mktemp -d)
(cd "$GW_TMP" && npm init -y >/dev/null 2>&1 && npm install --ignore-scripts --no-audit --no-fund \
  "better-sqlite3@$BS3" "sharp@$SHV" "@napi-rs/canvas@$CNV" "@node-rs/xxhash@$XXV" >/dev/null 2>&1)
for pkg in better-sqlite3 sharp @img @napi-rs @node-rs; do
  [ -e "$GW_TMP/node_modules/$pkg" ] || { echo "gateway native $pkg missing after install"; exit 1; }
  rm -rf "$GW/node_modules/$pkg"
  cp -a "$GW_TMP/node_modules/$pkg" "$GW/node_modules/"
done
rm -rf "$GW_TMP"
# Node's libuv loader and the gateway's ESM imports must all resolve.
for dep in better-sqlite3 sharp @napi-rs/canvas @node-rs/xxhash ws undici semver detect-libc; do
  [ -e "$GW/node_modules/$dep" ] || { echo "gateway runtime module $dep missing"; exit 1; }
done
# The gateway entry point is ESM and imports 'ws' — verify it really resolves.
(cd "$GW" && node --input-type=module -e "import('ws'); import('undici'); console.log('gateway ESM deps resolve')")
echo "gateway modules present: $(ls "$GW/node_modules" | tr '\n' ' ')"

echo "== Main-app natives (node-screenshots: official linux-x64-gnu prebuild, N-API = ABI-stable) =="
cd "$ROOT/app"
NSV=$(node -e "console.log(require('./node_modules/node-screenshots/package.json').version)")
echo "node-screenshots@$NSV"
# app/package.json has workspace:* deps, so install the binding in a scratch
# dir and copy the linux-x64-gnu optional dep next to the wrapper.
NS_TMP=$(mktemp -d)
(cd "$NS_TMP" && npm init -y >/dev/null 2>&1 && npm install --no-audit --no-fund "node-screenshots@$NSV" >/dev/null 2>&1)
[ -d "$NS_TMP/node_modules/node-screenshots-linux-x64-gnu" ] || { echo "node-screenshots-linux-x64-gnu missing after install"; exit 1; }
cp -a "$NS_TMP/node_modules/node-screenshots-linux-x64-gnu" "$ROOT/app/node_modules/"
rm -rf "$NS_TMP"
ELECTRON_RUN_AS_NODE=1 "$ROOT/node_modules/electron/dist/electron" -e "require('./node_modules/node-screenshots'); console.log('node-screenshots linux binding OK')"

echo "== Velopack Linux native (velopack ships all-platform natives on npm) =="
cd "$ROOT"
VP_TMP=$(mktemp -d)
(cd "$VP_TMP" && npm init -y >/dev/null 2>&1 && npm install --no-audit --no-fund "velopack@1.2.158" >/dev/null 2>&1)
[ -f "$VP_TMP/node_modules/velopack/lib/native/velopack_nodeffi_linux_x64_gnu.node" ] || { echo "velopack linux native missing after install"; exit 1; }
mkdir -p "$ROOT/resources-extra/velopack-runtime/node_modules/velopack/lib/native"
cp -a "$VP_TMP/node_modules/velopack/lib/native/"*.node "$ROOT/resources-extra/velopack-runtime/node_modules/velopack/lib/native/"
rm -rf "$VP_TMP"
cd "$ROOT"
ELECTRON_RUN_AS_NODE=1 "$ROOT/node_modules/electron/dist/electron" -e "require('$ROOT/resources-extra/velopack-runtime/node_modules/velopack/lib/load.js'); console.log('velopack linux native OK')"

echo "== Native modules installed for Electron $EV =="
