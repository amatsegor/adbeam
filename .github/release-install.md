
## Install

| | File | Needs |
|---|---|---|
| **macOS** 14+ | `ADBeam-@VERSION@.dmg` | `brew install android-platform-tools` |
| **Windows 11**, Intel/AMD | `ADBeam-@VERSION@-win-x64.zip` | `winget install Microsoft.WindowsAppRuntime.2 Google.PlatformTools` |
| **Windows 11**, ARM64 | `ADBeam-@VERSION@-win-arm64.zip` | the same |
| **Linux**, Intel/AMD | `ADBeam-@VERSION@-x86_64.AppImage` | GTK 4.12+, libadwaita 1.5+, adb, `avahi-utils` |
| **Linux**, ARM64 | `ADBeam-@VERSION@-aarch64.AppImage` | the same |

The apps aren't signed for distribution, so the first start needs your OK:

- **macOS:** try to open it, then *System Settings › Privacy & Security › Open Anyway*. Allow local network access when asked.
- **Windows:** *More info › Run anyway*. Keep the unzipped folder together.
- **Linux:** `chmod +x` the AppImage first.
