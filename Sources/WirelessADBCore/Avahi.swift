import Foundation

/// Finding phones through avahi when adb can't: Debian's and Ubuntu's adb package is built without mDNS, and Google
/// publishes no ARM64 Linux platform-tools. avahi (the Linux mDNS daemon, on every GNOME desktop) sees the same
/// `_adb-tls-pairing._tcp` / `_adb-tls-connect._tcp` services; ADBeam lists them itself and still pairs and connects
/// through adb by address (`adb pair ip:port`, `adb connect ip:port`), which needs no mDNS in adb.
/// Used only on Linux (`PairingModel.MdnsFallback.system`); the parsing is plain Swift, tested everywhere.
public enum Avahi {
    public static let browseProgram = "avahi-browse"
    /// What to install when it's missing.
    public static let package = "avahi-utils"

    /// The arguments for one service type: resolve (-r), parsable (-p), dump the cache and exit (-t),
    /// raw service type names (-k).
    public static func browseArguments(_ kind: MdnsService.Kind) -> [String] {
        ["-r", "-p", "-t", "-k", kind.rawValue]
    }

    /// The resolved services in `avahi-browse -rptk` output: one `=` line per service, interface and address family:
    /// `=;eth0;IPv4;adb-R5CT1234-AbCdEf;_adb-tls-connect._tcp;local;Android.local;192.168.1.20;37001;"txt"…`.
    /// One entry per service: its IPv4 address when it has one, else IPv6 (link-local ones get `%interface`).
    public static func parse(_ text: String) -> [MdnsService] {
        var best: [String: (service: MdnsService, ipv4: Bool)] = [:]
        var order: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let fields = raw.split(separator: ";", maxSplits: 9, omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 9, fields[0] == "=",
                  let kind = MdnsService.Kind(rawValue: fields[4]),
                  let port = Int(fields[8]), port > 0 else { continue }
            // Field 2 is the protocol the answer came over, not the address's family: an "IPv4" line can carry an
            // IPv6 address and the other way round, so go by the address itself.
            var host = fields[7]
            guard !host.isEmpty else { continue }
            let ipv4 = !host.contains(":")
            if !ipv4, host.lowercased().hasPrefix("fe80:"), !host.contains("%") { host += "%" + fields[1] }
            let service = MdnsService(name: unescape(fields[3]), kind: kind, host: host, port: port)
            let key = "\(service.name)|\(kind.rawValue)"
            if let existing = best[key] {
                if !existing.ipv4 && ipv4 { best[key] = (service, ipv4) }
            } else {
                best[key] = (service, ipv4)
                order.append(key)
            }
        }
        return order.compactMap { best[$0]?.service }
    }

    /// avahi's escaping in parsable output: `\DDD` is a byte in decimal, `\x` is a literal x.
    static func unescape(_ text: String) -> String {
        var bytes: [UInt8] = []
        var chars = Array(text.utf8)[...]
        while let byte = chars.popFirst() {
            guard byte == UInt8(ascii: "\\"), let next = chars.first else {
                bytes.append(byte)
                continue
            }
            let digits = chars.prefix(3)
            if digits.count == 3, digits.allSatisfy({ (48...57).contains($0) }),
               let value = UInt8(String(decoding: digits, as: UTF8.self)) {
                bytes.append(value)
                chars = chars.dropFirst(3)
            } else {
                bytes.append(next)
                chars = chars.dropFirst()
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// `avahi-browse` on the PATH, else in /usr/bin.
    public static func locate(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let dirs = (environment["PATH"] ?? "").split(separator: ":").map(String.init) + ["/usr/bin"]
        return dirs.map { ADB.path($0, browseProgram) }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Both adb service types, browsed once each. Nil when avahi-browse fails (no avahi-daemon, say);
    /// the reason goes to `failure`.
    public static func browse(path: String, timeout: TimeInterval = 5,
                              failure: (@Sendable (String) -> Void)? = nil) async -> [MdnsService]? {
        async let pairing = ADB.run(path, browseArguments(.pairing), timeout: timeout)
        async let connect = ADB.run(path, browseArguments(.connect), timeout: timeout)
        let results = await [pairing, connect]
        if let failed = results.first(where: { $0.status != 0 }) {
            failure?(failed.output.isEmpty ? "\(browseProgram) failed (\(failed.status))" : failed.output)
            return nil
        }
        return results.flatMap { parse($0.stdout) }
    }
}
