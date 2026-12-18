import Foundation

/// Result of running one adb command.
public struct CommandResult: Sendable, Equatable {
    public let status: Int32
    public let stdout: String
    public let stderr: String

    public init(status: Int32, stdout: String, stderr: String = "") {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
    }

    public var output: String { (stdout + "\n" + stderr).trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Anything that can execute adb commands: the real binary, or a simulator in tests.
public protocol ADBRunning: Sendable {
    /// Shown in the UI.
    var path: String { get }
    func run(_ args: [String], timeout: TimeInterval) async -> CommandResult
    /// A position in the adb server's log, to read what it logs after this point.
    func serverLogMark() async -> UInt64
    /// What the adb server logged since `mark`. adb's client output hides *why* pairing failed; the server log has it.
    func serverLog(since mark: UInt64) async -> String
}

extension ADBRunning {
    public func serverLogMark() async -> UInt64 { 0 }
    public func serverLog(since mark: UInt64) async -> String { "" }
}

/// Runs a real adb executable.
public struct ProcessADB: ADBRunning {
    public let path: String
    public let logPath: String

    public init(path: String, logPath: String = ProcessADB.defaultServerLogPath()) {
        self.path = path
        self.logPath = logPath
    }

    public func run(_ args: [String], timeout: TimeInterval) async -> CommandResult {
        await ADB.run(path, args, timeout: timeout)
    }

    /// Where the adb server writes its log: `$ANDROID_ADB_LOG_PATH`, else `$TMPDIR/adb.<uid>.log` on macOS and
    /// Linux (`/tmp` when TMPDIR is unset), `%TEMP%\adb.log` on Windows.
    public static func defaultServerLogPath() -> String {
        let env = ProcessInfo.processInfo.environment
        if let p = env["ANDROID_ADB_LOG_PATH"], !p.isEmpty { return p }
        #if os(Windows)
        let tmp = env["TEMP"] ?? env["TMP"] ?? "C:\\Windows\\Temp"
        return tmp.hasSuffix("\\") ? "\(tmp)adb.log" : "\(tmp)\\adb.log"
        #else
        let tmp = env["TMPDIR"].map { $0.hasSuffix("/") ? $0 : $0 + "/" } ?? "/tmp/"
        return "\(tmp)adb.\(getuid()).log"
        #endif
    }

    public func serverLogMark() async -> UInt64 {
        ((try? FileManager.default.attributesOfItem(atPath: logPath))?[.size] as? NSNumber)?.uint64Value ?? 0
    }

    public func serverLog(since mark: UInt64) async -> String {
        guard let handle = FileHandle(forReadingAtPath: logPath) else { return "" }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        // The server may have restarted and truncated its log.
        try? handle.seek(toOffset: mark <= end ? mark : 0)
        return String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    }
}

/// A service the adb server found over mDNS (`adb mdns services`).
public struct MdnsService: Hashable, Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case pairing = "_adb-tls-pairing._tcp"
        case connect = "_adb-tls-connect._tcp"
        case legacy = "_adb._tcp"
    }

    public let name: String
    public let kind: Kind
    public let host: String
    public let port: Int

    public init(name: String, kind: Kind, host: String, port: Int) {
        self.name = name
        self.kind = kind
        self.host = host
        self.port = port
    }

    public var id: String { "\(name)|\(kind.rawValue)|\(host):\(port)" }
    public var address: String { host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)" }

    /// Pairing services opened by a QR code (ours, or Android Studio's) — never shown in the pairing-code list.
    public var isQrSession: Bool { ADB.qrSessionPrefixes.contains { name.hasPrefix($0) } }

    /// For phone-advertised names like `adb-R5CT1234-AbCdEf`, the serial part (`R5CT1234`).
    public var deviceSerialHint: String? {
        guard name.hasPrefix("adb-") else { return nil }
        let parts = name.dropFirst(4).split(separator: "-")
        guard parts.count >= 2 else { return nil }
        return parts.dropLast().joined(separator: "-")
    }
}

/// A device in `adb devices -l`.
public struct ADBDevice: Hashable, Identifiable, Sendable {
    public let serial: String
    public let state: String
    public let model: String?
    public let product: String?

    public init(serial: String, state: String, model: String? = nil, product: String? = nil) {
        self.serial = serial
        self.state = state
        self.model = model
        self.product = product
    }

    public var id: String { serial }
    public var isOnline: Bool { state == "device" }
    public var isWireless: Bool { serial.contains("_adb-tls-connect") || serial.contains(":") }
    public var displayName: String { (model ?? product ?? serial).replacingOccurrences(of: "_", with: " ") }
}

public enum ADB {
    /// Same prefix Android Studio uses for QR pairing sessions.
    public static let qrServicePrefix = "studio-"
    /// QR pairing sessions of tools we know: Android Studio and ours (`studio-`), adb-wifi (`debug-`).
    /// Phones advertise these only after scanning someone's QR code, so they never belong in the pairing-code list.
    public static let qrSessionPrefixes = ["studio-", "debug-"]
    public static let customPathKey = "adbPath"

    // MARK: QR payload

    public static let qrNameAlphabet = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-"
    public static let qrPasswordAlphabet = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!@#$%^&*()-+*/<>{}"

    /// The text Android's "Pair device with QR code" scanner expects.
    public static func qrPayload(serviceName: String, password: String) -> String {
        "WIFI:T:ADB;S:\(serviceName);P:\(password);;"
    }

    /// Inverse of `qrPayload`; what the phone does after scanning.
    public static func parseQrPayload(_ payload: String) -> (serviceName: String, password: String)? {
        guard payload.hasPrefix("WIFI:"), payload.hasSuffix(";;") else { return nil }
        var fields: [String: String] = [:]
        for part in payload.dropFirst(5).dropLast(2).split(separator: ";") {
            let kv = part.split(separator: ":", maxSplits: 1).map(String.init)
            if kv.count == 2 { fields[kv[0]] = kv[1] }
        }
        guard fields["T"] == "ADB", let s = fields["S"], let p = fields["P"] else { return nil }
        return (s, p)
    }

    // MARK: Locating the adb binary

    /// adb's file name on this OS.
    #if os(Windows)
    public static let executableName = "adb.exe"
    static let pathSeparator: Character = ";"
    static let dirSeparator = "\\"
    #else
    public static let executableName = "adb"
    static let pathSeparator: Character = ":"
    static let dirSeparator = "/"
    #endif

    /// `parts` joined with this OS's directory separator.
    public static func path(_ parts: String...) -> String {
        parts.enumerated().map { i, part in
            var p = part
            if i > 0, p.hasPrefix("/") || p.hasPrefix("\\") { p.removeFirst() }
            if i < parts.count - 1, p.hasSuffix("/") || p.hasSuffix("\\") { p.removeLast() }
            return p
        }.joined(separator: dirSeparator)
    }

    /// Places to look for adb, best first. GUI apps don't inherit the shell's PATH, so we ask the login shell
    /// too (macOS and Linux), then look along the PATH the app got, then where SDKs and package managers put it.
    public static func candidatePaths(
        custom: String? = UserDefaults.standard.string(forKey: customPathKey),
        shellPath: () -> String? = adbFromLoginShell,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> [String] {
        var paths: [String] = []
        if let custom, !custom.isEmpty { paths.append(custom) }
        if let fromShell = shellPath() { paths.append(fromShell) }
        for key in ["ANDROID_HOME", "ANDROID_SDK_ROOT"] {
            if let sdk = environment[key] { paths.append(path(sdk, "platform-tools", executableName)) }
        }
        if let pathVariable = environment["PATH"] ?? environment["Path"] {
            paths += pathVariable.split(separator: pathSeparator).map { path(String($0), executableName) }
        }
        paths += wellKnownPaths(environment: environment, home: home)
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
    }

    /// Where Android Studio's SDK and the usual package managers install adb.
    static func wellKnownPaths(environment: [String: String], home: String) -> [String] {
        #if os(Windows)
        let localAppData = environment["LOCALAPPDATA"] ?? path(home, "AppData", "Local")
        let programData = environment["ProgramData"] ?? "C:\\ProgramData"
        return [
            path(localAppData, "Android", "Sdk", "platform-tools", executableName),  // Android Studio
            path(home, "scoop", "shims", executableName),                              // scoop
            path(programData, "chocolatey", "bin", executableName),                    // Chocolatey
            path(localAppData, "Microsoft", "WinGet", "Links", executableName),        // winget
            "C:\\platform-tools\\" + executableName,                                     // unzipped by hand
        ]
        #elseif os(Linux)
        return [
            path(home, "Android", "Sdk", "platform-tools", executableName),  // Android Studio
            "/usr/bin/adb",                                                   // distro package
            "/usr/local/bin/adb",
            "/usr/lib/android-sdk/platform-tools/adb",                        // Debian/Ubuntu android-sdk
            "/opt/android-sdk/platform-tools/adb",                            // Arch android-sdk
            "/home/linuxbrew/.linuxbrew/bin/adb",                             // Homebrew on Linux
            path(home, ".local", "bin", executableName),
        ]
        #else
        return [
            path(home, "Library", "Android", "sdk", "platform-tools", executableName),  // Android Studio
            "/opt/homebrew/bin/adb",                                                      // Homebrew
            "/usr/local/bin/adb",
        ]
        #endif
    }

    public static func locate() -> String? {
        candidatePaths().first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func adbFromLoginShell() -> String? {
        #if os(Windows)
        return nil  // No login shell to ask: the app gets the user's PATH, which candidatePaths searches.
        #else
        #if os(Linux)
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/bash"
        #else
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        #endif
        let p = Process()
        p.executableURL = URL(fileURLWithPath: shell)
        p.arguments = ["-l", "-c", "command -v adb"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try launch(p) } catch { return nil }
        let deadline = Date().addingTimeInterval(3)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { p.terminate(); return nil }
        let path = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n").last ?? ""
        return path.hasPrefix("/") ? path : nil
        #endif
    }

    // MARK: Running commands

    /// Exit status reported when `run` had to kill the command.
    public static let timedOutStatus: Int32 = 15

    /// Starts `p`. On Linux, Foundation's Process starts children with the calling thread's signal mask,
    /// and dispatch's worker threads block nearly every signal: the child (and an adb server it starts)
    /// would then ignore `terminate()`. So start it with nothing blocked.
    static func launch(_ p: Process) throws {
        #if os(Linux)
        var none = sigset_t(), old = sigset_t()
        sigemptyset(&none)
        pthread_sigmask(SIG_SETMASK, &none, &old)
        defer { pthread_sigmask(SIG_SETMASK, &old, nil) }
        #endif
        try p.run()
    }

    public static func run(_ executable: String, _ args: [String], timeout: TimeInterval = 20) async -> CommandResult {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: executable)
                p.arguments = args
                let out = Pipe(), err = Pipe()
                p.standardOutput = out
                p.standardError = err
                p.standardInput = FileHandle.nullDevice
                do { try launch(p) } catch {
                    cont.resume(returning: CommandResult(status: -1, stdout: "", stderr: error.localizedDescription))
                    return
                }
                let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

                var errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async {
                    errData = err.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let outData = out.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                p.waitUntilExit()
                killer.cancel()
                cont.resume(returning: CommandResult(
                    status: p.terminationStatus,
                    stdout: String(decoding: outData, as: UTF8.self),
                    stderr: String(decoding: errData, as: UTF8.self)))
            }
        }
    }

    // MARK: Parsing

    /// Lines look like `adb-R5CT1234-AbCdEf\t_adb-tls-pairing._tcp\t192.168.1.20:37123`.
    public static func parseMdnsServices(_ text: String) -> [MdnsService] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            let fields = raw.split(whereSeparator: { $0 == "\t" || $0 == " " }).map(String.init)
            guard fields.count >= 3 else { return nil }
            let typeField = fields[1].hasSuffix(".") ? String(fields[1].dropLast()) : fields[1]
            guard let kind = MdnsService.Kind(rawValue: typeField) else { return nil }
            let addr = fields[2]
            guard let colon = addr.lastIndex(of: ":"), let port = Int(addr[addr.index(after: colon)...]) else { return nil }
            var host = String(addr[..<colon])
            if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
            guard !host.isEmpty else { return nil }
            return MdnsService(name: fields[0], kind: kind, host: host, port: port)
        }
    }

    /// `adb devices -l` lines look like `serial  device product:x model:Pixel_8 device:shiba transport_id:3`.
    public static func parseDevices(_ text: String) -> [ADBDevice] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            guard !raw.hasPrefix("List of devices"), !raw.hasPrefix("*") else { return nil }
            let fields = raw.split(whereSeparator: \.isWhitespace).map(String.init)
            guard fields.count >= 2 else { return nil }
            var props: [String: String] = [:]
            for f in fields.dropFirst(2) {
                let kv = f.split(separator: ":", maxSplits: 1).map(String.init)
                if kv.count == 2 { props[kv[0]] = kv[1] }
            }
            return ADBDevice(serial: fields[0], state: fields[1], model: props["model"], product: props["product"])
        }
    }
}
