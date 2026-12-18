import Foundation
import Observation

/// Drives both pairing flows the way Android Studio does:
/// - QR: publish `WIFI:T:ADB;S:<name>;P:<password>;;`, wait for the phone to advertise `<name>` as an
///   `_adb-tls-pairing._tcp` service, then `adb pair host:port password`.
/// - Pairing code: list the `_adb-tls-pairing._tcp` services phones advertise, then `adb pair host:port 123456`.
/// After pairing, the adb server connects by itself through `_adb-tls-connect._tcp`; if it doesn't, we `adb connect`.
@MainActor
@Observable
public final class PairingModel {
    public enum Phase: Equatable, Sendable {
        case idle
        case waiting
        case pairing(String)
        case connecting(String)
        case done(String)
        case failed(String)

        public var isBusy: Bool {
            switch self {
            case .pairing, .connecting: true
            default: false
            }
        }
    }

    public struct Timing: Sendable {
        /// How often mDNS services and devices are refreshed.
        public var pollInterval: Duration
        /// How often, after pairing, we look for the phone to come online.
        public var connectCheckInterval: Duration
        /// After this many checks without the phone online, run `adb connect` ourselves.
        public var checksBeforeManualConnect: Int
        /// After this many checks, stop waiting for the phone.
        public var connectChecks: Int
        public var pairTimeout: TimeInterval
        /// How long a phone's details (Android version, battery) are kept before asking again.
        public var deviceInfoMaxAge: TimeInterval

        public init(pollInterval: Duration, connectCheckInterval: Duration, checksBeforeManualConnect: Int,
                    connectChecks: Int, pairTimeout: TimeInterval, deviceInfoMaxAge: TimeInterval = 30) {
            self.deviceInfoMaxAge = deviceInfoMaxAge
            self.pollInterval = pollInterval
            self.connectCheckInterval = connectCheckInterval
            self.checksBeforeManualConnect = checksBeforeManualConnect
            self.connectChecks = connectChecks
            self.pairTimeout = pairTimeout
        }

        public static let standard = Timing(pollInterval: .seconds(1), connectCheckInterval: .seconds(1),
                                            checksBeforeManualConnect: 5, connectChecks: 20, pairTimeout: 30)
    }

    /// Finds adb, given the path the user chose (if any).
    public typealias RunnerFactory = @Sendable (_ customPath: String?) -> (any ADBRunning)?

    public nonisolated static let defaultRunnerFactory: RunnerFactory = { custom in
        // WIRELESS_ADB_AUTODETECT=0 turns auto-detection off, to try the app as if adb weren't installed.
        let candidates = ProcessInfo.processInfo.environment["WIRELESS_ADB_AUTODETECT"] == "0"
            ? [custom].compactMap { $0 }
            : ADB.candidatePaths(custom: custom)
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map { ProcessADB(path: $0) }
    }

    // adb
    public private(set) var adbPath: String?
    public private(set) var adbVersion: String = ""
    public private(set) var mdnsProblem: String?
    /// Something is wrong with the adb the user chose.
    public var adbProblem: String? { choiceError ?? staleChoice }
    /// Why the last path the user tried was rejected. Stays until they choose again.
    private var choiceError: String?
    /// The saved choice can't be run any more (found when looking for adb).
    private var staleChoice: String?
    /// macOS is keeping the adb server off the local network (Local Network privacy). Restarting the server
    /// from this app fixes it: the new server runs under this app's permission, which macOS asks for once.
    public private(set) var networkBlocked = false
    /// macOS refuses this app itself local network access (its Local Network switch is off or stale).
    /// Then neither its own Bonjour check nor an adb server it starts can reach phones.
    public private(set) var appLocalNetworkDenied = false

    // QR flow
    public private(set) var qrServiceName = ""
    public private(set) var qrPassword = ""
    public var qrPayload: String { ADB.qrPayload(serviceName: qrServiceName, password: qrPassword) }
    public private(set) var qrPhase: Phase = .waiting

    // Pairing-code flow
    public private(set) var pairingServices: [MdnsService] = []
    public private(set) var codePhase: Phase = .idle
    public private(set) var codeTarget: String?
    /// The pairing service picked in the pairing-code list (also set from Nearby's "Pair…").
    public var selectedPairingService: String?
    public static let manualTarget = "manual"
    /// The digits typed in the selected service's code box and in the manual one, for UIs that send
    /// `Action.editPairingCode` / `.editManualCode` (Action.swift).
    public internal(set) var pairingCodeDraft = ""
    public internal(set) var manualCodeDraft = ""

    // Devices
    /// What `adb devices -l` lists: one entry per transport.
    public private(set) var devices: [ADBDevice] = []
    /// The same, one entry per physical phone, with its details.
    public private(set) var phones: [Phone] = []
    private var deviceInfo: [String: (info: DeviceInfo, fetched: Date)] = [:]
    private var deviceInfoInFlight: Set<String> = []
    private var knownConnectServices: [String: MdnsService] = [:]

    // Nearby
    /// Phones with Wireless debugging on that adb has no Wi-Fi connection to. Only while `isDiscovering`.
    public private(set) var nearby: [NearbyPhone] = []
    /// What "Connect" did for a nearby phone, by `NearbyPhone.id`.
    public private(set) var nearbyStatus: [String: Phase] = [:]
    /// Services seen lately, and for how many polls in a row they've been missing from adb's list
    /// (which drops them now and then): a phone leaves Nearby only after `nearbyMissedPollsToForget`.
    private var nearbySeen: [String: (service: MdnsService, missed: Int)] = [:]
    static let nearbyMissedPollsToForget = 3
    static let knownNamesKey = "knownPhoneNames"
    public private(set) var log: [String] = []

    private var runner: (any ADBRunning)?
    private let makeRunner: RunnerFactory
    private let runnerForPath: @Sendable (String) -> any ADBRunning
    private let defaults: UserDefaults
    private var reportedMissingAdb = false
    private let timing: Timing
    private var allServices: [MdnsService] = []
    /// adb service instance names macOS Bonjour currently sees on the network.
    private var bonjourNames: Set<String> = []
    /// Consecutive polls in which Bonjour saw adb services but adb saw none.
    private var blindPolls = 0
    static let blindPollsBeforeWarning = 4
    private var pollTask: Task<Void, Never>?
    /// Counts `setUp` calls, so a late one can tell it's been overtaken.
    private var setUpGeneration = 0

    /// Lists adb's mDNS services when the adb in use has no mDNS of its own.
    public struct MdnsFallback: Sendable {
        /// For the log: what is doing the looking.
        public let name: String
        /// Nil when the lookup failed (the reason goes to the log).
        public let browse: @Sendable () async -> [MdnsService]?

        public init(name: String, browse: @escaping @Sendable () async -> [MdnsService]?) {
            self.name = name
            self.browse = browse
        }

        /// avahi on Linux, when `avahi-browse` is installed; nothing elsewhere.
        public nonisolated static func system() -> MdnsFallback? {
            #if os(Linux)
            guard let path = Avahi.locate() else { return nil }
            return MdnsFallback(name: path) { await Avahi.browse(path: path) }
            #else
            return nil
            #endif
        }
    }
    private let makeMdnsFallback: @Sendable () -> MdnsFallback?
    /// In use: adb has no mDNS, so phones are found with this instead.
    private var mdnsFallback: MdnsFallback?

    public init(timing: Timing = .standard,
                defaults: UserDefaults = ADB.settings,
                makeRunner: @escaping RunnerFactory = PairingModel.defaultRunnerFactory,
                runnerForPath: @escaping @Sendable (String) -> any ADBRunning = { ProcessADB(path: $0) },
                mdnsFallback: @escaping @Sendable () -> MdnsFallback? = { MdnsFallback.system() }) {
        self.makeMdnsFallback = mdnsFallback
        self.timing = timing
        self.defaults = defaults
        self.makeRunner = makeRunner
        self.runnerForPath = runnerForPath
        newQrSession()
    }

    // MARK: Lifecycle

    /// Finds adb, then keeps refreshing until `stop()`. The device list is always live; looking for phones
    /// to pair (adb's mDNS list, our Bonjour check) only while `isDiscovering`.
    public func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self, timing] in
            await self?.setUp()
            var polls = 0
            while !Task.isCancelled {
                guard let self else { return }
                polls += 1
                // No adb yet: look again now and then, so installing it while the app is open just works.
                if self.adbPath == nil, polls % 5 == 0 { await self.setUp() }
                if let ends = self.discoveryEnds, ContinuousClock.now >= ends {
                    self.discoveryEnds = nil
                    if !self.alwaysDiscover { self.note("Stopped scanning for phones.") }
                }
                await self.refresh()
                try? await Task.sleep(for: timing.pollInterval)
            }
        }
    }

    // MARK: Looking for phones to pair

    nonisolated static let alwaysDiscoverKey = "alwaysDiscoverPairing"
    /// How long `discoverForPairing()` looks for phones while `alwaysDiscover` is off.
    nonisolated public static let discoveryLength: Duration = .seconds(180)

    /// Look for phones to pair all the time. Off: only for a few minutes when asked, and while pairing.
    /// The connected-phones list stays live either way.
    public var alwaysDiscover: Bool {
        get { access(keyPath: \.alwaysDiscover); return defaults.object(forKey: Self.alwaysDiscoverKey) as? Bool ?? true }
        set {
            withMutation(keyPath: \.alwaysDiscover) { defaults.set(newValue, forKey: Self.alwaysDiscoverKey) }
            discoveryEnds = nil
            note(newValue ? "Scanning for phones all the time."
                          : "Scanning for phones only when asked. Connected phones stay live.")
        }
    }
    /// While `alwaysDiscover` is off: looking for phones to pair until then.
    public private(set) var discoveryEnds: ContinuousClock.Instant?

    /// Whether the app looks for phones to pair right now: polls adb's mDNS list, browses Bonjour, and
    /// notices a QR code scan.
    public var isDiscovering: Bool {
        if alwaysDiscover || qrPhase.isBusy || codePhase.isBusy { return true }
        guard let ends = discoveryEnds else { return false }
        return ContinuousClock.now < ends
    }

    /// `alwaysDiscover` is off and the user is about to pair: look for a while, so a scan or a pairing dialog is seen.
    public func discoverForPairing(for length: Duration = PairingModel.discoveryLength) {
        discoveryEnds = ContinuousClock.now + length
        note("Scanning for phones for \(length.components.seconds / 60) min.")
        Task { await refresh() }
    }

    public func stopDiscovering() {
        discoveryEnds = nil
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// The adb the user chose, if any.
    public var customAdbPath: String? {
        defaults.string(forKey: ADB.customPathKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Accepts the adb binary itself, a platform-tools folder, or an Android SDK folder.
    nonisolated public static func resolveAdb(_ path: String) -> String? {
        let fm = FileManager.default
        let expanded = (path.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard !expanded.isEmpty, fm.fileExists(atPath: expanded, isDirectory: &isDirectory) else { return nil }
        if !isDirectory.boolValue { return fm.isExecutableFile(atPath: expanded) ? expanded : nil }
        let base = expanded.hasSuffix("/") ? String(expanded.dropLast()) : expanded
        return [ADB.path(base, ADB.executableName), ADB.path(base, "platform-tools", ADB.executableName)]
            .first { fm.isExecutableFile(atPath: $0) }
    }

    /// Uses the adb at `path` (binary or folder) if it really is adb; otherwise explains why not and changes nothing.
    @discardableResult
    public func useAdb(at path: String) -> Task<Void, Never> {
        Task {
            let trimmed = path.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else {
                await useAutomaticAdb().value
                return
            }
            guard let resolved = Self.resolveAdb(trimmed) else {
                choiceError = "There's no adb at \(trimmed). Choose the adb file, or the Android SDK or platform-tools folder."
                return
            }
            let version = await runnerForPath(resolved).run(["version"], timeout: 10)
            guard version.stdout.contains("Android Debug Bridge") else {
                choiceError = "\(resolved) isn't adb: `adb version` didn't answer like adb does."
                return
            }
            choiceError = nil
            defaults.set(resolved, forKey: ADB.customPathKey)
            await setUp()
        }
    }

    /// Forgets the chosen adb and goes back to finding one automatically.
    @discardableResult
    public func useAutomaticAdb() -> Task<Void, Never> {
        defaults.removeObject(forKey: ADB.customPathKey)
        choiceError = nil
        return Task { await setUp() }
    }

    /// Locates adb, starts its server and checks mDNS support.
    public func setUp() async {
        // A newer setUp (the user chose another adb meanwhile) owns the result: this one stops at its next await,
        // so a slow `adb version` from before can't overwrite what the newer one found.
        setUpGeneration &+= 1
        let generation = setUpGeneration
        let factory = makeRunner
        let custom = customAdbPath
        let found = await Task.detached { factory(custom) }.value
        guard generation == setUpGeneration else { return }
        runner = found
        adbPath = found?.path
        if let custom, found?.path != custom {
            staleChoice = "The adb you chose (\(custom)) can't be run any more."
                + (found.map { " Using \($0.path) instead." } ?? "")
        } else {
            staleChoice = nil
        }
        guard let adb = found else {
            // Without adb nothing below is known any more.
            adbVersion = ""
            devices = []
            phones = []
            pairingServices = []
            allServices = []
            if !reportedMissingAdb {
                note("adb not found. Install Android platform-tools or choose adb in Settings.")
                reportedMissingAdb = true
            }
            return
        }
        reportedMissingAdb = false
        let version = await adb.run(["version"], timeout: 10)
        guard generation == setUpGeneration else { return }
        adbVersion = version.stdout
            .split(whereSeparator: \.isNewline)
            .first { $0.hasPrefix("Version") }
            .map { String($0.dropFirst("Version ".count)) } ?? ""
        _ = await adb.run(["start-server"], timeout: 15)
        let check = await adb.run(["mdns", "check"], timeout: 10)
        guard generation == setUpGeneration else { return }
        let text = check.output.lowercased()
        mdnsFallback = nil
        if check.status != 0 || (text.contains("unknown") && text.contains("command")) {
            mdnsProblem = "This adb doesn't support mDNS. Update Android platform-tools."
        } else if text.contains("discovery disabled") {
            mdnsProblem = "mDNS discovery is turned off in adb (ADB_MDNS=0?)."
        } else if check.status == 0 && text.isEmpty {
            // Debian's and Ubuntu's adb package is built without mDNS: `adb mdns check` answers nothing at all.
            // Find phones another way (avahi on Linux); pairing and connecting by address still go through adb.
            if let fallback = makeMdnsFallback() {
                mdnsFallback = fallback
                mdnsProblem = nil
                note("This adb has no mDNS: looking for phones with \(fallback.name).")
            } else {
                mdnsProblem = Self.noMdnsProblem
            }
        } else {
            mdnsProblem = nil
        }
        note("Using \(adb.path) \(adbVersion)")
    }

    #if os(Linux)
    static let noMdnsProblem = "This adb was built without mDNS (like Debian's and Ubuntu's adb package), so it can't find phones on the network. Install \(Avahi.package) (sudo apt install \(Avahi.package)) and ADBeam finds them itself, or pair by address."
    #else
    static let noMdnsProblem = "This adb was built without mDNS, so it can't find phones on the network. Use Google's platform-tools, or pair by address."
    #endif

    /// `adb mdns services`, or the same list from the fallback when adb has no mDNS.
    private func mdnsServices(_ adb: any ADBRunning) async -> CommandResult {
        guard let fallback = mdnsFallback else { return await adb.run(["mdns", "services"], timeout: 5) }
        guard let services = await fallback.browse() else {
            return CommandResult(status: 1, stdout: "", stderr: "\(fallback.name) failed")
        }
        return CommandResult(status: 0, stdout: ADB.formatMdnsServices(services))
    }

    /// One poll: re-reads mDNS services and devices, and pairs if a phone has just scanned our QR code.
    public func refresh() async {
        guard let adb = runner else { return }
        let m: CommandResult?
        let d: CommandResult
        if isDiscovering {
            async let mdns = mdnsServices(adb)
            async let devs = adb.run(["devices", "-l"], timeout: 5)
            (m, d) = await (mdns, devs)
        } else {
            // Not scanning for phones: keep the device list live, and read adb's mDNS list (a local question
            // to the adb server) only to learn Wi-Fi addresses: when a connection appears, and until each
            // Wi-Fi phone's address is known (adb's list misses phones now and then).
            d = await adb.run(["devices", "-l"], timeout: 5)
            let wireless = Set(ADB.parseDevices(d.stdout).filter(\.isWireless).map(\.serial))
            let unknown = d.status == 0 && !wireless.isSubset(of: Set(devices.filter(\.isWireless).map(\.serial)))
            let addressMissing = phones.contains { $0.wifiTransports.contains { $0.address == nil } }
            m = unknown || addressMissing ? await mdnsServices(adb) : nil
            // A pairing dialog seen while we were looking may be long gone: don't offer it.
            if allServices.contains(where: { $0.kind == .pairing }) { allServices.removeAll { $0.kind == .pairing } }
            if !pairingServices.isEmpty { pairingServices = [] }
        }

        if let m, m.status == 0 {
            allServices = ADB.parseMdnsServices(m.stdout)
            if !isDiscovering { allServices.removeAll { $0.kind == .pairing } }
            pairingServices = allServices
                .filter { $0.kind == .pairing && !$0.isQrSession }
                .sorted { $0.name < $1.name }
        }
        if d.status == 0 {
            devices = ADB.parseDevices(d.stdout)
            regroupPhones()
            await fetchDeviceInfo(adb)
        }
        updateNearby(mdns: isDiscovering ? m : nil)

        // Bonjour sees phones, adb doesn't: the adb server can't reach the network. But adb's mDNS list can
        // stay empty while it is happily connected to a phone over Wi-Fi, and a live Wi-Fi transport proves
        // the server reaches the network, so that never counts as blocked.
        let adbReachesNetwork = !allServices.isEmpty || devices.contains { $0.isWireless && $0.isOnline }
        if adbReachesNetwork {
            blindPolls = 0
            if networkBlocked {
                networkBlocked = false
                note("adb reaches the local network again.")
            }
        } else if let m, m.status == 0, !bonjourNames.isEmpty {
            blindPolls += 1
            if blindPolls >= Self.blindPollsBeforeWarning && !networkBlocked {
                networkBlocked = true
                note("macOS Bonjour sees \(bonjourNames.sorted().joined(separator: ", ")), but adb sees no services.")
            }
        } else {
            blindPolls = 0
        }

        // The phone scanned our QR code and is now advertising our session name.
        if qrPhase == .waiting, isDiscovering,
           let svc = allServices.first(where: { $0.kind == .pairing && $0.name == qrServiceName }) {
            await pairFromQr(svc)
        }
    }

    public func noteAppLocalNetworkDenied(_ denied: Bool) {
        if denied && !appLocalNetworkDenied { note("macOS denies \(Wording.appName) local network access.") }
        appLocalNetworkDenied = denied
    }

    /// Fed by a Bonjour browser for `_adb-tls-pairing._tcp` and `_adb-tls-connect._tcp`.
    public func noteBonjourServices(_ names: Set<String>) {
        bonjourNames = names
    }

    // MARK: QR flow

    public func newQrSession() {
        qrServiceName = ADB.qrServicePrefix + Self.random(10, from: ADB.qrNameAlphabet)
        qrPassword = Self.random(12, from: ADB.qrPasswordAlphabet)
        qrPhase = .waiting
    }

    private func pairFromQr(_ svc: MdnsService) async {
        guard qrPhase == .waiting else { return }
        qrPhase = .pairing(svc.address)
        await runPairing(host: svc.host, port: svc.port, secret: qrPassword) { self.qrPhase = $0 }
    }

    // MARK: Pairing-code flow

    @discardableResult
    public func pair(service: MdnsService, code: String) -> Task<Void, Never>? {
        pair(host: service.host, port: service.port, code: code, target: service.id)
    }

    @discardableResult
    public func pairManually(address: String, code: String) -> Task<Void, Never>? {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        guard let colon = trimmed.lastIndex(of: ":"),
              let port = Int(trimmed[trimmed.index(after: colon)...]),
              colon != trimmed.startIndex else {
            codeTarget = Self.manualTarget
            codePhase = .failed("Enter the address as IP:port, e.g. 192.168.1.20:37123")
            return nil
        }
        var host = String(trimmed[..<colon])
        if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        return pair(host: host, port: port, code: code, target: Self.manualTarget)
    }

    private func pair(host: String, port: Int, code: String, target: String) -> Task<Void, Never>? {
        guard !codePhase.isBusy else { return nil }
        codeTarget = target
        codePhase = .pairing("\(host):\(port)")
        return Task { await runPairing(host: host, port: port, secret: code) { self.codePhase = $0 } }
    }

    public func resetCodeFlow() {
        codePhase = .idle
        codeTarget = nil
    }

    // MARK: Shared pairing + connecting

    private func runPairing(host: String, port: Int, secret: String, update: @escaping (Phase) -> Void) async {
        guard let adb = runner else { update(.failed("adb not found")); return }
        let before = Set(devices.filter(\.isOnline).map(\.serial))
        let address = MdnsService(name: "", kind: .pairing, host: host, port: port).address
        note("adb pair \(address)")
        let mark = await adb.serverLogMark()
        let result = await adb.run(["pair", address, secret], timeout: timing.pairTimeout)
        note(result.output)

        guard result.stdout.contains("Successfully paired") else {
            let serverLog = await adb.serverLog(since: mark)
            let failure = Self.explainPairingFailure(result, serverLog: serverLog, address: address)
            if failure.networkBlocked { networkBlocked = true }
            update(.failed(failure.message))
            return
        }
        networkBlocked = false
        update(.connecting(host))

        if let device = await waitForConnection(host: host, before: before, adb: adb) {
            update(.done("Connected to \(device.displayName)"))
        } else {
            update(.done("Paired with \(host), but it hasn't connected yet. Toggle Wireless debugging off and on, on the phone."))
        }
    }

    /// The adb server auto-connects to newly paired phones via mDNS; give it a moment, then help it along.
    private func waitForConnection(host: String, before: Set<String>, adb: any ADBRunning) async -> ADBDevice? {
        var triedManualConnect = false
        for check in 0..<timing.connectChecks {
            await refresh()
            let connectNames = allServices.filter { $0.kind == .connect && $0.host == host }.map(\.name)
            if let d = devices.first(where: { d in
                d.isOnline && (
                    d.serial.hasPrefix(host + ":")
                        || connectNames.contains { d.serial.hasPrefix($0 + ".") }
                        || (!before.contains(d.serial) && d.isWireless))
            }) {
                return d
            }
            if check + 1 >= timing.checksBeforeManualConnect && !triedManualConnect,
               let svc = allServices.first(where: { $0.kind == .connect && $0.host == host }) {
                triedManualConnect = true
                note("adb connect \(svc.address)")
                note(await adb.run(["connect", svc.address], timeout: 15).output)
                continue
            }
            try? await Task.sleep(for: timing.connectCheckInterval)
        }
        return nil
    }

    public struct PairingFailure: Equatable, Sendable {
        public var message: String
        public var networkBlocked = false
    }

    /// adb's client prints the same `protocol fault` for a wrong code and for an unreachable phone,
    /// so the server log decides which one it was.
    nonisolated static func explainPairingFailure(_ r: CommandResult, serverLog: String = "", address: String = "the phone") -> PairingFailure {
        let text = r.output
        let log = serverLog.lowercased()
        if log.contains("no route to host") || log.contains("host is down") || log.contains("network is unreachable") {
            return PairingFailure(
                message: Wording.networkBlocked,
                networkBlocked: true)
        }
        if log.contains("unable to decrypt") || log.contains("failed to decrypt")
            || text.localizedCaseInsensitiveContains("wrong password") {
            return PairingFailure(message: "The phone rejected the code. Check it and try again.")
        }
        if log.contains("connection refused") || text.localizedCaseInsensitiveContains("unable to start pairing client") {
            return PairingFailure(message: "Nothing is listening at \(address). Is the pairing dialog still open on the phone?")
        }
        if r.status == ADB.timedOutStatus || text.isEmpty || log.contains("timed out") {
            return PairingFailure(message: "adb pair timed out. Make sure the phone and \(Wording.computer) are on the same Wi-Fi.")
        }
        if text.localizedCaseInsensitiveContains("protocol fault") {
            return PairingFailure(message: "Pairing failed: the code may be wrong, or adb couldn't reach the phone. Details are in the Log.")
        }
        return PairingFailure(message: text)
    }

    // MARK: Devices

    /// Asks online phones for their details: once when they appear, then every `deviceInfoMaxAge`.
    private func fetchDeviceInfo(_ adb: any ADBRunning) async {
        let present = Set(devices.map(\.serial))
        deviceInfo = deviceInfo.filter { present.contains($0.key) }
        let now = Date()
        let due = devices.filter { d in
            d.isOnline && !deviceInfoInFlight.contains(d.serial)
                && (deviceInfo[d.serial].map { now.timeIntervalSince($0.fetched) >= timing.deviceInfoMaxAge } ?? true)
        }
        guard !due.isEmpty else { return }
        deviceInfoInFlight.formUnion(due.map(\.serial))
        let results = await withTaskGroup(of: (String, CommandResult).self) { group in
            for d in due {
                group.addTask { (d.serial, await adb.run(["-s", d.serial, "shell", DeviceInfo.shellCommand], timeout: 8)) }
            }
            return await group.reduce(into: [(String, CommandResult)]()) { $0.append($1) }
        }
        deviceInfoInFlight.subtract(due.map(\.serial))
        for (serial, result) in results where result.status == 0 {
            deviceInfo[serial] = (DeviceInfo.parse(result.stdout), Date())
        }
        regroupPhones()
    }

    // MARK: Nearby

    private func updateNearby(mdns m: CommandResult?) {
        guard isDiscovering else {
            nearbySeen = [:]
            if !nearby.isEmpty { nearby = [] }
            return
        }
        if let m, m.status == 0 {
            let current = Dictionary(ADB.parseMdnsServices(m.stdout).map { ("\($0.name)|\($0.kind.rawValue)", $0) },
                                     uniquingKeysWith: { a, _ in a })
            for key in nearbySeen.keys where current[key] == nil { nearbySeen[key]!.missed += 1 }
            nearbySeen = nearbySeen.filter { $0.value.missed < Self.nearbyMissedPollsToForget }
            for (key, svc) in current { nearbySeen[key] = (svc, 0) }
        }
        let busyHosts = Set([qrPhase, codePhase].compactMap { phase -> String? in
            switch phase {
            case .pairing(let address), .connecting(let address):
                return String(address.split(separator: ":").first ?? "")
            default:
                return nil
            }
        })
        let list = NearbyPhone.list(services: nearbySeen.values.map(\.service), devices: devices,
                                    knownNames: knownNames, busyHosts: busyHosts)
        if list != nearby { nearby = list }
        // Forget what happened to phones that left (or got connected), except a failure still on screen.
        let ids = Set(list.map(\.id))
        if nearbyStatus.keys.contains(where: { !ids.contains($0) }) {
            nearbyStatus = nearbyStatus.filter { ids.contains($0.key) }
        }
    }

    /// Models of phones seen connected before, by serial number, so Nearby can name them.
    private var knownNames: [String: String] {
        defaults.dictionary(forKey: Self.knownNamesKey) as? [String: String] ?? [:]
    }

    private func rememberNames() {
        var names = knownNames
        for phone in phones {
            guard let serial = phone.serialNumber, phone.name != serial, names[serial] != phone.name else { continue }
            names[serial] = phone.name
        }
        if names != knownNames { defaults.set(names, forKey: Self.knownNamesKey) }
    }

    /// `adb connect` to a nearby phone. Works when this Mac is paired with it.
    @discardableResult
    public func connect(_ phone: NearbyPhone) -> Task<Void, Never>? {
        guard let adb = runner, nearbyStatus[phone.id]?.isBusy != true else { return nil }
        let address = phone.service.address
        nearbyStatus[phone.id] = .connecting(address)
        note("Connecting to \(phone.name) at \(address)")
        return Task {
            let r = await adb.run(["connect", address], timeout: 15)
            let text = r.output
            let lower = text.lowercased()
            if r.status == 0, lower.contains("connected to"), !lower.contains("failed") {
                note(text)
                nearbyStatus[phone.id] = nil
                await refresh()
            } else {
                note("Couldn't connect to \(address): \(text)")
                // Google's adb says "failed to authenticate"; Debian's adb 34 just "failed to connect to <address>",
                // with none of the reasons a network problem gives (": Connection refused" and the like).
                let bare = lower.trimmingCharacters(in: .whitespacesAndNewlines) == "failed to connect to \(address.lowercased())"
                nearbyStatus[phone.id] = .failed(
                    lower.contains("authenticate") || bare
                        ? "This \(Wording.computer) isn't paired with this phone yet. Pair it first."
                        : (text.isEmpty ? "Couldn't connect." : text))
            }
        }
    }

    private func regroupPhones() {
        // adb's mDNS list drops services now and then for a poll. Keep each connected phone's last known
        // connect service while its transport exists, so its address doesn't flicker.
        for svc in allServices where svc.kind == .connect { knownConnectServices[svc.name] = svc }
        knownConnectServices = knownConnectServices.filter { name, svc in
            devices.contains { $0.serial.hasPrefix(name + ".") || $0.serial == svc.address }
        }
        let current = Set(allServices.map(\.name))
        let services = allServices + knownConnectServices.values.filter { !current.contains($0.name) }
        phones = Phone.group(devices: devices, info: deviceInfo.mapValues(\.info), services: services)
        rememberNames()
    }

    /// Disconnects every Wi-Fi transport of the phone (USB can't be disconnected from here).
    @discardableResult
    public func disconnect(_ phone: Phone) -> Task<Void, Never>? {
        guard let adb = runner else { return nil }
        let serials = phone.wifiTransports.map(\.device.serial)
        return Task {
            for serial in serials {
                note("adb disconnect \(serial)")
                note(await adb.run(["disconnect", serial], timeout: 10).output)
            }
            await refresh()
        }
    }

    @discardableResult
    public func disconnect(_ device: ADBDevice) -> Task<Void, Never>? {
        guard let adb = runner else { return nil }
        return Task {
            note("adb disconnect \(device.serial)")
            note(await adb.run(["disconnect", device.serial], timeout: 10).output)
            await refresh()
        }
    }

    /// The new server is this app's child, so it runs under this app's Local Network permission.
    @discardableResult
    public func restartAdbServer() -> Task<Void, Never>? {
        guard let adb = runner else { return nil }
        networkBlocked = false
        blindPolls = 0
        return Task {
            note("Restarting adb server")
            _ = await adb.run(["kill-server"], timeout: 10)
            note(await adb.run(["start-server"], timeout: 15).output)
            await refresh()
        }
    }

    // MARK: Helpers

    private func note(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        log.append(trimmed)
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }

    private static func random(_ count: Int, from alphabet: String) -> String {
        let chars = Array(alphabet)
        var rng = SystemRandomNumberGenerator()
        return String((0..<count).map { _ in chars[Int.random(in: 0..<chars.count, using: &rng)] })
    }
}

/// `UserDefaults` that also keeps its values in a JSON file, and starts from that file: the settings on Windows
/// and Linux (see `ADB.settings`). Values are read as usual; every change rewrites the file. Only what JSON
/// holds is kept (strings, numbers, booleans, and arrays and dictionaries of them), which is all the app stores.
final class FileBackedDefaults: UserDefaults {
    let file: URL
    private let lock = NSLock()
    private var keys: Set<String> = []

    init?(file: URL, suiteName: String) {
        self.file = file
        super.init(suiteName: suiteName)
        // The file is the only record: drop whatever Foundation may have kept for the suite.
        removePersistentDomain(forName: suiteName)
        if let data = try? Data(contentsOf: file),
           let values = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for (key, value) in values {
                super.set(value, forKey: key)
                keys.insert(key)
            }
        }
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        super.set(value, forKey: defaultName)
        changed(defaultName, removed: value == nil)
    }
    override func set(_ value: Bool, forKey defaultName: String) { set(value as Any?, forKey: defaultName) }
    override func set(_ value: Int, forKey defaultName: String) { set(value as Any?, forKey: defaultName) }
    override func set(_ value: Double, forKey defaultName: String) { set(value as Any?, forKey: defaultName) }
    override func set(_ value: Float, forKey defaultName: String) { set(value as Any?, forKey: defaultName) }
    override func removeObject(forKey defaultName: String) {
        super.removeObject(forKey: defaultName)
        changed(defaultName, removed: true)
    }

    private func changed(_ key: String, removed: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if removed { keys.remove(key) } else { keys.insert(key) }
        var values: [String: Any] = [:]
        for key in keys {
            if let value = super.object(forKey: key), JSONSerialization.isValidJSONObject([value]) { values[key] = value }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys])
        else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? ADB.write(data, to: file)
    }
}
