#!/bin/sh
# Builds dist/ADBeam-<version>-<arch>.AppImage for the machine's architecture (run it on Linux).
# Inside: ADBeam with the Swift runtime and Foundation linked in statically, plus libqrencode. GTK 4 (>= 4.12) and
# libadwaita (>= 1.5) come from the system, like adb itself: Ubuntu 24.04, Debian 13, Fedora 40 or newer.
# Needs: the Swift toolchain, libgtk-4-dev libadwaita-1-dev libqrencode-dev, curl. appimagetool is downloaded once
# into .build/tools (or set APPIMAGETOOL to one you have).
set -e
cd "$(dirname "$0")/.."
ARCH=$(uname -m)
VERSION=$(sed -n 's/^VERSION="\(.*\)"$/\1/p' ../scripts/build-app.sh | head -1)
[ -n "$VERSION" ] || { echo "No VERSION in scripts/build-app.sh" >&2; exit 1; }

swift build -c release --static-swift-stdlib
BIN="$(swift build -c release --static-swift-stdlib --show-bin-path)/wireless-adb"

APPDIR=.build/AppDir
rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/bin" "$APPDIR/usr/lib" "$APPDIR/usr/share/applications"
install -m 755 "$BIN" "$APPDIR/usr/bin/adbeam"
strip "$APPDIR/usr/bin/adbeam"
cp -r data/icons "$APPDIR/usr/share/"
cp data/dev.local.WirelessADB.desktop "$APPDIR/usr/share/applications/"
cp data/dev.local.WirelessADB.desktop "$APPDIR/"
cp data/icons/hicolor/256x256/apps/dev.local.WirelessADB.png "$APPDIR/"
ln -s dev.local.WirelessADB.png "$APPDIR/.DirIcon"

# The one library not every GNOME system has.
QRENCODE=$(ldd "$BIN" | awk '/libqrencode/ { print $3 }')
[ -n "$QRENCODE" ] || { echo "libqrencode not found by ldd" >&2; exit 1; }
cp -L "$QRENCODE" "$APPDIR/usr/lib/"

cat > "$APPDIR/AppRun" <<'EOF'
#!/bin/sh
# Bundled libqrencode first; the app's icon through XDG_DATA_DIRS.
HERE="$(dirname "$(readlink -f "$0")")"
export LD_LIBRARY_PATH="$HERE/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export XDG_DATA_DIRS="$HERE/usr/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
exec "$HERE/usr/bin/adbeam" "$@"
EOF
chmod 755 "$APPDIR/AppRun"

TOOL=${APPIMAGETOOL:-.build/tools/appimagetool-$ARCH.AppImage}
if [ ! -x "$TOOL" ]; then
    mkdir -p "$(dirname "$TOOL")"
    curl -fL -o "$TOOL" "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-$ARCH.AppImage"
    chmod 755 "$TOOL"
fi
mkdir -p dist
OUT="dist/ADBeam-$VERSION-$ARCH.AppImage"
# --appimage-extract-and-run: works without FUSE 2 on the build machine.
ARCH=$ARCH "$TOOL" --appimage-extract-and-run --no-appstream "$APPDIR" "$OUT"
echo "Built $OUT ($(du -h "$OUT" | cut -f1))"
