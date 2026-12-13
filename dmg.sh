#!/usr/bin/env bash
# Builds GlowBobbin and packages a drag-to-Applications .dmg installer.
# Finder window styling (background + icon layout) is best-effort: it needs a
# GUI login session, but the DMG installs fine either way via the Applications
# symlink.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="0.1.0"
APP="GlowBobbin.app"
VOL="Install GlowBobbin"
DMG="GlowBobbin-$VERSION.dmg"

STAGING="$(mktemp -d)"
BG="$(mktemp -t glowbobbin_bg).png"
RW="$(mktemp -t glowbobbin_rw).dmg"

echo "Building app…"
./bundle.sh release >/dev/null

echo "Staging disk image contents…"
mkdir -p "$STAGING/.background"
cp -R "$APP" "$STAGING/"
xattr -d com.apple.FinderInfo "$STAGING/$APP" 2>/dev/null || true
codesign --verify --deep --strict "$STAGING/$APP"
ln -s /Applications "$STAGING/Applications"
swift tools/make_dmg_background.swift "$BG" >/dev/null
cp "$BG" "$STAGING/.background/background.png"

echo "Creating writable image…"
rm -f "$RW" "$DMG"
diskutil image create from --format ULFO --volumeName "$VOL" "$STAGING" "$RW" >/dev/null

echo "Mounting…"
DEVICE=$(diskutil image attach "$RW" | awk '/^\/dev\// {print $1; exit}')
MOUNT="/Volumes/$VOL"

# Best-effort Finder window styling.
osascript <<APPLESCRIPT >/dev/null 2>&1 || echo "  (Finder styling skipped — no GUI session)"
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 150, 800, 560}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 128
    set text size of opts to 12
    set background picture of opts to file ".background:background.png"
    set position of item "$APP" of container window to {170, 210}
    set position of item "Applications" of container window to {440, 210}
    update without registering applications
    delay 2
    close
  end tell
end tell
APPLESCRIPT

sync
diskutil eject "$DEVICE" >/dev/null

echo "Compressing…"
diskutil image create from --format UDZO "$RW" "$DMG" >/dev/null
rm -f "$RW"

echo "Built $DMG"
