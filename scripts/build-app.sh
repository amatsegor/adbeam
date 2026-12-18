#!/bin/bash
# Builds "Wireless ADB.app" into ./build. Usage: scripts/build-app.sh [--install]
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Wireless ADB"
BUNDLE_ID="dev.local.wirelessadb"
VERSION="0.3.0"
APP="build/$APP_NAME.app"

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/WirelessADB"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/WirelessADB"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key><string>WirelessADB</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>5</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Wireless ADB finds Android phones on your network that are ready for wireless debugging.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_adb-tls-pairing._tcp</string>
        <string>_adb-tls-connect._tcp</string>
        <string>_adb._tcp</string>
    </array>
</dict>
</plist>
PLIST

if [ -f Resources/AppIcon.icns ]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"
fi

# Signing. macOS remembers privacy permissions (Local Network!) by code signature, and an ad-hoc signature
# changes with every build, so each rebuild would be a new app to it. An Apple-issued certificate keeps the
# app's identity the same across builds. SIGN_IDENTITY overrides the choice; otherwise the first of:
#  1. "Developer ID Application": for other Macs too (notarizable; scripts/package.sh notarizes),
#  2. "Apple Development" (a free Personal Team has one): stable identity, but Gatekeeper still asks
#     on other Macs,
#  3. ad-hoc ("-"): works, but Local Network permission may need granting again after each rebuild.
identity_hash() { security find-identity -v -p codesigning | awk -v k="\"$1" 'index($0, k) { print $2; exit }'; }
if [ -z "${SIGN_IDENTITY:-}" ]; then
    SIGN_IDENTITY="$(identity_hash "Developer ID Application:")"
    [ -n "$SIGN_IDENTITY" ] || SIGN_IDENTITY="$(identity_hash "Apple Development:")"
    [ -n "$SIGN_IDENTITY" ] || SIGN_IDENTITY="-"
fi
SIGNER="$(security find-identity -v -p codesigning | awk -v h="$SIGN_IDENTITY" '$2 == h { sub(/^[^"]*"/, ""); sub(/"$/, ""); print; exit }')"
SIGNER="${SIGNER:-$SIGN_IDENTITY}"
case "$SIGNER" in
    "-") codesign --force --sign - "$APP" ;;
    # Notarization requires the hardened runtime and a secure timestamp.
    "Developer ID Application:"*) codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP" ;;
    *) codesign --force --sign "$SIGN_IDENTITY" "$APP" ;;
esac
codesign --verify --strict "$APP"
echo "Built $APP (signed: $SIGNER)"

if [ "${1:-}" = "--install" ]; then
    rm -rf "/Applications/$APP_NAME.app"
    cp -R "$APP" /Applications/
    echo "Installed to /Applications/$APP_NAME.app"
fi
