#!/usr/bin/env bash
# Port the official MiniMax Design macOS DMG into a Linux-ready layout:
#   app/              the Electron app dir (app.asar unpacked to files,
#                     staged as the electron-builder app)
#   resources-extra/  Resources dirs referenced via process.resourcesPath
#                     (opencode, gateway, ffmpeg, agent-profiles, bundled-plugins,
#                     bundled-connector-skills, project-templates, conf, mcp-tools,
#                     mcp-tools-v3, clip-studio-export, app-resources)
#
# Usage: bash scripts/port-app-dir.sh <upstream-version>
#   e.g. bash scripts/port-app-dir.sh 4.0.18
#   or:  DMG_PATH=/path/to/MiniMax\ Design-4.0.18-x64.dmg bash scripts/port-app-dir.sh 4.0.18
#
# Upstream source: MiniMax CDN
#   https://file.cdn.minimax.io/public/minimax-hub/release/overseas/MiniMax%20Design-<version>-x64.dmg
# (same host as the app's own updateBaseUrl; byte-identical to the manual DMG).
#
# Why the symlink dance? 7zz refuses pnpm-style symlinks ("dangerous link path")
# while still extracting the real files — same handling as open-design-to-linux.
set -euo pipefail

VERSION="${1:?usage: port-app-dir.sh <version>}"
CDN_BASE="${CDN_BASE:-https://file.cdn.minimax.io/public/minimax-hub/release/overseas}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$ROOT/work"
APP_DIR="$ROOT/app"
EXTRA="$ROOT/resources-extra"

echo "== MiniMax Design $VERSION: fetching official DMG =="
mkdir -p "$WORK"
DMG_NAME="MiniMax Design-${VERSION}-x64.dmg"
DMG_URL="${CDN_BASE}/MiniMax%20Design-${VERSION}-x64.dmg"
F="$WORK/${DMG_NAME}"
if [ -n "${DMG_PATH:-}" ]; then
  echo "Using local DMG: $DMG_PATH"
  cp -f "$DMG_PATH" "$F"
elif [ -s "$F" ]; then
  echo "Reusing cached DMG: $F"
else
  curl -fL "$DMG_URL" -o "$F"
fi
ls -lh "$F"

echo "== Extracting DMG (7zz >= 26, APFS-aware; tolerating skipped dangerous links) =="
rm -rf "$WORK/extract" && mkdir -p "$WORK/extract"
set +e
7z x -y "$F" -o"$WORK/extract" >"$WORK/extraction.log" 2>&1
R7Z=$?
set -e
grep -a "Dangerous link path was ignored" "$WORK/extraction.log" | while IFS= read -r line; do
  rest="${line#*Dangerous link path was ignored : }"
  path="${rest%% : *}"
  target="${rest#* : }"
  mkdir -p "$(dirname "$WORK/extract/$path")"
  ln -sfn "$target" "$WORK/extract/$path"
  echo "relaunched symlink: $path -> $target"
done

APP_SRC=$(find "$WORK/extract" -maxdepth 2 -name "MiniMax Design.app" -type d | head -1)
[ -n "$APP_SRC" ] || { echo "MiniMax Design.app not found in DMG"; tail -5 "$WORK/extraction.log"; exit 1; }
RSRC="$APP_SRC/Contents/Resources"

echo "== Detecting bundled Electron version =="
ELECTRON_FRAMEWORK="$APP_SRC/Contents/Frameworks/Electron Framework.framework/Electron Framework"
EV=$(grep -aoE 'Electron/[0-9]+\.[0-9]+\.[0-9]+' "$ELECTRON_FRAMEWORK" | head -n1 | cut -d/ -f2)
[ -n "$EV" ] || EV="45.2.1"
echo "$EV" > "$WORK/electron-version.txt"
echo "Bundled Electron: $EV"

echo "== Staging app dir (unpacking app.asar) =="
rm -rf "$APP_DIR" "$EXTRA"
mkdir -p "$APP_DIR" "$EXTRA"
# Unpack the packed main app so native modules can be rebuilt for Linux.
npx --yes @electron/asar@latest extract "$RSRC/app.asar" "$APP_DIR"
# Drop symlink-style junk + macOS code-signature sidecars.
find "$APP_DIR" -name '*.node' -o -name '*.dylib' | head -0 >/dev/null 2>&1 || true

echo "== Staging Resources referenced by process.resourcesPath =="
for item in opencode gateway ffmpeg agent-profiles bundled-plugins bundled-connector-skills project-templates conf mcp-tools mcp-tools-v3 clip-studio-export app-resources velopack-runtime; do
  if [ -e "$RSRC/$item" ]; then
    cp -a "$RSRC/$item" "$EXTRA/$item"
  fi
done
# protocol / deep-link config + icons that the Linux build reuses
[ -f "$RSRC/icon.icns" ] && cp -a "$RSRC/icon.icns" "$EXTRA/icon.icns" || true

echo "== Stripping Mach-O darwin binaries from ported resources =="
find "$EXTRA" -type f -exec sh -c 'LC_ALL=C file -b "$1" | grep -q "Mach-O" && rm -f "$1" && echo "dropped Mach-O: $1"' _ {} \; || true

# Drop APFS extended-attribute junk files 7zz materializes as `name:attr`.
find "$APP_DIR" "$EXTRA" -type f -name '*:*' -delete 2>/dev/null || true

echo "== Pruning macOS-only native components =="
cd "$APP_DIR"
rm -rf node_modules/node-screenshots-darwin-x64 node_modules/node-screenshots-darwin-arm64 2>/dev/null || true
rm -rf node_modules/fsevents node_modules/.pnpm 2>/dev/null || true
cd "$EXTRA"
rm -rf gateway/node_modules/@img/sharp-darwin-x64 gateway/node_modules/@img/sharp-libvips-darwin-x64 \
       gateway/node_modules/@img/sharp-darwin-arm64 gateway/node_modules/@img/sharp-libvips-darwin-arm64 \
       gateway/node_modules/@napi-rs/canvas-darwin-x64 gateway/node_modules/@napi-rs/canvas-darwin-arm64 \
       gateway/node_modules/@node-rs/xxhash-darwin-x64 gateway/node_modules/@node-rs/xxhash-darwin-arm64 \
       gateway/node_modules/better-sqlite3/prebuilds/darwin-*.node \
       gateway/node_modules/better-sqlite3/build 2>/dev/null || true
rm -rf velopack-runtime/node_modules/velopack/lib/native/velopack_nodeffi_osx.node 2>/dev/null || true

echo "== Patching package.json for Linux packaging =="
node - "$APP_DIR/package.json" <<'EOF'
const fs = require('fs');
const pkgPath = process.argv[2];
const pkg = JSON.parse(fs.readFileSync(pkgPath, 'utf8'));
pkg.name = 'minimax-design';
pkg.author = { name: 'MiniMax Design Linux port (seelvupledevelop)', email: 'seelvupledevelop@users.noreply.github.com' };
pkg.homepage = 'https://github.com/seelvupledevelop/minimax-design-to-linux#readme';
pkg.repository = { type: 'git', url: 'https://github.com/seelvupledevelop/minimax-design-to-linux.git' };
pkg.description = pkg.description || 'MiniMax Design — Linux build from the official macOS package';
if (pkg.optionalDependencies) delete pkg.optionalDependencies.fsevents;
fs.writeFileSync('package.json', JSON.stringify(pkg, null, 2));
EOF

echo "== Disabling VeloPack updater on Linux (VeloPack only supports AppImage installs) =="
# VeloPack's Linux locator requires an AppImage layout (exe under usr/bin +
# $APPIMAGE); a deb install to /opt can never be "properly installed" and
# logging that error is noise. Same posture as open-design-to-linux: no
# self-update on Linux, new versions come from this repo's releases.
node - "$APP_DIR/out/main/index.js" <<'EOF'
const fs = require('fs');
const p = process.argv[2];
let src = fs.readFileSync(p, 'utf8');
const before = 'function isVelopackUpdaterRuntime(env=process.env){return env.HILO_UPDATE_BACKEND===VELOPACK_BACKEND}';
const after = 'function isVelopackUpdaterRuntime(env=process.env){if(process.platform===`linux`)return!1;return env.HILO_UPDATE_BACKEND===VELOPACK_BACKEND}';
if (!src.includes(before)) { console.error('Expected isVelopackUpdaterRuntime source not found — upstream code changed'); process.exit(1); }
src = src.replace(before, after);
fs.writeFileSync(p, src);
console.log('patched isVelopackUpdaterRuntime for linux');
EOF

echo "== (native modules are installed separately by scripts/install-native-modules.sh)"
echo "== (sidecars are installed separately by scripts/install-sidecars.sh)"

echo "== Validating ported layout =="
[ -f "$APP_DIR/package.json" ] && [ -f "$APP_DIR/out/main/index.js" ]
[ -d "$APP_DIR/node_modules" ]
[ -d "$EXTRA/gateway/node_modules/better-sqlite3" ] && [ -d "$EXTRA/gateway/node_modules/sharp" ]
echo "Layout OK"

echo "== Port complete =="
echo "Electron: $EV (work/electron-version.txt)"
