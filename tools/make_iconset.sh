#!/usr/bin/env bash
# Regenerates Resources/AppIcon.icns from the procedural icon artwork.
set -euo pipefail
cd "$(dirname "$0")/.."

MASTER="$(mktemp -t glowbobbin_icon).png"
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET" Resources

echo "Rendering master artwork…"
swift tools/make_icon.swift "$MASTER"

# name:size pairs for the iconset
render() { sips -Z "$2" "$MASTER" --out "$ICONSET/$1" >/dev/null; }
render icon_16x16.png        16
render icon_16x16@2x.png     32
render icon_32x32.png        32
render icon_32x32@2x.png     64
render icon_128x128.png      128
render icon_128x128@2x.png   256
render icon_256x256.png      256
render icon_256x256@2x.png   512
render icon_512x512.png      512
render icon_512x512@2x.png   1024

iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
cp "$MASTER" Resources/AppIcon.png
echo "Wrote Resources/AppIcon.icns"
