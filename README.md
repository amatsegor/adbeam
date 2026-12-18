# Wireless ADB

A small Mac app for pairing Android phones for **wireless debugging**, by QR code or 6-digit pairing code, the way Android Studio's *Pair devices using Wi-Fi* dialog does, without starting Android Studio.

It drives the `adb` you already have, so no extra dependencies are needed.

## Build and run

Requires macOS 14+, Xcode (or the Swift toolchain) and Android platform-tools (`brew install android-platform-tools`).

```bash
scripts/build-app.sh            # builds build/Wireless ADB.app (universal, ad-hoc signed)
scripts/build-app.sh --install  # …and copies it to /Applications
```

During development: `swift run WirelessADB`.

### Giving it to other Macs

```bash
scripts/package.sh   # → build/Wireless-ADB-<version>.dmg
```

Without an Apple Developer ID, the app is only ad-hoc signed. It runs on the Mac that built it, but on any other Mac Gatekeeper refuses a downloaded or AirDropped copy ("can't be opened" / "Apple could not verify…"). The DMG then includes *If it won't open.txt* with the one-time fix: try to open it, then click **System Settings › Privacy & Security › Open Anyway**. Or run:

```bash
xattr -dr com.apple.quarantine "/Applications/Wireless ADB.app"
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

To see the app as if adb weren't installed: `WIRELESS_ADB_AUTODETECT=0 "/Applications/Wireless ADB.app/Contents/MacOS/WirelessADB"`.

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
- **Everything else** is attributed to the app that started it. The adb server is a background process, so it gets the permission of whatever app launched it: Android Studio, an IDE's terminal, Warp, iTerm, Wireless ADB…
- **The permission is tied to the app's code signature.** An ad-hoc signature changes with every build, so macOS may treat each rebuild as a new app. Its switch can show *on* while the new build is still blocked. That's why `build-app.sh` signs with an Apple-issued certificate when there is one (a free Personal Team "Apple Development" certificate is enough here).

When an adb server is blocked, `adb mdns services` lists nothing and `adb pair` fails with `error: protocol fault (couldn't read status message)`. The adb server log (`$TMPDIR/adb.<uid>.log`) says `No route to host`. The app detects this in three ways:

- macOS's own Bonjour sees adb services that adb doesn't, or the server log shows `No route to host` after a failed pair. It then offers **Restart adb server**. The new server is started by Wireless ADB and runs under its permission.
- macOS denies Wireless ADB itself. It then offers **Open Settings**. Turn Wireless ADB on; if it's already on, remove it with − and reopen the app.

adb 37 also prints the same `protocol fault` for a wrong code. The app reads the server log (`Unable to decrypt data`) to tell the two apart.

**Keeping it working:**

- Allow every app you start adb from (IDEs, third-party terminals) in the Local Network list. Or start the server from Terminal.app or from Wireless ADB.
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

## Layout

```
Sources/WirelessADBCore   adb discovery, command running, output parsing, PairingModel (no UI)
Sources/WirelessADB       SwiftUI app, Bonjour watcher
Sources/ADBSimulator      simulated adb server + phones
Sources/fake-adb          adb stand-in backed by the simulator
Tests/WirelessADBTests
scripts/build-app.sh
scripts/make-icon.swift   draws the icon → Resources/AppIcon.icns (run: swift scripts/make-icon.swift)
```
