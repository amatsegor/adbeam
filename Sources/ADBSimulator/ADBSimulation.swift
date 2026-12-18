import Foundation
import WirelessADBCore

/// A phone on the simulated network.
public struct SimPhone: Codable, Equatable, Sendable {
    public var serial: String
    public var model: String
    public var host: String
    /// The instance name the phone uses on mDNS, e.g. `adb-R5CT1234-AbCdEf`.
    public var guid: String
    public var connectPort: Int
    public var wirelessDebugging = true
    /// Whether the adb server connects to it on its own after pairing (real adb does, via mDNS).
    public var autoConnect = true
    /// Whether `adb connect` to it works.
    public var acceptsConnect = true
    /// The open "Pair device with QR code / pairing code" dialog, if any.
    public var pairingDialog: PairingDialog?
    public var paired = false
    /// When the adb server will have auto-connected.
    public var autoConnectAt: Date?
    /// Serial the phone is connected under (`adb-…._adb-tls-connect._tcp` or `host:port`), if connected.
    public var connectedAs: String?
    /// Plugged in with a USB cable (and USB debugging allowed): adb lists it under its serial too.
    public var usbConnected = false
    /// Old transports adb still lists as offline (e.g. an `ip:port` from before Wireless debugging was toggled).
    public var staleTransports: [String] = []
    public var manufacturer = "Google"
    public var androidVersion = "16"
    public var apiLevel = "36"
    public var batteryLevel = 80
    /// `dumpsys battery` status: 2 charging, 3 discharging, 4 not charging, 5 full.
    public var batteryStatus = 3
    /// "AC", "USB", "Wireless", "Dock", or nil when on battery.
    public var powerSource: String?
}

public struct PairingDialog: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case qrCode, pairingCode }
    public var kind: Kind
    public var serviceName: String
    public var port: Int
    public var secret: String
}

public enum SimulationError: Error, CustomStringConvertible {
    case noSuchPhone(String)
    case badQrPayload(String)

    public var description: String {
        switch self {
        case .noSuchPhone(let s): "No simulated phone with serial \(s)"
        case .badQrPayload(let p): "Not an ADB pairing QR payload: \(p)"
        }
    }
}

/// A simulated adb server plus simulated phones. `handle` answers adb commands with the same text real adb prints.
public struct ADBSimulation: Codable, Equatable, Sendable {
    public var phones: [SimPhone] = []
    public var mdnsSupported = true
    /// macOS Local Network privacy is keeping the adb server off the LAN: no mDNS, no connections.
    /// A server restart (from an app that has the permission) clears it.
    public var localNetworkBlocked = false
    /// adb's mDNS list leaves out connect services this poll (real adb does that now and then).
    public var mdnsDropsConnectServices = false
    /// What the adb server writes to its log (`$TMPDIR/adb.<uid>.log`).
    public var serverLog: [String] = []
    /// Seconds between a successful pair and the adb server's automatic connection.
    public var autoConnectDelay: TimeInterval = 1.5
    private var nextPort = 37_000

    public init(autoConnectDelay: TimeInterval = 1.5) {
        self.autoConnectDelay = autoConnectDelay
    }

    // MARK: Things a person does on the phone

    @discardableResult
    public mutating func addPhone(serial: String = "R5CT\(Int.random(in: 1000...9999))", model: String = "Pixel_8",
                                  host: String? = nil, autoConnect: Bool = true) -> SimPhone {
        let phone = SimPhone(
            serial: serial,
            model: model,
            host: host ?? "192.168.1.\(20 + phones.count)",
            guid: "adb-\(serial)-\(Self.randomString(6))",
            connectPort: takePort(),
            autoConnect: autoConnect)
        phones.append(phone)
        return phone
    }

    /// Developer options › Wireless debugging › Pair device with pairing code.
    @discardableResult
    public mutating func showPairingCode(serial: String, code: String? = nil) throws -> PairingDialog {
        let i = try index(of: serial)
        let dialog = PairingDialog(kind: .pairingCode, serviceName: phones[i].guid, port: takePort(),
                                   secret: code ?? String(format: "%06d", Int.random(in: 0...999_999)))
        phones[i].wirelessDebugging = true
        phones[i].pairingDialog = dialog
        return dialog
    }

    /// Developer options › Wireless debugging › Pair device with QR code, then scanning `payload`.
    @discardableResult
    public mutating func scanQr(serial: String, payload: String) throws -> PairingDialog {
        let i = try index(of: serial)
        guard let parsed = ADB.parseQrPayload(payload) else { throw SimulationError.badQrPayload(payload) }
        let dialog = PairingDialog(kind: .qrCode, serviceName: parsed.serviceName, port: takePort(), secret: parsed.password)
        phones[i].wirelessDebugging = true
        phones[i].pairingDialog = dialog
        return dialog
    }

    public mutating func closePairingDialog(serial: String) throws {
        phones[try index(of: serial)].pairingDialog = nil
    }

    public mutating func setWirelessDebugging(serial: String, on: Bool) throws {
        let i = try index(of: serial)
        phones[i].wirelessDebugging = on
        if !on {
            phones[i].pairingDialog = nil
            phones[i].connectedAs = nil
        } else if phones[i].paired && phones[i].autoConnect {
            phones[i].autoConnectAt = Date().addingTimeInterval(autoConnectDelay)
        }
    }

    public mutating func update(serial: String, _ change: (inout SimPhone) -> Void) throws {
        change(&phones[try index(of: serial)])
    }

    public func phone(_ serial: String) -> SimPhone? { phones.first { $0.serial == serial } }

    // MARK: adb

    public mutating func handle(_ fullArgs: [String], now: Date = Date()) -> CommandResult {
        tick(now)
        // adb's global options before the command: `-s SERIAL` picks the device.
        var args = fullArgs
        var target: String?
        while args.count >= 2, ["-s", "-H", "-P", "-t"].contains(args[0]) {
            if args[0] == "-s" { target = args[1] }
            args.removeFirst(2)
        }
        switch args.first {
        case "shell":
            return shell(target: target, command: args.dropFirst().joined(separator: " "))
        case "version":
            return ok("Android Debug Bridge version 1.0.41\nVersion 37.0.1-simulated\nInstalled as /simulated/adb\n")
        case "start-server", "kill-server":
            if args.first == "kill-server" {
                localNetworkBlocked = false
                for i in phones.indices where phones[i].connectedAs != nil {
                    phones[i].connectedAs = nil
                    if phones[i].autoConnect { phones[i].autoConnectAt = now.addingTimeInterval(autoConnectDelay) }
                }
            }
            return ok("")
        case "mdns":
            return mdns(Array(args.dropFirst()))
        case "devices":
            return devices()
        case "pair":
            return pair(Array(args.dropFirst()), now: now)
        case "connect":
            return connect(Array(args.dropFirst()))
        case "disconnect":
            return disconnect(Array(args.dropFirst()))
        default:
            return CommandResult(status: 1, stdout: "", stderr: "adb: unknown command \(args.first ?? "")\n")
        }
    }

    /// The adb server's background mDNS auto-connect.
    private mutating func tick(_ now: Date) {
        for i in phones.indices {
            if let at = phones[i].autoConnectAt, at <= now, !localNetworkBlocked {
                phones[i].autoConnectAt = nil
                if phones[i].paired && phones[i].wirelessDebugging && phones[i].connectedAs == nil {
                    phones[i].connectedAs = "\(phones[i].guid)._adb-tls-connect._tcp"
                }
            }
        }
    }

    private func mdns(_ args: [String]) -> CommandResult {
        switch args.first {
        case "check":
            return mdnsSupported
                ? ok("mdns daemon version [Openscreen discovery 0.0.0]\n")
                : ok("ERROR: mdns discovery disabled\n")
        case "services":
            var lines = ["List of discovered mdns services"]
            guard mdnsSupported, !localNetworkBlocked else { return ok(lines.joined(separator: "\n") + "\n") }
            for p in phones where p.wirelessDebugging {
                if let d = p.pairingDialog {
                    lines.append("\(d.serviceName)\t_adb-tls-pairing._tcp\t\(p.host):\(d.port)")
                }
                // Phones advertise the connect service whenever Wireless debugging is on.
                if !mdnsDropsConnectServices { lines.append("\(p.guid)\t_adb-tls-connect._tcp\t\(p.host):\(p.connectPort)") }
            }
            return ok(lines.joined(separator: "\n") + "\n")
        default:
            return CommandResult(status: 1, stdout: "", stderr: "adb: unknown mdns command\n")
        }
    }

    private func devices() -> CommandResult {
        var lines = ["List of devices attached"]
        var transport = 0
        func pad(_ s: String) -> String { s.padding(toLength: max(22, s.count), withPad: " ", startingAt: 0) }
        for p in phones {
            let product = p.model.lowercased()
            if p.usbConnected {
                transport += 1
                lines.append("\(pad(p.serial)) device usb:1-1 product:\(product) model:\(p.model) device:\(product) transport_id:\(transport)")
            }
            if let serial = p.connectedAs {
                transport += 1
                lines.append("\(pad(serial)) device product:\(product) model:\(p.model) device:\(product) transport_id:\(transport)")
            }
            for stale in p.staleTransports {
                transport += 1
                lines.append("\(pad(stale)) offline transport_id:\(transport)") // offline entries carry no model
            }
        }
        return ok(lines.joined(separator: "\n") + "\n\n")
    }

    /// Answers `DeviceInfo.shellCommand` the way a phone does; other commands print nothing.
    private func shell(target: String?, command: String) -> CommandResult {
        let reachable = phones.filter { $0.connectedAs != nil || $0.usbConnected }
        let phone: SimPhone?
        if let target {
            phone = reachable.first { $0.connectedAs == target || ($0.usbConnected && $0.serial == target) }
        } else {
            phone = reachable.count == 1 ? reachable.first : nil
        }
        guard let phone else {
            let message = target.map { "adb: device '\($0)' not found" } ?? "adb: more than one device/emulator"
            return CommandResult(status: 1, stdout: "", stderr: message + "\n")
        }
        guard command.contains("getprop ro.product.manufacturer") else { return ok("") }
        let powered = { (source: String) in phone.powerSource == source ? "true" : "false" }
        return ok([
            phone.manufacturer,
            phone.model.replacingOccurrences(of: "_", with: " "),
            phone.androidVersion,
            phone.apiLevel,
            phone.serial,
            "  AC powered: \(powered("AC"))",
            "  USB powered: \(powered("USB"))",
            "  Wireless powered: \(powered("Wireless"))",
            "  Dock powered: \(powered("Dock"))",
            "  status: \(phone.batteryStatus)",
            "  level: \(phone.batteryLevel)",
        ].joined(separator: "\n") + "\n")
    }

    private mutating func pair(_ args: [String], now: Date) -> CommandResult {
        guard let address = args.first else {
            return CommandResult(status: 1, stdout: "", stderr: "adb: usage: adb pair HOST[:PORT] [PAIRING CODE]\n")
        }
        guard args.count >= 2 else {
            return CommandResult(status: 1, stdout: "Enter pairing code: ", stderr: "adb: No pairing code provided\n")
        }
        // adb 37 prints this for every failure; only the server log says what happened.
        let protocolFault = CommandResult(status: 1, stdout: "", stderr: "error: protocol fault (couldn't read status message): Undefined error: 0\n")
        if localNetworkBlocked {
            serverLog.append("E adb     : pairing_client.cpp:133 Failed to start pairing connection client [failed to connect to '\(address)': No route to host]")
            return protocolFault
        }
        guard let (host, port) = Self.split(address),
              let i = phones.firstIndex(where: { $0.host == host && $0.pairingDialog?.port == port && $0.wirelessDebugging }),
              let dialog = phones[i].pairingDialog else {
            serverLog.append("E adb     : pairing_client.cpp:133 Failed to start pairing connection client [failed to connect to '\(address)': Connection refused]")
            return protocolFault
        }
        guard args[1] == dialog.secret else {
            serverLog.append("E adb     : pairing_auth.cpp:191 Unable to decrypt data")
            serverLog.append("E adb     : pairing_connection.cpp:389 Failed to decrypt")
            return protocolFault
        }
        phones[i].pairingDialog = nil
        phones[i].paired = true
        if phones[i].autoConnect { phones[i].autoConnectAt = now.addingTimeInterval(autoConnectDelay) }
        return ok("Successfully paired to \(address) [guid=\(phones[i].guid)]\n")
    }

    private mutating func connect(_ args: [String]) -> CommandResult {
        guard let address = args.first, let (host, port) = Self.split(address) else {
            return CommandResult(status: 1, stdout: "", stderr: "adb: usage: adb connect HOST[:PORT]\n")
        }
        if localNetworkBlocked {
            return CommandResult(status: 1, stdout: "failed to connect to '\(address)': No route to host\n")
        }
        guard let i = phones.firstIndex(where: { $0.host == host && $0.connectPort == port && $0.wirelessDebugging }),
              phones[i].acceptsConnect else {
            return CommandResult(status: 1, stdout: "failed to connect to '\(address)': Connection refused\n")
        }
        guard phones[i].paired else {
            return CommandResult(status: 1, stdout: "failed to authenticate to \(address)\n")
        }
        if phones[i].connectedAs != nil { return ok("already connected to \(address)\n") }
        phones[i].connectedAs = address
        return ok("connected to \(address)\n")
    }

    private mutating func disconnect(_ args: [String]) -> CommandResult {
        guard let serial = args.first else {
            for i in phones.indices { phones[i].connectedAs = nil }
            return ok("disconnected everything\n")
        }
        if let i = phones.firstIndex(where: { $0.staleTransports.contains(serial) }) {
            phones[i].staleTransports.removeAll { $0 == serial }
            return ok("disconnected \(serial)\n")
        }
        guard let i = phones.firstIndex(where: { $0.connectedAs == serial }) else {
            return CommandResult(status: 1, stdout: "", stderr: "error: no such device '\(serial)'\n")
        }
        phones[i].connectedAs = nil
        phones[i].autoConnectAt = nil
        return ok("disconnected \(serial)\n")
    }

    // MARK: Helpers

    private func ok(_ s: String) -> CommandResult { CommandResult(status: 0, stdout: s) }

    private func index(of serial: String) throws -> Int {
        guard let i = phones.firstIndex(where: { $0.serial == serial }) else { throw SimulationError.noSuchPhone(serial) }
        return i
    }

    private mutating func takePort() -> Int {
        nextPort += 1
        return nextPort
    }

    private static func split(_ address: String) -> (String, Int)? {
        guard let colon = address.lastIndex(of: ":"), let port = Int(address[address.index(after: colon)...]) else { return nil }
        var host = String(address[..<colon])
        if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        return (host, port)
    }

    private static func randomString(_ n: Int) -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return String((0..<n).map { _ in chars.randomElement()! })
    }
}
