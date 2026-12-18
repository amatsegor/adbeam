#!/bin/sh
# Builds ADBeam in release mode and installs it for the current user:
# ~/.local/bin/adbeam, the app icon and a .desktop entry (so it shows in GNOME's app grid).
set -e
cd "$(dirname "$0")/.."
swift build -c release
BIN="$(swift build -c release --show-bin-path)/wireless-adb"
mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications"
install -m 755 "$BIN" "$HOME/.local/bin/adbeam"
cp -r data/icons "$HOME/.local/share/"
sed "s|^Exec=adbeam|Exec=$HOME/.local/bin/adbeam|" data/dev.local.WirelessADB.desktop \
  > "$HOME/.local/share/applications/dev.local.WirelessADB.desktop"
gtk-update-icon-cache -q -t "$HOME/.local/share/icons/hicolor" 2>/dev/null || true
update-desktop-database -q "$HOME/.local/share/applications" 2>/dev/null || true
echo "Installed: $HOME/.local/bin/adbeam (ADBeam in the app grid)"
