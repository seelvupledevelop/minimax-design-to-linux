#!/usr/bin/env bash
# Register the minimax-hub:// deep-link handler for an UNPACKED build of
# MiniMax Design (packages/linux-unpacked), so that after signing in on
# design.minimax.io the browser can hand the session back to the app.
#
# The .deb install ships a desktop entry with this handler already; the
# AppImage and unpacked builds do not register it themselves. Without it,
# Electron logs "setAsDefaultProtocolClient returned false — Login via
# browser deeplink will NOT work" and the browser shows "No Apps available".
#
# Usage: bash scripts/install-deep-link.sh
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
  if [ -x "$dir/minimax-design" ] && [ -f "$dir/resources/mcp-tools/dist/main.js" ]; then
    APP_DIR="$dir"
    break
  fi
done

if [ -z "$APP_DIR" ]; then
  echo "install-deep-link: cannot find MiniMax Design (no minimax-design binary + resources)" >&2
  echo "  looked in: ${CANDIDATES[*]}" >&2
  echo "  install the .deb, or set MINIMAX_DESIGN_HOME to the app directory" >&2
  exit 1
fi

BIN="$APP_DIR/minimax-design"
ICON_FILE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/packaging/icon.png"
ICON_LINE="Icon=application-x-executable"
[ -f "$ICON_FILE" ] && ICON_LINE="Icon=$ICON_FILE"

APPS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
mkdir -p "$APPS_DIR"

cat > "$APPS_DIR/minimax-design.desktop" <<EOF
[Desktop Entry]
Name=MiniMax Design
Exec="$BIN" %U
Terminal=false
Type=Application
$ICON_LINE
StartupWMClass=MiniMax Design
Comment=MiniMax Design — browser login returns to the app via minimax-hub://
MimeType=x-scheme-handler/minimax-hub;
Categories=Graphics;
StartupNotify=false
EOF

command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$APPS_DIR" || true
xdg-mime default minimax-design.desktop x-scheme-handler/minimax-hub

echo "app:     $APP_DIR"
echo "handler: $(xdg-mime query default x-scheme-handler/minimax-hub)"
echo "desktop: $APPS_DIR/minimax-design.desktop"
echo
echo "Restart MiniMax Design (or relaunch), then sign in: the browser will"
echo "offer to open MiniMax Design after you log in on design.minimax.io."
