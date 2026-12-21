# ADBeam

[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](LICENSE)

A small native app for pairing Android phones for **wireless debugging**, by QR code or 6-digit pairing code, the way Android Studio's *Pair devices using Wi-Fi* dialog does, without starting Android Studio. For macOS, Windows and Linux.

It drives the `adb` you already have, so no extra dependencies are needed.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/mac-dark.png">
    <img src="docs/screenshots/mac-light.png" width="860" alt="ADBeam on macOS: the pairing QR code on the left, connected and nearby phones on the right">
  </picture>
</p>

| Windows | Linux |
|---|---|
| <img src="docs/screenshots/windows.png" alt="ADBeam on Windows 11"> | <img src="docs/screenshots/linux.png" alt="ADBeam on Linux with GNOME"> |

<sub>The phones in the screenshots are simulated: see [Testing without a phone](#testing-without-a-phone).</sub>

## Build and run

Requires macOS 14+, Xcode (or the Swift toolchain) and Android platform-tools (`brew install android-platform-tools`).

```bash
scripts/build-app.sh            # builds build/ADBeam.app (universal, ad-hoc signed)
scripts/build-app.sh --install  # …and copies it to /Applications
```

During development: `swift run WirelessADB`.

### Giving it to other Macs

```bash
scripts/package.sh   # → build/ADBeam-<version>.dmg
```

Without an Apple Developer ID, the app is only ad-hoc signed. It runs on the Mac that built it, but on any other Mac Gatekeeper refuses a downloaded or AirDropped copy ("can't be opened" / "Apple could not verify…"). The DMG then includes *If it won't open.txt* with the one-time fix: try to open it, then click **System Settings › Privacy & Security › Open Anyway**. Or run:

```bash
xattr -dr com.apple.quarantine "/Applications/ADBeam.app"
```

To make it open everywhere with no warnings, sign and notarize it. That needs a paid Apple Developer Program membership:

1. Xcode › Settings › Accounts › Manage Certificates › **+ Developer ID Application**.
2. Once: `xcrun notarytool store-credentials wireless-adb --apple-id <you> --team-id <TEAM>` (it asks for an app-specific password from account.apple.com).
3. `NOTARY_PROFILE=wireless-adb scripts/package.sh`. The script finds the certificate, signs with the hardened runtime, notarizes and staples.

## Using it

On the phone: **Settings › Developer options › Wireless debugging** (phone and Mac on the same Wi-Fi). Then:

- **QR code** tab: tap *Pair device with QR code* on the phone and scan the code in the app.
- **Pairing code** tab: tap *Pair device with pairing code* on the phone. It appears in the list; select it and type the 6-digit code. If it doesn't appear, open *Phone not listed? Pair by address* and enter the IP:port the phone shows.

Once paired, the phone shows up under **Connected phones**, and from then on adb reconnects to it automatically whenever Wireless debugging is on. Each phone gets one row, however many ways adb reaches it. A cable plus Wi-Fi, or a stale offline entry left after toggling Wireless debugging, show as chips on the same row. The row shows the phone's name, Android version and API level, serial number and battery (read with one `adb shell` call when the phone appears, then every 30 s). *Disconnect* drops the Wi-Fi connections; a USB cable stays.

### Finding adb

By default the app uses the adb on your shell `PATH`, then `$ANDROID_HOME` / `$ANDROID_SDK_ROOT`, then `~/Library/Android/sdk`, then Homebrew's. Use the same adb as your terminal; two adbs with different protocol versions keep restarting each other's server.

- **No adb found:** a banner says so, with a **Choose adb…** button. The app also keeps looking, so `brew install android-platform-tools` while it's open just works.
- **Choosing by hand** (banner, or Settings ⌘,): pick the adb file itself, or the Android SDK or `platform-tools` folder. The app checks that it really is adb (`adb version`) before saving it. Otherwise it says why, and keeps the adb it was using.
- **A saved choice that disappears later** (an SDK moved, say): the app says so, falls back to auto-detection, and lists that path.
- **Detect automatically** in Settings forgets the choice.

To see the app as if adb weren't installed: `WIRELESS_ADB_AUTODETECT=0 "/Applications/ADBeam.app/Contents/MacOS/WirelessADB"`.

## How it works

The same protocol Android Studio uses (taken from its `com.android.tools.idea.adb.wireless` classes):

| | Mac | Phone |
|---|---|---|
| QR | shows `WIFI:T:ADB;S:studio-<10 random>;P:<12 random>;;` | scans it, advertises `_adb-tls-pairing._tcp` named `studio-…` |
| | sees that name in `adb mdns services`, runs `adb pair ip:port <password>` | |
| Code | lists other `_adb-tls-pairing._tcp` services | shows a code and advertises `adb-<serial>-<id>` |
| | `adb pair ip:port <code>` | |
| Both | the adb server connects through `_adb-tls-connect._tcp`; if it doesn't within ~5 s, the app runs `adb connect` | |

## Troubleshooting: "macOS is blocking the adb server from your local network"

macOS's **Local Network** permission (System Settings › Privacy & Security › Local Network) is granted per app. The rules, from Apple's [TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy):

- **Allowed automatically:** launchd daemons, anything running as root, and command-line tools started from **Terminal.app or over SSH**, together with whatever they start.
- **Everything else** is attributed to the app that started it. The adb server is a background process, so it gets the permission of whatever app launched it: Android Studio, an IDE's terminal, Warp, iTerm, ADBeam…
- **The permission is tied to the app's code signature.** An ad-hoc signature changes with every build, so macOS may treat each rebuild as a new app. Its switch can show *on* while the new build is still blocked. That's why `build-app.sh` signs with an Apple-issued certificate when there is one (a free Personal Team "Apple Development" certificate is enough here).

When an adb server is blocked, `adb mdns services` lists nothing and `adb pair` fails with `error: protocol fault (couldn't read status message)`. The adb server log (`$TMPDIR/adb.<uid>.log`) says `No route to host`. The app detects this in three ways:

- macOS's own Bonjour sees adb services that adb doesn't, or the server log shows `No route to host` after a failed pair. It then offers **Restart adb server**. The new server is started by ADBeam and runs under its permission.
- macOS denies ADBeam itself. It then offers **Open Settings**. Turn ADBeam on; if it's already on, remove it with − and reopen the app.

adb 37 also prints the same `protocol fault` for a wrong code. The app reads the server log (`Unable to decrypt data`) to tell the two apart.

**Keeping it working:**

- Allow every app you start adb from (IDEs, third-party terminals) in the Local Network list. Or start the server from Terminal.app or from ADBeam.
- To exempt a whole network for every program, regardless of who started adb (macOS 15.5+; needs admin rights and a restart; affects the whole system, so only for networks you trust):

  ```bash
  sudo defaults write com.apple.network.local-network AllowedWiFiLocalNetworkAddresses -array "192.168.0.0/24"
  ```

## Testing without a phone

```bash
swift test
```

The tests don't need a phone or a network. `Sources/ADBSimulator` simulates an adb server plus phones on a Wi-Fi network. It answers `version`, `mdns check|services`, `devices -l`, `pair`, `connect`, `disconnect` and `kill-server` with the same text real adb 37 prints, and writes server-log lines the same way. Its phones can open a pairing-code dialog, scan a QR payload, refuse connections, skip auto-connecting, or sit behind a blocked local network.

- **Parsing**: real `adb mdns services` / `adb devices -l` output, QR payloads, failure diagnosis from real server-log lines.
- **Process runner**: the real `Process` path against throwaway scripts (argument passing, large output, timeouts, missing binary, server-log reading).
- **Flows**: QR and code pairing through `PairingModel` against the simulator, including wrong codes, closed dialogs, the `adb connect` fallback, phones that never connect, the blocked-network diagnosis and its fix, and the polling loop.
- **End to end**: `PairingModel` → `ProcessADB` → the `fake-adb` binary, sharing one simulated world through a state file.

### Clicking through the app with a fake phone

`fake-adb` is a stand-in `adb` binary backed by the same simulator:

```bash
swift build
FAKE=$(swift build --show-bin-path)/fake-adb
"$FAKE" sim add-phone --model Pixel_8
```

In the app's Settings, set the adb path to that `fake-adb` and click Apply. Then play the phone:

```bash
"$FAKE" sim show-code --code 123456          # phone opens "Pair with pairing code"
"$FAKE" sim scan 'WIFI:T:ADB;S:…;P:…;;'      # right-click the app's QR code › Copy pairing payload
"$FAKE" sim network blocked                  # simulate the Local Network problem
"$FAKE" sim status                           # inspect the simulated world
"$FAKE" sim reset
```

## Windows

A C# WinUI 3 app (.NET 10, Windows App SDK, unpackaged) over the same Swift core. It reaches the core through the `WirelessADBBridge` dynamic library, whose C ABI (`Sources/WirelessADBBridge/include/wadb.h`) is the same on every OS: ViewState JSON comes out, Action JSON goes in, and the app drains Swift's main queue on the WinUI UI thread.

Requires Windows 11 (tested on ARM64), the Swift 6.4 toolchain for Windows with Visual Studio 2022 Build Tools (VC tools + Windows 11 SDK), the .NET 10 SDK and Android platform-tools (`winget install Google.PlatformTools`). To run, the app needs the **Windows App Runtime 2** (framework package `Microsoft.WindowsAppRuntime.2`), version **2.7.0 or later**: `winget install Microsoft.WindowsAppRuntime.2` (winget has 2.7.0), or the 2.7 installer for your architecture from [Windows App SDK downloads](https://learn.microsoft.com/windows/apps/windows-app-sdk/downloads) (for example [ARM64](https://aka.ms/windowsappsdk/2.7/2.7.2/windowsappruntimeinstall-arm64.exe) or [x64](https://aka.ms/windowsappsdk/2.7/2.7.2/windowsappruntimeinstall-x64.exe)). Without it, the app shows Windows' "this app needs the Windows App Runtime" prompt with a download link, then exits.

```powershell
powershell -ExecutionPolicy Bypass -File windows\scripts\build.ps1   # -SwiftConfig release for an optimized bridge
windows\App\bin\publish\ADBeam.exe
powershell -ExecutionPolicy Bypass -File windows\scripts\build.ps1 -Portable   # Native AOT zip: windows\dist\ADBeam-<version>-win-arm64.zip
```

The script builds `WirelessADBBridge.dll` with `swift build`, stages it with the Swift runtime DLLs it imports (found with `dumpbin /dependents`, VC++ runtime included) in `windows\App\bin\native\win-arm64\`, then runs `dotnet publish` on `windows\App\ADBeam.csproj`, which takes them in as content. The app references only the WinUI part of Windows App SDK 2.7.0 (`Microsoft.WindowsAppSDK.WinUI`, plus `Microsoft.WindowsAppSDK.Runtime` for the framework dependency) and uses the installed Windows App Runtime, so none of the Windows App SDK ships with it. The app loads the bridge with `LoadLibraryEx(LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR)`, so the Swift DLLs resolve from the bridge's own folder. The development folder `windows\App\bin\publish\` (self-contained .NET, debug bridge) is about 183 MB.

**Release zip.** `build.ps1 -Portable` builds the bridge in release, compiles the app with Native AOT and writes `windows\dist\ADBeam-<version>-win-arm64.zip` (the version comes from `scripts/build-app.sh`): one `ADBeam\` folder with `ADBeam.exe`, `ADBeam.pri` (the XAML), the icon, the Windows App SDK bootstrapper, the bridge and the Swift and VC++ runtimes. Nothing to install besides the Windows App Runtime: unzip anywhere and run `ADBeam.exe`. The zip is about 26 MB, 69 MB unpacked, of which the Swift runtime is about 55 MB (36 MB of that is ICU) and `ADBeam.exe` 8 MB. Native AOT links with MSVC, so it needs the VC tools; the script hands it `link.exe` and the libraries itself (`IlcUseEnvironmentalTools`), since a Build Tools install without the C++ workload has no `vcvarsall` environment. ARM64 only for now: x64 needs the Swift x86_64 Windows platform SDK and its runtime DLLs, the x64 MSVC tools and libraries, and a `swift build --triple x86_64-unknown-windows-msvc` step.

- *First start* takes longer (10 to 20 s in the test VM, Defender scanning the new files); later starts take under a second. Settings stay in `%APPDATA%\ADBeam\settings.json`. To remove the app, delete the folder and that file.
- *Keep the folder together.* `ADBeam.exe` loads its XAML from `ADBeam.pri` next to it. Without that file it closes at start, logging `Cannot locate resource from 'ms-appx:///MainWindow.xaml'`; Windows Error Reporting files that as an APPCRASH in `combase.dll`, code `80004005`. WER re-logs queued reports later, so check the Report Id before you count a crash.
- *SmartScreen.* `ADBeam.exe` isn't signed, so a downloaded copy gets "Windows protected your PC": click **More info**, then **Run anyway**. Or clear the download mark on the zip before extracting it, with Properties › General › **Unblock** or `Unblock-File .\ADBeam-*.zip`. With Smart App Control on, unsigned apps are blocked with no way past it short of turning Smart App Control off; only code signing fixes that.

There's no MSIX or installer.

`ADBeam.exe --use-adb <path>` sets the adb path at start; `--maximized` opens it maximized. `ADBEAM_TRACE=1` logs actions to stdout. To try it without a phone (see [Testing without a phone](#testing-without-a-phone)), point it at the `fake-adb.exe` from the root build, `.build\out\Products\Debug-windows-aarch64\fake-adb.exe`; set `FAKE_ADB_STATE` to the same file for the app and your `fake-adb sim …` commands if they need to share one.

**Windows Defender Firewall.** The first time adb's server starts, Windows asks whether `adb.exe` may communicate. Allow it on Private networks: wireless debugging and mDNS discovery need inbound connections from the phone, and the network profile must be Private. Allowing it creates two inbound Allow rules (Private, TCP and UDP) named `Query User{…}`; dismissing the prompt adds Block rules instead. Check with `Get-NetFirewallRule | ? DisplayName -match adb`, and fix it in Windows Security › Firewall & network protection › Allow an app through firewall, or by removing the Block rules. When adb can't reach the phone, the app shows this hint.

`swift test` at the root runs on Windows too; a small cmd shim (`Tests/CmdShim`) stands in for the tests' throwaway adb scripts, since Windows only runs `.exe` files. The test VM recipe (UTM on an Apple Silicon Mac) is in [windows/vm/README.md](windows/vm/README.md).

## Linux

A native GTK 4 + libadwaita app in Swift (`linux/`, its own SwiftPM package that depends on the root package for `WirelessADBCore`). It calls GTK's and libadwaita's C APIs directly through two system-library targets found with pkg-config (`libadwaita-1`, `libqrencode`), with no Swift GTK binding in between. It draws the shared `ViewState` and sends `PairingModel.Action`s in-process, so every text and rule comes from the core, as on the Mac and on Windows. The QR code is encoded by libqrencode and drawn with Cairo.

Requires GTK ≥ 4.12 and libadwaita ≥ 1.5 (Ubuntu 24.04, Debian 13, Fedora 40 or newer), the Swift 6 toolchain for Linux ([swift.org/install](https://www.swift.org/install/linux/), e.g. with swiftly) and adb.

```bash
sudo apt install libgtk-4-dev libadwaita-1-dev libqrencode-dev pkg-config adb avahi-utils   # Fedora: gtk4-devel libadwaita-devel qrencode-devel android-tools avahi-tools
cd linux
swift run wireless-adb            # --dark / --light to force a style
scripts/install.sh                # release build → ~/.local/bin/adbeam, plus the icon and a .desktop entry for the app grid
```

**AppImage.** `linux/scripts/appimage.sh` (run on Linux) writes `linux/dist/ADBeam-<version>-<arch>.AppImage` for the machine's architecture; the version comes from `scripts/build-app.sh`. It links the Swift runtime and Foundation in statically (`--static-swift-stdlib`) and bundles libqrencode, so the file is about 21 MB. GTK 4 and libadwaita come from the system, so it runs on Ubuntu 24.04, Debian 13, Fedora 40 or newer, not older ones. The first run downloads `appimagetool` into `linux/.build/tools` (set `APPIMAGETOOL` to use your own). Only ARM64 has been built and tried so far; x86_64 needs the same script run on an x86_64 machine.

- *Running it:* `chmod +x ADBeam-*.AppImage`, then open it. AppImages need FUSE 2, which Ubuntu 24.04 doesn't install by default (`sudo apt install libfuse2t64`); without it, run it with `--appimage-extract-and-run`.
- It doesn't add itself to the app grid. `scripts/install.sh` does that for a build from source; for the AppImage, use a tool such as Gear Lever or AppImageLauncher.

- **Settings** live in `$XDG_CONFIG_HOME/ADBeam/settings.json` (`~/.config/ADBeam/settings.json`): the chosen adb, "Scan for phones", phone names.
- **Finding adb**: the login shell's `PATH`, then `ANDROID_HOME` / `ANDROID_SDK_ROOT`, `~/Android/Sdk`, `/usr/bin`, `/usr/lib/android-sdk`, `/opt/android-sdk`, Linuxbrew and `~/.local/bin`.
- **adb without mDNS: avahi steps in.** Debian's and Ubuntu's `adb` package is built without mDNS (`adb mdns check` prints nothing), and Google publishes no ARM64 Linux platform-tools. With such an adb, ADBeam finds phones itself with `avahi-browse` (package `avahi-utils`; it needs `avahi-daemon`, which every GNOME desktop runs). It reads both `_adb-tls-pairing._tcp` and `_adb-tls-connect._tcp` services, so QR pairing, the pairing-code list and Nearby work as usual. Pairing and connecting still go through adb by address (`adb pair ip:port`, `adb connect ip:port`), which needs no mDNS in adb. The adb server can't reconnect to phones by itself then, so after pairing ADBeam runs `adb connect`. Without `avahi-browse`, a banner says to install it. Google's platform-tools (x86_64) have mDNS built in and need none of this.
- **USB** needs udev rules (`android-sdk-platform-tools-common` on Debian/Ubuntu, `android-udev-rules` elsewhere).
- **Main loop.** `PairingModel` is `@MainActor`, and on Linux nothing drains Swift's main dispatch queue while GLib's main loop runs. The app watches libdispatch's main-queue eventfd from GLib (`linux/Sources/WirelessADBGtk/GLib.swift`), the way Foundation's RunLoop does, and redraws from `withObservationTracking`.

To try it without a phone: build the root package (`swift build` at the root), then point the app at `.build/debug/fake-adb` in Settings, or write `{"adbPath": "/path/to/.build/debug/fake-adb"}` into the settings file. Set `FAKE_ADB_STATE` to the same file for the app and for your `fake-adb sim …` commands. `WIRELESS_ADB_AUTODETECT=0` shows the app as if adb weren't installed. Screenshots of the main states against fake-adb are in `linux/screenshots/`.

**In a VM.** Under UTM/QEMU with virtio-gpu (virgl), GTK's default `ngl` renderer draws no symbolic icons; use `GSK_RENDERER=gl` (e.g. in `~/.config/environment.d/gsk.conf`). For mDNS from real phones the VM needs bridged networking. The test VM was Ubuntu 24.04 arm64 under UTM, bridged on the Mac's Wi-Fi.

## Layout

```
Sources/WirelessADBCore   adb discovery, command running, output parsing, PairingModel (no UI)
Sources/WirelessADB       SwiftUI app, Bonjour watcher
Sources/ADBSimulator      simulated adb server + phones
Sources/fake-adb          adb stand-in backed by the simulator
Tests/WirelessADBTests
windows/                  C# WinUI 3 app (App/), build script (scripts/build.ps1), test VM recipe (vm/)
linux/                    GTK 4 + libadwaita app (Sources/WirelessADBGtk), icons and .desktop entry (data/), scripts/install.sh, scripts/appimage.sh
scripts/build-app.sh
scripts/make-icon.swift   draws the icon → Resources/AppIcon.icns (run: swift scripts/make-icon.swift)
```

## License

[MIT + NO CLAUDE License (MITNC-1.0)](LICENSE), © 2026 Artur Matsehor: MIT-style terms for everyone except Anthropic, PBC and its affiliates. It is source-available rather than OSI open source. The license text comes from [the-shop/mitnc](https://github.com/the-shop/mitnc). Third-party dependencies keep their own licenses.
