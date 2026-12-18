import Foundation

// What the apps show, worded once for every OS. Each native UI (SwiftUI, GTK, WinUI) only draws it: texts,
// which indicator goes where, which banner is up. OS differences are the `#if os(...)` quirks below.

/// Fixed texts and OS-specific wording.
public enum Wording {
    /// What to call the computer the app runs on ("This Mac isn't paired…").
    #if os(macOS)
    public static let computer = "Mac"
    #elseif os(Windows)
    public static let computer = "PC"
    #else
    public static let computer = "computer"
    #endif

    /// Why pairing failed when the adb server can't reach the phone's network.
    #if os(macOS)
    public static let networkBlocked = "macOS is blocking adb from your local network. Restart the adb server from this app, and click Allow if macOS asks."
    #elseif os(Windows)
    public static let networkBlocked = "adb can't reach the phone on your network. If Windows Defender Firewall asked about adb.exe, allow it on private networks, then restart the adb server from this app."
    #else
    public static let networkBlocked = "adb can't reach the phone on your network. Check that no firewall blocks adb, then restart the adb server from this app."
    #endif

    /// The banner while the adb server can't see or reach phones.
    #if os(macOS)
    public static let networkBlockedBanner = "macOS is blocking the adb server from your local network (Local Network privacy), so it can't see or reach phones. Restart it from this app, and click Allow if macOS asks."
    #else
    public static let networkBlockedBanner = networkBlocked
    #endif

    /// How to install adb, for the "adb wasn't found" banner.
    #if os(macOS)
    public static let installAdb = "brew install android-platform-tools"
    #elseif os(Windows)
    public static let installAdb = "winget install Google.PlatformTools"
    #else
    public static let installAdb = "sudo apt install adb, or your distribution's android-tools package"
    #endif

    /// Where automatic detection looks, for Settings.
    #if os(macOS)
    static let detectionPlaces = "your shell's PATH, then ANDROID_HOME, ~/Library/Android/sdk and Homebrew"
    #elseif os(Windows)
    static let detectionPlaces = "the PATH, then ANDROID_HOME, %LOCALAPPDATA%\\Android\\Sdk, scoop, Chocolatey and winget"
    #else
    static let detectionPlaces = "your shell's PATH, then ANDROID_HOME, ~/Android/Sdk and the usual system folders"
    #endif

    public static let adbSettingsHelp = "You can pick the adb file, or the Android SDK or platform-tools folder. Automatic detection tries \(detectionPlaces). Use the same adb as your terminal: two different adb versions keep restarting each other's server."

    static var scanMinutes: Int64 { PairingModel.discoveryLength.components.seconds / 60 }

    public static let scanForPhones = "Scan for phones"
    public static let scanForPhonesHelp = "Scan the network for phones to pair or connect, all the time. Off: only when you ask, for a few minutes. The Connected list stays live either way."
    public static let notScanning = "Not scanning for phones."
    public static let scanNow = "Scan now"
    public static var scanNowHelp: String { "Scans for phones ready to pair for \(scanMinutes) minutes." }
    public static let stopScanning = "Stop scanning"

    public static let qrTab = "QR code"
    public static let codeTab = "Pairing code"
    public static let showQrCode = "Show QR code"
    public static var showQrCodeHelp: String { "Shows the code and scans for phones for \(scanMinutes) minutes." }
    public static let newCode = "New code"
    public static let pairAnother = "Pair another device"
    public static let copyPayload = "Copy pairing payload"
    public static let waitingForScan = "Waiting for a phone to scan…"
    /// Numbered steps; `**…**` marks bold.
    public static let qrSteps = [
        "On the phone: **Developer options › Wireless debugging**",
        "Tap **Pair device with QR code** and scan this code",
    ]
    public static let codeSteps = [
        "On the phone: **Developer options › Wireless debugging**",
        "Tap **Pair device with pairing code**",
        "Pick the phone below and type the 6-digit code",
    ]
    public static let scanningForPairing = "Scanning for phones ready to pair…"
    public static let codePlaceholder = "6-digit code"
    public static let manualPairing = "Phone not listed? Pair by address"
    public static let manualAddressPlaceholder = "IP:port from the pairing dialog"

    public static let pairTitle = "Pair a new phone"
    public static let connectedTitle = "Connected"
    public static let nearbyTitle = "Nearby"
    public static let noPhones = "No phones yet"
    public static let noPhonesHint = "Pair one on the left, or plug one in with USB debugging on."
    public static let noNearby = "No other phones with Wireless debugging on."
    public static let readingDetails = "Reading details…"
    public static let pairHelp = "Enter the 6-digit code the phone shows"

    public static let chooseAdb = "Choose adb…"
    public static let restartAdbServer = "Restart adb server"
    public static let log = "Log"
    public static let credit = "Made in Ukraine 🇺🇦 Artur Matsehor 2026"
    /// The credit around its flag, for a UI that draws the flag itself: before + " 🇺🇦" + after = `credit`.
    public static let creditBeforeFlag = "Made in Ukraine"
    public static let creditAfterFlag = " Artur Matsehor 2026"

    public static let appName = "ADBeam"
    public static let pair = "Pair"
    /// The short placeholder of the manual code box.
    public static let codeShort = "Code"
    public static let settings = "Settings"
    public static let system = "System"
    public static let battery = "Battery"
    public static let serial = "Serial"
    public static let inUse = "In use"
    public static let useThisAdb = "Use this adb"
    public static let detectAutomatically = "Detect automatically"
    public static let browse = "Browse…"
    public static let apply = "Apply"
    public static let close = "Close"
    /// Settings' "In use" without adb.
    public static let adbNotFound = "not found"
    /// The adb file picker's title.
    #if os(Windows)
    public static let chooseAdbTitle = "Choose adb.exe"
    #else
    public static let chooseAdbTitle = "Choose adb"
    #endif
    /// The adb file picker's message and accept button, where the picker shows them.
    public static let chooseAdbMessage = "Choose the adb program, or the Android SDK or platform-tools folder."
    public static let chooseAdbAccept = "Use"
    /// The accessibility label of the QR code / pairing code switch.
    public static let pairingMethod = "Pairing method"

    /// A step with `**…**` marking bold, split into runs: "Tap **Pair**" → "Tap ", "Pair" (bold).
    public static func stepRuns(_ step: String) -> [ViewState.Run] {
        step.components(separatedBy: "**").enumerated().compactMap { i, text in
            text.isEmpty ? nil : ViewState.Run(text: text, bold: i % 2 == 1)
        }
    }

    /// "6-digit code" fields take digits only, six at most.
    public static func pairingCode(_ typed: String) -> String {
        String(typed.filter(\.isASCII).filter(\.isNumber).prefix(6))
    }
}

// MARK: - Phases

extension PairingModel.Phase {
    /// What goes in front of a phase's line.
    public enum Indicator: Sendable { case none, progress, success, failure }

    public var indicator: Indicator {
        switch self {
        case .idle: .none
        case .waiting, .pairing, .connecting: .progress
        case .done: .success
        case .failed: .failure
        }
    }

    /// The status line, or nil for `.idle`. `waiting` is what to say while waiting.
    public func line(waiting: String) -> String? {
        switch self {
        case .idle: nil
        case .waiting: waiting
        case .pairing(let address): "Pairing with \(address)…"
        case .connecting(let host): "Paired. Connecting to \(host)…"
        case .done(let message), .failed(let message): message
        }
    }
}

// MARK: - Connected phones

extension Phone {
    public enum Health: Sendable { case online, attention }

    /// The status next to the name: "online", "unauthorized", "offline"….
    public var status: (text: String, health: Health) {
        if isOnline { return ("online", .online) }
        if transports.contains(where: { $0.device.state == "unauthorized" }) { return ("unauthorized", .attention) }
        return (transports.first?.device.state ?? "offline", .attention)
    }

    /// "Android 16 · API 36".
    public var systemDescription: String? {
        guard let version = info?.androidVersion else { return nil }
        return "Android \(version)" + (info?.apiLevel.map { " · API \($0)" } ?? "")
    }

    /// The disconnect button's title, or nil when there's no Wi-Fi connection to drop.
    public var disconnectTitle: String? {
        guard wifiTransports.contains(where: { $0.device.isOnline || $0.device.state == "offline" }) else { return nil }
        return transports.contains { $0.link == .usb } ? "Disconnect Wi-Fi" : "Disconnect"
    }

    public var disconnectHelp: String { "adb disconnect \(wifiTransports.map(\.device.serial).joined(separator: " "))" }

    public var connectionsLabel: String { transports.count > 1 ? "Connections" : "Connection" }

    /// Online, but its details (Android version, battery) haven't arrived yet.
    public var isReadingDetails: Bool { info == nil && isOnline }

    /// Plain-language hints for transports that aren't usable.
    public var problems: [String] {
        var out: [String] = []
        let states = Set(transports.map(\.device.state))
        if states.contains("unauthorized") {
            out.append("Unlock the phone and allow USB debugging for this \(Wording.computer) when it asks.")
        }
        if states.contains("offline") && !isOnline {
            out.append("adb lost this phone. Toggle Wireless debugging off and on, or disconnect to clear it.")
        }
        if states.contains("no") || states.contains("no permissions") {
            #if os(Linux)
            out.append("adb isn't allowed to talk to this phone over USB. Add a udev rule for it (the android-sdk-platform-tools-common package has one).")
            #elseif os(Windows)
            out.append("adb isn't allowed to talk to this phone over USB. Install the phone's USB driver.")
            #else
            out.append("adb isn't allowed to talk to this phone over USB.")
            #endif
        }
        return out
    }
}

extension Phone.Transport {
    /// "USB", "Wi-Fi · 192.168.1.20:5555", "Wi-Fi · offline".
    public var label: String {
        var parts = [link.rawValue]
        if let address { parts.append(address) }
        if !device.isOnline { parts.append(device.state) }
        return parts.joined(separator: " · ")
    }
}

extension DeviceInfo {
    public enum BatteryState: Sendable { case charging, normal, low, critical }

    /// How the battery should be colored: green while charging, orange at 30% or less, red at 15% or less.
    public var batteryState: BatteryState? {
        guard let level = batteryLevel else { return nil }
        if isCharging { return .charging }
        if level <= 15 { return .critical }
        if level <= 30 { return .low }
        return .normal
    }
}

// MARK: - Nearby

extension NearbyPhone {
    /// "waiting to pair", "on USB, not on Wi-Fi", "ready to connect".
    public var stateDescription: String {
        switch kind {
        case .waitingToPair: "waiting to pair"
        case .readyToConnect: onUsb ? "on USB, not on Wi-Fi" : "ready to connect"
        }
    }

    /// "192.168.1.20:41234 · ready to connect".
    public var subtitle: String { "\(service.address) · \(stateDescription)" }

    /// "Pair…" opens the code entry; "Connect" runs `adb connect`.
    public var actionTitle: String {
        switch kind {
        case .waitingToPair: "Pair…"
        case .readyToConnect: onUsb ? "Connect Wi-Fi" : "Connect"
        }
    }

    public var actionHelp: String {
        switch kind {
        case .waitingToPair: Wording.pairHelp
        case .readyToConnect: "adb connect \(service.address)"
        }
    }
}

// MARK: - Banner

/// The one problem worth a banner above everything else, most urgent first.
public struct Banner: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        /// Let the user pick adb.
        case chooseAdb
        case restartAdbServer
        /// macOS only: open Privacy & Security › Local Network.
        case openLocalNetworkSettings

        public var title: String {
            switch self {
            case .chooseAdb: Wording.chooseAdb
            case .restartAdbServer: Wording.restartAdbServer
            case .openLocalNetworkSettings: "Open Settings"
            }
        }
    }

    public enum Severity: Sendable { case warning, info }

    public let message: String
    public let action: Action?
    public let severity: Severity
}

extension PairingModel {
    public var banner: Banner? {
        if let problem = adbProblem {
            return Banner(message: problem, action: .chooseAdb, severity: .warning)
        }
        if adbPath == nil {
            return Banner(message: "adb wasn't found. Install Android platform-tools (\(Wording.installAdb)) — the app picks it up by itself — or point it at an adb you already have.",
                          action: .chooseAdb, severity: .warning)
        }
        if appLocalNetworkDenied {
            return Banner(message: "macOS doesn't let \(Wording.appName) use your local network, so neither it nor the adb server it starts can reach phones. Turn \(Wording.appName) on in Privacy & Security › Local Network (if it's already on, remove it with − and reopen the app).",
                          action: .openLocalNetworkSettings, severity: .warning)
        }
        if networkBlocked {
            return Banner(message: Wording.networkBlockedBanner, action: .restartAdbServer, severity: .warning)
        }
        if let problem = mdnsProblem {
            return Banner(message: problem, action: nil, severity: .info)
        }
        return nil
    }

    /// Show "Stop scanning": scanning for a while because the user asked, not because "Scan for phones" is on.
    public var canStopScanning: Bool { !alwaysDiscover && discoveryEnds != nil }

    /// Settings' "In use": the adb path and its version on the next line, or "not found".
    public var adbInUse: String { adbPath.map { "\($0)\n\(adbVersion)" } ?? Wording.adbNotFound }

    /// The footer's line: "adb 37.0.1 · C:\…\adb.exe", or "adb not found".
    public var adbSummary: String {
        adbPath.map { "adb \(adbVersion) · \($0)" } ?? "adb not found"
    }
}
