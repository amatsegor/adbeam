// swift-tools-version: 6.0
import PackageDescription

// ADBeam for Linux: a GTK4 + libadwaita app in Swift, on top of the shared WirelessADBCore.
// GTK and libadwaita are used through their C APIs (system-library targets found with pkg-config).
let package = Package(
    name: "WirelessADBLinux",
    products: [
        .executable(name: "wireless-adb", targets: ["WirelessADBGtk"]),
    ],
    dependencies: [
        // The root package: WirelessADBCore (and fake-adb for trying the app without a phone).
        .package(name: "WirelessADB", path: ".."),
    ],
    targets: [
        .systemLibrary(
            name: "CAdwaita",
            pkgConfig: "libadwaita-1",
            providers: [.apt(["libadwaita-1-dev", "libgtk-4-dev"]), .yum(["libadwaita-devel", "gtk4-devel"])]
        ),
        .systemLibrary(
            name: "CQREncode",
            pkgConfig: "libqrencode",
            providers: [.apt(["libqrencode-dev"]), .yum(["qrencode-devel"])]
        ),
        .executableTarget(
            name: "WirelessADBGtk",
            dependencies: [
                "CAdwaita",
                "CQREncode",
                .product(name: "WirelessADBCore", package: "WirelessADB"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
