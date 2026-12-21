<h1><img src="docs/icon.png" width="44" align="absmiddle" alt=""> ADBeam</h1>

[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](LICENSE)

Pair Android phones for **wireless debugging** by QR code or 6-digit code, without opening Android Studio. A small native app for macOS, Windows and Linux that uses the `adb` you already have.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/mac-dark.png">
    <img src="docs/screenshots/mac-light.png" width="100%" alt="ADBeam on macOS: the pairing QR code on the left, connected and nearby phones on the right">
  </picture>
  <br><br>
  <img src="docs/screenshots/windows.png" width="48.5%" alt="ADBeam on Windows 11">
  &nbsp;<img src="docs/screenshots/linux.png" width="48.5%" alt="ADBeam on Linux with GNOME">
  <br>
  <sub>macOS (top), Windows (left) and Linux (right)</sub>
</p>

## Install

Download it from [Releases](https://github.com/amatsegor/adbeam/releases). You also need `adb`.

| | Requires | Get adb | First start |
|---|---|---|---|
| **macOS** | macOS 14+ | `brew install android-platform-tools` | The app isn't notarized: try to open it, then click *System Settings › Privacy & Security › Open Anyway* |
| **Windows** | Windows 11 and `winget install Microsoft.WindowsAppRuntime.2` | `winget install Google.PlatformTools` | The app isn't signed: click *More info › Run anyway*. Keep the unzipped folder together |
| **Linux** | GTK 4.12+ and libadwaita 1.5+ (Ubuntu 24.04, Debian 13, Fedora 40 or newer) | `sudo apt install adb avahi-utils` | `chmod +x` the AppImage. If it doesn't start, install FUSE 2 (`libfuse2t64` on Ubuntu) |

## Use

1. Put the phone and the computer on the same Wi-Fi network.
2. On the phone, open **Settings › Developer options › Wireless debugging**.
3. Pair in one of two ways:
   - **QR code:** tap *Pair device with QR code* and scan the code in ADBeam.
   - **Pairing code:** tap *Pair device with pairing code*, pick the phone in ADBeam and type the 6 digits.

You pair a phone only once. After that it reconnects by itself, or shows up under **Nearby** with a *Connect* button.

## Troubleshooting

- **adb not found, or the wrong one:** choose it in Settings: the `adb` file, or your Android SDK folder. Use the same adb as your terminal, because two different versions keep restarting each other's server.
- **macOS blocks the local network:** ADBeam shows a banner with the fix, *Restart adb server* or *Open Settings*. The permission belongs to whichever app started adb, so allow your IDE and terminal too. [More about this](docs/DEVELOPMENT.md#macos-local-network-permission)
- **Windows finds no phones:** set the network to *Private* and allow `adb.exe` through Windows Firewall.
- **Linux finds no phones:** install `avahi-utils`. The adb packaged by Debian and Ubuntu can't discover phones, so ADBeam uses avahi instead.

## Build

| | Needs | Command |
|---|---|---|
| **macOS** | Xcode or the Swift toolchain | `scripts/build-app.sh --install` |
| **Windows** | Swift 6.4, Visual Studio 2022 Build Tools, .NET 10 SDK | `powershell -ExecutionPolicy Bypass -File windows\scripts\build.ps1 -Portable` |
| **Linux** | Swift 6, `libgtk-4-dev libadwaita-1-dev libqrencode-dev pkg-config` | `linux/scripts/install.sh` |

`swift test` runs the tests; they need no phone. [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) covers how the app works, trying it with simulated phones, and packaging.

## License

[MIT + NO CLAUDE License (MITNC-1.0)](LICENSE), © 2026 Artur Matsehor. It is source-available, with MIT-style terms for everyone except Anthropic, PBC and its affiliates. Third-party dependencies keep their own licenses.
