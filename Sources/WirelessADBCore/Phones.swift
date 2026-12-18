import Foundation

/// What a connected phone says about itself (`adb -s SERIAL shell …`, see `DeviceInfo.shellCommand`).
public struct DeviceInfo: Equatable, Sendable {
    public var manufacturer: String?
    public var model: String?
    public var androidVersion: String?
    public var apiLevel: String?
    /// `ro.serialno`: the same phone has it under every adb transport (USB, Wi-Fi, stale entries).
    public var hardwareSerial: String?
    public var batteryLevel: Int?
    /// `dumpsys battery` status: 2 charging, 3 discharging, 4 not charging, 5 full.
    public var batteryStatus: Int?
    /// What it's plugged into: "AC", "USB", "Wireless" or "Dock".
    public var powerSource: String?

    public init(manufacturer: String? = nil, model: String? = nil, androidVersion: String? = nil,
                apiLevel: String? = nil, hardwareSerial: String? = nil, batteryLevel: Int? = nil,
                batteryStatus: Int? = nil, powerSource: String? = nil) {
        self.manufacturer = manufacturer
        self.model = model
        self.androidVersion = androidVersion
        self.apiLevel = apiLevel
        self.hardwareSerial = hardwareSerial
        self.batteryLevel = batteryLevel
        self.batteryStatus = batteryStatus
        self.powerSource = powerSource
    }

    public var isCharging: Bool { batteryStatus == 2 }

    /// One shell round trip for everything; the output is parsed by `parse`.
    public static let shellCommand = "getprop ro.product.manufacturer; getprop ro.product.model; "
        + "getprop ro.build.version.release; getprop ro.build.version.sdk; getprop ro.serialno; "
        + "dumpsys battery | grep -E '^ *(level|status|AC powered|USB powered|Wireless powered|Dock powered):'"

    /// Five getprop lines (possibly empty), then `  key: value` battery lines.
    public static func parse(_ text: String) -> DeviceInfo {
        let lines = text.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
        func prop(_ i: Int) -> String? {
            guard i < lines.count else { return nil }
            let value = lines[i].trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : value
        }
        var info = DeviceInfo(manufacturer: prop(0), model: prop(1), androidVersion: prop(2),
                              apiLevel: prop(3), hardwareSerial: prop(4))
        for line in lines.dropFirst(5) {
            let kv = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard kv.count == 2 else { continue }
            switch kv[0] {
            case "level": info.batteryLevel = Int(kv[1])
            case "status": info.batteryStatus = Int(kv[1])
            case "AC powered", "USB powered", "Wireless powered", "Dock powered":
                if kv[1] == "true", info.powerSource == nil {
                    info.powerSource = String(kv[0].dropLast(" powered".count))
                }
            default: break
            }
        }
        return info
    }
}

/// One physical phone, however many adb transports reach it.
public struct Phone: Identifiable, Equatable, Sendable {
    public enum Link: String, Sendable { case usb = "USB", wifi = "Wi-Fi" }

    public struct Transport: Identifiable, Equatable, Sendable {
        public let device: ADBDevice
        public let link: Link
        /// `ip:port` of a Wi-Fi transport, when known.
        public let address: String?
        public var id: String { device.serial }
    }

    public let id: String
    public let transports: [Transport]
    public let info: DeviceInfo?
    /// The phone's hardware serial, when known.
    public let serialNumber: String?

    public var isOnline: Bool { transports.contains { $0.device.isOnline } }
    public var wifiTransports: [Transport] { transports.filter { $0.link == .wifi } }

    /// "Google Pixel 6", else adb's model name, else the serial.
    public var name: String {
        if let model = info?.model {
            guard let maker = info?.manufacturer, !model.lowercased().hasPrefix(maker.lowercased()) else { return model }
            return maker.prefix(1).uppercased() + maker.dropFirst() + " " + model
        }
        if let model = transports.lazy.compactMap(\.device.model).first {
            return model.replacingOccurrences(of: "_", with: " ")
        }
        return serialNumber ?? transports.first?.device.serial ?? id
    }

    /// Merges the transports adb lists into one entry per phone:
    /// - by hardware serial (`ro.serialno`, from `info`), or the serial inside an mDNS name
    ///   (`adb-<serial>-<id>._adb-tls-connect._tcp`), or the USB serial itself;
    /// - an `ip:port` transport by the mDNS connect service at that address;
    /// - a stale offline transport, which can't be asked anything, into a live phone with the same model and link.
    public static func group(devices: [ADBDevice], info: [String: DeviceInfo], services: [MdnsService]) -> [Phone] {
        let connect = services.filter { $0.kind == .connect }

        func link(_ d: ADBDevice) -> Link { d.isWireless ? .wifi : .usb }

        func address(_ d: ADBDevice) -> String? {
            if d.serial.contains("._adb-tls-connect") {
                let name = String(d.serial.prefix { $0 != "." })
                return connect.first { $0.name == name }?.address
            }
            return d.serial.contains(":") ? d.serial : nil
        }

        func key(_ d: ADBDevice) -> String? {
            if let hw = info[d.serial]?.hardwareSerial { return hw }
            if d.serial.contains("._adb-tls-connect") {
                let name = String(d.serial.prefix { $0 != "." })
                return MdnsService(name: name, kind: .connect, host: "", port: 0).deviceSerialHint
            }
            if let addr = address(d),
               let svc = connect.first(where: { $0.address == addr }) {
                return svc.deviceSerialHint
            }
            return d.isWireless ? nil : d.serial
        }

        var groups: [String: [ADBDevice]] = [:]
        var order: [String] = []
        var loose: [ADBDevice] = []
        for d in devices {
            if let k = key(d) {
                if groups[k] == nil { order.append(k) }
                groups[k, default: []].append(d)
            } else {
                loose.append(d)
            }
        }

        // Stale offline transports can't be asked anything. Fold one into the live phone at the same IP address
        // (an old `ip:port` after the port changed), or failing that with the same model and link,
        // when exactly one phone matches.
        func norm(_ s: String?) -> String? {
            let n = s?.lowercased().filter { $0.isLetter || $0.isNumber }
            return (n?.isEmpty ?? true) ? nil : n
        }
        func host(_ d: ADBDevice) -> String? {
            address(d).flatMap { a in a.lastIndex(of: ":").map { String(a[..<$0]) } }
        }
        func hosts(_ k: String) -> Set<String> {
            Set(groups[k]!.compactMap(host) + connect.filter { $0.deviceSerialHint == k }.map(\.host))
        }
        var unmatched: [ADBDevice] = []
        for d in loose {
            var candidates: [String] = []
            if let h = host(d) { candidates = order.filter { hosts($0).contains(h) } }
            if candidates.isEmpty {
                candidates = order.filter { k in
                    groups[k]!.contains { $0.isOnline && link($0) == link(d) && norm($0.model) != nil && norm($0.model) == norm(d.model) }
                }
            }
            if !d.isOnline, candidates.count == 1 {
                groups[candidates[0]]!.append(d)
            } else {
                unmatched.append(d)
            }
        }

        func phone(id: String, serialNumber: String?, devices: [ADBDevice]) -> Phone {
            // Online first; USB before Wi-Fi; within Wi-Fi, ip:port before mDNS names (disconnects reliably).
            let sorted = devices.sorted { a, b in
                if a.isOnline != b.isOnline { return a.isOnline }
                if link(a) != link(b) { return link(a) == .usb }
                return a.serial.contains(":") && !b.serial.contains(":")
            }
            let details = sorted.lazy.compactMap { info[$0.serial] }.first
            return Phone(id: id,
                         transports: sorted.map { Transport(device: $0, link: link($0), address: address($0)) },
                         info: details,
                         serialNumber: serialNumber ?? details?.hardwareSerial)
        }

        let phones = order.map { phone(id: $0, serialNumber: $0, devices: groups[$0]!) }
            + unmatched.map { phone(id: $0.serial, serialNumber: nil, devices: [$0]) }
        return phones.sorted { a, b in
            if a.isOnline != b.isOnline { return a.isOnline }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}

extension DeviceInfo {
    /// "Android 17 (API 37)".
    public var androidDescription: String? {
        guard let androidVersion else { return nil }
        return "Android \(androidVersion)" + (apiLevel.map { " (API \($0))" } ?? "")
    }

    /// "82%, charging (USB)", "100%, on wireless power", "60%, plugged into a charger", "47%".
    public var batteryDescription: String? {
        guard let level = batteryLevel else { return nil }
        let via: String? = switch powerSource {
        case "AC": "charger"
        case "Wireless": "wireless"
        case "Dock": "dock"
        case let other: other
        }
        if isCharging { return "\(level)%, charging" + (via.map { " (\($0))" } ?? "") }
        switch powerSource {
        case "Wireless": return "\(level)%, on wireless power"
        case "AC": return "\(level)%, plugged into a charger"
        case let source?: return "\(level)%, plugged into \(source == "Dock" ? "a dock" : source)"
        case nil: return "\(level)%"
        }
    }
}
