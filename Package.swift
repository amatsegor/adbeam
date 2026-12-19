// swift-tools-version: 6.0
import PackageDescription

let swift5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

// The shared part builds on macOS, Linux and Windows: the adb logic, the simulator, fake-adb and the tests.
// Each OS adds its own native UI: SwiftUI here (WirelessADB), GTK4 + libadwaita in linux/, C# WinUI 3 over the WirelessADBBridge C library in windows/.
var products: [Product] = [
    .library(name: "WirelessADBCore", targets: ["WirelessADBCore"]),
    .library(name: "ADBSimulator", targets: ["ADBSimulator"]),
    .executable(name: "fake-adb", targets: ["fake-adb"]),
    // The C ABI the Windows app (C# + WinUI 3) loads.
    .library(name: "WirelessADBBridge", type: .dynamic, targets: ["WirelessADBBridge"]),
]
var targets: [Target] = [
    // adb discovery, command running, output parsing and the pairing state machine. No UI.
    .target(name: "WirelessADBCore", swiftSettings: swift5),
    // A simulated adb server with simulated phones on a simulated Wi-Fi network.
    .target(name: "ADBSimulator", dependencies: ["WirelessADBCore"], swiftSettings: swift5),
    // A stand-in `adb` binary backed by the simulator, for trying the app without a phone.
    .executableTarget(name: "fake-adb", dependencies: ["ADBSimulator"], swiftSettings: swift5),
    // @_cdecl exports over PairingModel for the Windows app; include/wadb.h is the header.
    .target(
        name: "WirelessADBBridge",
        dependencies: ["WirelessADBCore", .product(name: "QRCodeGenerator", package: "swift-qrcode-generator")],
        exclude: ["include"], swiftSettings: swift5),
    .testTarget(
        name: "WirelessADBTests",
        dependencies: ["WirelessADBCore", "ADBSimulator", "WirelessADBBridge"],
        exclude: ["Fixtures"], // golden JSON, read by path (ViewStateTests, ActionTests)
        swiftSettings: swift5
    ),
]

#if os(Windows)
// Test helper: the tests' throwaway adb scripts are batch files, and Windows only runs .exe files as programs,
// so each gets a copy of this stub as adb.exe, which runs the .cmd next to it.
targets.append(.executableTarget(name: "cmd-shim", path: "Tests/CmdShim", swiftSettings: swift5))
#endif

#if os(macOS)
// The SwiftUI app.
products.append(.executable(name: "WirelessADB", targets: ["WirelessADB"]))
targets.append(.executableTarget(name: "WirelessADB", dependencies: ["WirelessADBCore"], swiftSettings: swift5))
#endif

let package = Package(
    name: "WirelessADB",
    platforms: [.macOS(.v14)],
    products: products,
    // QR modules for the bridge (the Mac app draws its QR code with CoreImage).
    dependencies: [.package(url: "https://github.com/fwcd/swift-qrcode-generator.git", from: "2.0.2")],
    targets: targets
)
