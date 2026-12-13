#!/usr/bin/env bash
# Builds GlowBobbin and assembles a double-clickable .app bundle.
set -euo pipefail

CONFIG="${1:-debug}"
cd "$(dirname "$0")"

echo "Building ($CONFIG)…"
swift build -c "$CONFIG"

BIN="$(swift build -c "$CONFIG" --show-bin-path)/GlowBobbin"
APP="GlowBobbin.app"
CONTENTS="$APP/Contents"

rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
cp "$BIN" "$CONTENTS/MacOS/GlowBobbin"

# App icon (regenerate with tools/make_iconset.sh if missing).
if [ -f "Resources/AppIcon.icns" ]; then
  cp "Resources/AppIcon.icns" "$CONTENTS/Resources/AppIcon.icns"
fi
cp LICENSE NOTICE Resources/JellyfinIcon.png Resources/THIRD_PARTY_NOTICES.md "$CONTENTS/Resources/"

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>            <string>GlowBobbin</string>
    <key>CFBundleDisplayName</key>     <string>GlowBobbin</string>
    <key>CFBundleIdentifier</key>      <string>io.github.elav000.glowbobbin</string>
    <key>CFBundleExecutable</key>      <string>GlowBobbin</string>
    <key>CFBundleIconFile</key>        <string>AppIcon</string>
    <key>CFBundleIconName</key>        <string>AppIcon</string>
    <key>CFBundleVersion</key>         <string>0.1.0</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundlePackageType</key>     <string>APPL</string>
    <key>LSMinimumSystemVersion</key>  <string>13.0</string>
    <key>NSHighResolutionCapable</key> <true/>
    <key>NSPrincipalClass</key>        <string>NSApplication</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Connect to your Jellyfin music server on your private network.</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <!-- Users choose their own Jellyfin endpoint, including private HTTP
             hostnames such as Tailscale MagicDNS (*.ts.net). The local-only
             exception does not cover those hostnames (ATS error -1022). -->
        <key>NSAllowsArbitraryLoads</key><true/>
    </dict>

    <!-- Registers GlowBobbin in Finder's "Open With" for audio, playlists and
         classic skins. Launch Services picks these up once the app is in
         /Applications (or after `lsregister -f GlowBobbin.app`). -->
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>     <string>Audio File</string>
            <key>CFBundleTypeRole</key>     <string>Viewer</string>
            <key>LSHandlerRank</key>        <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.audio</string>
                <string>public.mp3</string>
                <string>public.mpeg-4-audio</string>
                <string>com.apple.m4a-audio</string>
                <string>com.microsoft.waveform-audio</string>
                <string>public.aiff-audio</string>
                <string>org.xiph.flac</string>
                <string>public.aac-audio</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key>     <string>Playlist</string>
            <key>CFBundleTypeRole</key>     <string>Viewer</string>
            <key>LSHandlerRank</key>        <string>Owner</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>m3u</string>
                <string>m3u8</string>
                <string>pls</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key>     <string>Winamp Skin</string>
            <key>CFBundleTypeRole</key>     <string>Viewer</string>
            <key>LSHandlerRank</key>        <string>Owner</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>wsz</string>
                <string>wal</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST

# SwiftPM's executable carries a changing ad hoc code hash. A local, dedicated
# development certificate gives rebuilt bundles the same designated requirement,
# so Keychain can remember access to the Jellyfin token after one approval.
# Other machines and explicit ad hoc builds retain the previous signing path.
DEV_SIGNING_DIR="$HOME/Library/Application Support/GlowBobbin/DevSigning"
DEV_SIGNING_KEYCHAIN="$DEV_SIGNING_DIR/GlowBobbinDevelopment.keychain-db"
if [ "${GLOWBOBBIN_SIGNING_MODE:-}" != "adhoc" ] &&
   [ -f "$DEV_SIGNING_KEYCHAIN" ] && [ -f "$DEV_SIGNING_DIR/keychain-password" ]; then
  read -r dev_signing_password < "$DEV_SIGNING_DIR/keychain-password"
  security unlock-keychain -p "$dev_signing_password" "$DEV_SIGNING_KEYCHAIN"
  codesign --force --deep --sign "GlowBobbin Local Development" \
    --keychain "$DEV_SIGNING_KEYCHAIN" --identifier io.github.elav000.glowbobbin "$APP"
else
  codesign --force --deep --sign - --identifier io.github.elav000.glowbobbin "$APP"
fi
xattr -d com.apple.FinderInfo "$APP" 2>/dev/null || true

echo "Built $APP"
