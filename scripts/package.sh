#!/bin/bash
# Builds build/Wireless-ADB-<version>.dmg to hand to other Macs. Usage: scripts/package.sh
#
# How well it opens elsewhere depends on what this Mac has:
#  - A "Developer ID Application" certificate in the keychain (paid Apple Developer Program):
#    the app and dmg are signed with it.
#  - Plus NOTARY_PROFILE=<name>, saved once with `xcrun notarytool store-credentials <name>`:
#    the dmg is notarized by Apple and stapled. It then opens on any Mac with no warnings.
#  - Neither: the app is signed with "Apple Development" (or ad-hoc), which Gatekeeper on other Macs
#    doesn't accept, so the dmg includes "If it won't open.txt" with the one-time steps.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Wireless ADB"
# Developer ID, if there is one, signs the dmg too; build-app.sh picks the app's identity the same way
# (else Apple Development, else ad-hoc).
IDENTITY="$(security find-identity -v -p codesigning | awk 'index($0, "\"Developer ID Application:") { print $2; exit }')"
IDENTITY="${IDENTITY:--}"

scripts/build-app.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "build/$APP_NAME.app/Contents/Info.plist")
DMG="build/Wireless-ADB-$VERSION.dmg"

STAGE="build/dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
ditto "build/$APP_NAME.app" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"

if [ "$IDENTITY" = "-" ]; then
    cat > "$STAGE/If it won't open.txt" <<'TXT'
Wireless ADB isn't signed with an Apple Developer ID, so the first time
macOS refuses to open it ("can't be opened" / "Apple could not verify…").
That's expected; approve it once:

1. Drag Wireless ADB to Applications and try to open it (it will refuse).
2. Open System Settings › Privacy & Security, scroll down to
   "Wireless ADB was blocked…" and click Open Anyway, then confirm.

Or, in Terminal:
   xattr -dr com.apple.quarantine "/Applications/Wireless ADB.app"

After that it opens normally.
TXT
fi

hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"
rm -rf "$STAGE"

if [ "$IDENTITY" != "-" ]; then
    codesign --force --timestamp --sign "$IDENTITY" "$DMG"
    if [ -n "${NOTARY_PROFILE:-}" ]; then
        echo "Notarizing (usually a few minutes)…"
        xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG"
    else
        echo "Signed but not notarized: set NOTARY_PROFILE to notarize (see the top of this script)."
    fi
fi

echo "Built $DMG ($([ "$IDENTITY" = "-" ] && echo "not notarizable: no Developer ID" || echo "Developer ID"))"
spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1 | sed 's/^/Gatekeeper: /' || true
