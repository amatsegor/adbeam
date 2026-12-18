// swift-tools-version: 6.0
import PackageDescription

let swift5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

// The shared part builds on macOS, Linux and Windows: the adb logic, the simulator, fake-adb and the tests.
// Each OS adds its own native UI: SwiftUI here (WirelessADB), GTK4 + libadwaita in linux/.
var products: [Product] = [
    .library(name: "WirelessADBCore", targets: ["WirelessADBCore"]),
    .library(name: "ADBSimulator", targets: ["ADBSimulator"]),
    .executable(name: "fake-adb", targets: ["fake-adb"]),
]
var targets: [Target] = [
    // adb discovery, command running, output parsing and the pairing state machine. No UI.
    .target(name: "WirelessADBCore", swiftSettings: swift5),
    // A simulated adb server with simulated phones on a simulated Wi-Fi network.
    .target(name: "ADBSimulator", dependencies: ["WirelessADBCore"], swiftSettings: swift5),
    // A stand-in `adb` binary backed by the simulator, for trying the app without a phone.
    .executableTarget(name: "fake-adb", dependencies: ["ADBSimulator"], swiftSettings: swift5),
    .testTarget(
        name: "WirelessADBTests",
        dependencies: ["WirelessADBCore", "ADBSimulator"],
        exclude: ["Fixtures"], // golden JSON, read by path (ViewStateTests, ActionTests)
        swiftSettings: swift5
    ),
]

#if os(macOS)
// The SwiftUI app.
products.append(.executable(name: "WirelessADB", targets: ["WirelessADB"]))
targets.append(.executableTarget(name: "WirelessADB", dependencies: ["WirelessADBCore"], swiftSettings: swift5))
#endif

let package = Package(
    name: "WirelessADB",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
