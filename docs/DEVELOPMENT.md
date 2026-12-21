# Developing ADBeam

- [How it fits together](#how-it-fits-together)
- [Pairing protocol](#pairing-protocol)
- [Trying it without a phone](#trying-it-without-a-phone)
- [macOS](#macos) · [Windows](#windows) · [Linux](#linux)
- [Releasing](#releasing)

## How it fits together

All logic and all texts live in a shared Swift core. Each OS has its own native UI on top, which draws the core's `ViewState` and sends it `Action`s.

```
Sources/WirelessADBCore    finding and running adb, parsing, PairingModel, ViewState, texts
Sources/WirelessADB        macOS app (SwiftUI)
Sources/WirelessADBBridge  C ABI over the core for the Windows app (include/wadb.h): JSON in, JSON out
windows/                   Windows app (C#, WinUI 3), build script, test VM recipe (vm/)
linux/                     Linux app (Swift, GTK 4 + libadwaita), its own SwiftPM package
Sources/ADBSimulator       simulated adb server and phones
Sources/fake-adb           a stand-in adb binary backed by the simulator
Tests/                     tests for the core, the bridge and fake-adb
scripts/                   macOS build and DMG, app icon (make-icon.swift)
```

The version number for every platform is `VERSION` in `scripts/build-app.sh`.

**Finding adb:** the path chosen in Settings, then the shell's `PATH`, `$ANDROID_HOME` / `$ANDROID_SDK_ROOT`, then each OS's usual SDK folders. A chosen path is checked with `adb version` before it is saved; if it disappears later, the app says so and searches again. `WIRELESS_ADB_AUTODETECT=0` runs the app as if adb weren't installed.

## Pairing protocol

The same one Android Studio uses:

| | Computer | Phone |
|---|---|---|
| **QR code** | shows `WIFI:T:ADB;S:studio-<10 random>;P:<12 random>;;` | scans it and advertises `_adb-tls-pairing._tcp` under that `studio-…` name |
| | finds that name in `adb mdns services`, runs `adb pair ip:port <password>` | |
| **Pairing code** | lists the other `_adb-tls-pairing._tcp` services | shows a code and advertises `adb-<serial>-<id>` |
| | runs `adb pair ip:port <code>` | |
| **Then** | the adb server connects over `_adb-tls-connect._tcp`; after about 5 s without a connection, the app runs `adb connect` | |

adb 37 prints `protocol fault (couldn't read status message)` both for a wrong code and for a blocked network. The app reads the adb server log to tell them apart: `Unable to decrypt data` or `No route to host`.

## Trying it without a phone

`fake-adb` answers like the real adb 37, for simulated phones:

```bash
swift build
FAKE=$(swift build --show-bin-path)/fake-adb
"$FAKE" sim add-phone --model Pixel_8
```

Choose that `fake-adb` in the app's Settings, then play the phone:

```bash
"$FAKE" sim show-code --code 123456       # open "Pair device with pairing code"
"$FAKE" sim scan 'WIFI:T:ADB;S:…;P:…;;'   # right-click the app's QR code › Copy pairing payload
"$FAKE" sim network blocked               # simulate the macOS Local Network problem
"$FAKE" sim reset
```

`"$FAKE" sim` lists the rest. Set `FAKE_ADB_STATE` to the same file for the app and these commands to use a separate simulated world.

## macOS

`swift run WirelessADB` runs the app during development. `scripts/build-app.sh` builds a universal `build/ADBeam.app`; `scripts/package.sh` makes the DMG.

### Signing and notarizing

Without a Developer ID, other Macs refuse the app until the user allows it once. The DMG explains how. To avoid that (needs the paid Apple Developer Program):

1. Xcode › Settings › Accounts › Manage Certificates › **+ Developer ID Application**.
2. Once: `xcrun notarytool store-credentials wireless-adb --apple-id <you> --team-id <TEAM>`
3. `NOTARY_PROFILE=wireless-adb scripts/package.sh`

### macOS Local Network permission

macOS grants local network access per app ([TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)):

- The adb server runs under the permission of **whichever app started it**: Android Studio, an IDE's terminal, iTerm, ADBeam. Only Terminal.app, SSH, root and launchd daemons are always allowed.
- The permission is tied to the **code signature**. An ad-hoc signature changes with every build, so the switch can show *on* while a new build is blocked. `build-app.sh` therefore signs with an Apple certificate when there is one; a free "Apple Development" one is enough.

A blocked server lists nothing in `adb mdns services`. The app notices when Bonjour sees phones that adb doesn't, or when the server log says `No route to host`.

To allow a whole network for every program (macOS 15.5+, needs admin rights and a restart; only for networks you trust):

```bash
sudo defaults write com.apple.network.local-network AllowedWiFiLocalNetworkAddresses -array "192.168.0.0/24"
```

## Windows

`windows\scripts\build.ps1` builds for the machine it runs on (ARM64 or x64):

- without options: a development build in `windows\App\bin\publish\`
- with `-Portable`: the release zip in `windows\dist\`, compiled with Native AOT

The zip contains everything except the Windows App Runtime (2.7.0 or later). There is no installer.

- **`ADBeam.pri` must stay next to `ADBeam.exe`.** It holds the compiled XAML. Without it the app closes at start, and Windows logs a crash in `combase.dll`, code `80004005`.
- **Firewall:** dismissing the prompt for `adb.exe` creates Block rules. Find them with `Get-NetFirewallRule | ? DisplayName -match adb`.
- **Smart App Control**, when on, blocks unsigned apps entirely.
- **Settings:** `%APPDATA%\ADBeam\settings.json`
- **Debugging:** `ADBeam.exe --use-adb <path>` sets the adb path; `ADBEAM_TRACE=1` logs actions to stdout.
- **Test VM** on an Apple silicon Mac: [windows/vm/README.md](../windows/vm/README.md)

## Linux

```bash
sudo apt install libgtk-4-dev libadwaita-1-dev libqrencode-dev pkg-config adb avahi-utils
# Fedora: gtk4-devel libadwaita-devel qrencode-devel android-tools avahi-tools
cd linux
swift run wireless-adb     # --dark or --light forces a style
scripts/install.sh         # release build in ~/.local/bin, with an app grid entry
scripts/appimage.sh        # dist/ADBeam-<version>-<arch>.AppImage for this machine's architecture
```

The AppImage includes the Swift runtime and libqrencode, but uses the system's GTK and libadwaita. Build it on the oldest system it should run on (Ubuntu 24.04). Without FUSE 2, run it with `--appimage-extract-and-run`.

- **adb without mDNS:** Debian's and Ubuntu's adb can't discover phones. The app then finds them with `avahi-browse`, and pairs and connects through adb by address.
- **USB** needs udev rules: `android-sdk-platform-tools-common` on Debian and Ubuntu, `android-udev-rules` elsewhere.
- **Settings:** `~/.config/ADBeam/settings.json`
- **Debugging:** `ADBEAM_TRACE=1` logs actions to stdout.
- **Main loop:** GLib's main loop doesn't drain Swift's main queue, so the app does it itself (`linux/Sources/WirelessADBGtk/GLib.swift`).
- **In a VM:** use bridged networking to see real phones. If icons are missing under UTM/QEMU, set `GSK_RENDERER=gl`.

## Releasing

Changes for a version are collected on its branch: `v040` for 0.4.0. `main` is always the last release.

1. **Start the version:** create the branch from `main`, set `VERSION` and raise `CFBundleVersion` in `scripts/build-app.sh`, and add a section for the version to `CHANGELOG.md`. That section becomes the release notes.
2. **Try it (optional):** `gh workflow run release.yml --ref v040` builds and tests every platform without publishing. Get the files with `gh run download`.
3. **Release it:** merge the branch into `main`. GitHub Actions ([release.yml](../.github/workflows/release.yml)) builds every platform and, if everything passes, tags the commit and publishes the release.

A push to `main` that keeps the version number doesn't build anything. If a build fails, nothing is published: rerun the failed jobs, or push a fix to `main`.

**macOS signing.** The app is signed ad-hoc unless the repository has the secrets `MACOS_CERTIFICATE` (a certificate and its private key, exported from Keychain Access as .p12, in base64) and `MACOS_CERTIFICATE_PASSWORD`. With an ad-hoc signature, macOS may ask for local network access again after every update.
