#!/usr/bin/env bash
# Install Linux replacements for the Mach-O sidecar binaries the DMG ships:
#   resources-extra/opencode/opencode   (agent runtime, bun-compiled)
#   resources-extra/opencode/rg         (ripgrep)
#   resources-extra/ffmpeg/ffmpeg,ffprobe (ffmpeg 6.1.x tessus static build)
#
# The main process resolves these under process.resourcesPath, so the Linux
# binaries are dropped into the same relative paths as the macOS ones.
#
# - opencode: pinned by matching the Mach-O's embedded build? Upstream opencode
#   (sst/opencode) publishes official linux-x64 builds. We fetch the latest
#   stable linux-x64 tarball (opencode-linux-x64.tar.gz), extract the `opencode`
#   ELF and verify it runs. Version drift is tolerated: the gateway talks to
#   opencode over its server API, not a pinned ABI.
# - rg: official ripgrep linux-x86_64-musl build from BurntSushi/ripgrep.
# - ffmpeg/ffprobe: official static build (johnvansickle.com). The app calls
#   ffmpeg for canvas/media export; a static 6.1-ish build matches the DMG's
#   ffmpeg 6.1.1-tessus line.
#
# Usage: bash scripts/install-sidecars.sh [version]
# (version arg is accepted for symmetry with the other scripts; upstream pins
# are resolved live so new ports stay current.)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXTRA="$ROOT/resources-extra"
WORK="$ROOT/work/sidecars"
mkdir -p "$WORK"

echo "== opencode (linux-x64) =="
cd "$WORK"
curl -fL "https://github.com/anomalyco/opencode/releases/latest/download/opencode-linux-x64.tar.gz" -o opencode.tgz
tar xzf opencode.tgz
[ -f opencode ] || { echo "opencode binary missing after extract"; ls -la; exit 1; }
mkdir -p "$EXTRA/opencode"
install -m755 opencode "$EXTRA/opencode/opencode"
"$EXTRA/opencode/opencode" --version >/dev/null 2>&1 || "$EXTRA/opencode/opencode" --help >/dev/null 2>&1 || {
  echo "opencode binary does not run"; exit 1;
}
file "$EXTRA/opencode/opencode" | grep -q "ELF 64-bit" || { echo "opencode is not ELF x86-64"; exit 1; }
echo "opencode OK"

echo "== ripgrep (linux x86_64) =="
RG_VER=$(curl -fsL https://api.github.com/repos/BurntSushi/ripgrep/releases/latest | node -e "let d='';process.stdin.on('data',c=>d+=c).on('end',()=>console.log(JSON.parse(d).tag_name))")
echo "ripgrep $RG_VER"
curl -fL "https://github.com/BurntSushi/ripgrep/releases/download/${RG_VER}/ripgrep-${RG_VER}-x86_64-unknown-linux-musl.tar.gz" -o rg.tgz
tar xzf rg.tgz
install -m755 "ripgrep-${RG_VER}-x86_64-unknown-linux-musl/rg" "$EXTRA/opencode/rg"
"$EXTRA/opencode/rg" --version >/dev/null 2>&1 || { echo "rg does not run"; exit 1; }
echo "rg OK"

echo "== ffmpeg/ffprobe (static linux build) =="
cd "$WORK"
curl -fL "https://johnvansickle.com/ffmpeg/releases/ffmpeg-release-amd64-static.tar.xz" -o ffmpeg.tar.xz
tar xf ffmpeg.tar.xz
FF_DIR=$(ls -d ffmpeg-*-amd64-static | head -1)
mkdir -p "$EXTRA/ffmpeg"
install -m755 "$FF_DIR/ffmpeg" "$EXTRA/ffmpeg/ffmpeg"
install -m755 "$FF_DIR/ffprobe" "$EXTRA/ffmpeg/ffprobe"
"$EXTRA/ffmpeg/ffmpeg" -version >/dev/null 2>&1 || { echo "ffmpeg does not run"; exit 1; }
"$EXTRA/ffmpeg/ffprobe" -version >/dev/null 2>&1 || { echo "ffprobe does not run"; exit 1; }
echo "ffmpeg/ffprobe OK"
echo "== Sidecars installed =="
