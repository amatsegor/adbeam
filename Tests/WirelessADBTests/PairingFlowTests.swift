import ADBSimulator
import Foundation
import Testing
@testable import WirelessADBCore

extension PairingModel.Timing {
    /// Same logic as `.standard`, on a millisecond clock.
    static let fast = PairingModel.Timing(pollInterval: .milliseconds(10), connectCheckInterval: .milliseconds(20),
                                          checksBeforeManualConnect: 5, connectChecks: 15, pairTimeout: 5)
}

@MainActor
func makeModel(_ adb: SimulatedADB?) async -> PairingModel {
    let model = PairingModel(timing: .fast, defaults: .isolated(), makeRunner: { _ in adb })
    await model.setUp()
    return model
}

// MARK: - QR code

@Suite("Pairing with a QR code")
@MainActor
struct QrPairingTests {
    @Test func qrPayloadLooksLikeAndroidStudios() throws {
        let model = PairingModel(timing: .fast, defaults: .isolated(), makeRunner: { _ in nil })
        let regex = try Regex(#"^WIFI:T:ADB;S:studio-[A-Za-z0-9-]{10};P:[^;:,"\\]{12};;$"#)
        #expect(model.qrPayload.wholeMatch(of: regex) != nil)

        let first = model.qrPayload
        model.newQrSession()
        #expect(model.qrPayload != first)
    }

    @Test func scanPairAndAutoConnect() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        let phone = await adb.act { $0.addPhone(serial: "R5CT1234", model: "Pixel_8") }

        await model.refresh()
        #expect(model.qrPhase == .waiting)

        let payload = model.qrPayload
        try await adb.act { try $0.scanQr(serial: phone.serial, payload: payload) }
        await model.refresh()

        #expect(model.qrPhase == .done("Connected to Pixel 8"))
        #expect(model.devices.map(\.serial) == ["\(phone.guid)._adb-tls-connect._tcp"])
        let pairs = await adb.commands(named: "pair")
        #expect(pairs.count == 1)
        #expect(pairs.first?.last == model.qrPassword)
        #expect(await adb.commands(named: "connect").isEmpty) // adb connected by itself
    }

    @Test func qrSessionIsNotOfferedForCodePairing() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        // Someone scanned a *different* QR code (e.g. Android Studio's) — not ours.
        await adb.act { $0.addPhone(serial: "OTHER") }
        try await adb.act {
            try $0.scanQr(serial: "OTHER", payload: ADB.qrPayload(serviceName: "studio-someoneelse", password: "x"))
        }
        await model.refresh()
        #expect(model.pairingServices.isEmpty)
        #expect(model.qrPhase == .waiting)
        #expect(await adb.commands(named: "pair").isEmpty)
    }

    @Test func fallsBackToAdbConnectWhenServerDoesNotAutoConnect() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        let phone = await adb.act { $0.addPhone(serial: "NOAUTO", model: "Pixel_7", autoConnect: false) }
        let payload = model.qrPayload
        try await adb.act { try $0.scanQr(serial: phone.serial, payload: payload) }

        await model.refresh()

        #expect(model.qrPhase == .done("Connected to Pixel 7"))
        #expect(await adb.commands(named: "connect") == [["connect", "\(phone.host):\(phone.connectPort)"]])
        #expect(model.devices.map(\.serial) == ["\(phone.host):\(phone.connectPort)"])
    }

    @Test func pairedButNeverConnects() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        let phone = await adb.act { $0.addPhone(serial: "STUCK", autoConnect: false) }
        try await adb.act { try $0.update(serial: "STUCK") { $0.acceptsConnect = false } }
        let payload = model.qrPayload
        try await adb.act { try $0.scanQr(serial: phone.serial, payload: payload) }

        await model.refresh()

        guard case .done(let message) = model.qrPhase else {
            Issue.record("expected .done, got \(model.qrPhase)")
            return
        }
        #expect(message.hasPrefix("Paired with \(phone.host), but it hasn't connected yet"))
        #expect(model.devices.isEmpty)
    }

    @Test func wrongPasswordFails() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "P") }
        // The phone advertises our session name but with a mangled password (a misread QR code).
        let name = model.qrServiceName
        try await adb.act { try $0.scanQr(serial: "P", payload: ADB.qrPayload(serviceName: name, password: "garbled")) }

        await model.refresh()
        #expect(model.qrPhase == .failed("The phone rejected the code. Check it and try again."))

        model.newQrSession()
        #expect(model.qrPhase == .waiting)
    }

    @Test func pairsOnlyOnceWhileRefreshing() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "ONCE") }
        let payload = model.qrPayload
        try await adb.act { try $0.scanQr(serial: "ONCE", payload: payload) }

        async let a: Void = model.refresh()
        async let b: Void = model.refresh()
        async let c: Void = model.refresh()
        _ = await (a, b, c)

        #expect(await adb.commands(named: "pair").count == 1)
        #expect(model.qrPhase == .done("Connected to Pixel 8"))
    }

    @Test func pollingLoopPicksUpTheScan() async throws {
        let adb = SimulatedADB()
        let model = PairingModel(timing: .fast, defaults: .isolated(), makeRunner: { _ in adb })
        model.start()
        defer { model.stop() }
        await adb.act { $0.addPhone(serial: "LOOP") }
        let payload = model.qrPayload
        try await adb.act { try $0.scanQr(serial: "LOOP", payload: payload) }

        try await waitUntil { model.qrPhase == .done("Connected to Pixel 8") }
    }
}

// MARK: - Pairing code

@Suite("Pairing with a 6-digit code")
@MainActor
struct CodePairingTests {
    @Test func listsPhonesShowingACode() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act {
            $0.addPhone(serial: "B-PHONE")
            $0.addPhone(serial: "A-PHONE")
        }
        await model.refresh()
        #expect(model.pairingServices.isEmpty) // Wireless debugging is on, but no pairing dialog is open

        try await adb.act {
            try $0.showPairingCode(serial: "A-PHONE")
            try $0.showPairingCode(serial: "B-PHONE")
        }
        await model.refresh()
        #expect(model.pairingServices.compactMap(\.deviceSerialHint) == ["A-PHONE", "B-PHONE"])

        try await adb.act { try $0.closePairingDialog(serial: "A-PHONE") }
        await model.refresh()
        #expect(model.pairingServices.compactMap(\.deviceSerialHint) == ["B-PHONE"])
    }

    @Test func pairWithTheRightCode() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        let phone = await adb.act { $0.addPhone(serial: "R5CT1234", model: "Pixel_8_Pro") }
        let dialog = try await adb.act { try $0.showPairingCode(serial: "R5CT1234", code: "482913") }
        await model.refresh()
        let service = try #require(model.pairingServices.first)
        #expect(service.port == dialog.port)

        await model.pair(service: service, code: "482913")?.value

        #expect(model.codePhase == .done("Connected to Pixel 8 Pro"))
        #expect(model.codeTarget == service.id)
        #expect(await adb.commands(named: "pair") == [["pair", "\(phone.host):\(dialog.port)", "482913"]])
        #expect(model.pairingServices.isEmpty) // the dialog closed after pairing
    }

    @Test func wrongCodeFailsAndCanBeRetried() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "P") }
        try await adb.act { try $0.showPairingCode(serial: "P", code: "111111") }
        await model.refresh()
        let service = try #require(model.pairingServices.first)

        await model.pair(service: service, code: "222222")?.value
        #expect(model.codePhase == .failed("The phone rejected the code. Check it and try again."))

        await model.pair(service: service, code: "111111")?.value
        #expect(model.codePhase == .done("Connected to Pixel 8"))
    }

    @Test func secondPairWhileBusyIsIgnored() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "P") }
        try await adb.act { try $0.showPairingCode(serial: "P", code: "123456") }
        await model.refresh()
        let service = try #require(model.pairingServices.first)

        let first = model.pair(service: service, code: "123456")
        let second = model.pair(service: service, code: "123456")
        #expect(first != nil)
        #expect(second == nil)
        await first?.value
        #expect(await adb.commands(named: "pair").count == 1)
    }

    @Test func dialogClosedBeforePairing() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "P") }
        try await adb.act { try $0.showPairingCode(serial: "P", code: "123456") }
        await model.refresh()
        let service = try #require(model.pairingServices.first)
        try await adb.act { try $0.closePairingDialog(serial: "P") }

        await model.pair(service: service, code: "123456")?.value
        #expect(model.codePhase == .failed("Nothing is listening at \(service.address). Is the pairing dialog still open on the phone?"))
    }

    @Test func manualAddress() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        let phone = await adb.act { $0.addPhone(serial: "HIDDEN", host: "10.0.0.7") }
        let dialog = try await adb.act { try $0.showPairingCode(serial: "HIDDEN", code: "654321") }

        await model.pairManually(address: " 10.0.0.7:\(dialog.port) ", code: "654321")?.value

        #expect(model.codeTarget == PairingModel.manualTarget)
        #expect(model.codePhase == .done("Connected to Pixel 8"))
        #expect(model.devices.first?.serial == "\(phone.guid)._adb-tls-connect._tcp")
    }

    @Test(arguments: ["10.0.0.7", "10.0.0.7:", ":4000", "garbage"])
    func manualAddressMustHaveAPort(_ address: String) async {
        let model = await makeModel(SimulatedADB())
        #expect(model.pairManually(address: address, code: "123456") == nil)
        #expect(model.codePhase == .failed("Enter the address as IP:port, e.g. 192.168.1.20:37123"))
    }
}

// MARK: - adb itself

@Suite("adb setup and devices")
@MainActor
struct AdbSetupTests {
    @Test func reportsVersionAndPath() async {
        let model = await makeModel(SimulatedADB())
        #expect(model.adbPath == "/simulated/adb")
        #expect(model.adbVersion == "37.0.1-simulated")
        #expect(model.mdnsProblem == nil)
    }

    @Test func adbMissing() async {
        let model = await makeModel(nil)
        #expect(model.adbPath == nil)
        #expect(model.pair(service: MdnsService(name: "adb-X-y", kind: .pairing, host: "h", port: 1), code: "123456") != nil)
        try? await waitUntil { model.codePhase != .pairing("h:1") }
        #expect(model.codePhase == .failed("adb not found"))
    }

    @Test func mdnsDisabled() async {
        var sim = ADBSimulation(autoConnectDelay: 0.05)
        sim.mdnsSupported = false
        let model = await makeModel(SimulatedADB(sim))
        #expect(model.mdnsProblem?.contains("turned off") == true)
    }

    /// Debian's and Ubuntu's adb are built without mDNS: `adb mdns check` prints nothing and exits 0.
    @Test func adbBuiltWithoutMdns() async {
        struct DistroAdb: ADBRunning {
            let simulated = SimulatedADB()
            var path: String { simulated.path }
            func run(_ args: [String], timeout: TimeInterval) async -> CommandResult {
                args == ["mdns", "check"] ? CommandResult(status: 0, stdout: "") : await simulated.run(args, timeout: timeout)
            }
        }
        let adb = DistroAdb()
        // No avahi fallback here (AvahiTests covers that), so the banner says what's wrong.
        let model = PairingModel(timing: .fast, defaults: .isolated(), makeRunner: { _ in adb }, mdnsFallback: { nil })
        await model.setUp()
        #expect(model.mdnsProblem?.contains("built without mDNS") == true)
    }

    @Test func disconnectAWirelessDevice() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "P") }
        try await adb.act { try $0.showPairingCode(serial: "P", code: "123456") }
        await model.refresh()
        await model.pair(service: model.pairingServices[0], code: "123456")?.value
        let device = try #require(model.devices.first)

        await model.disconnect(device)?.value
        #expect(model.devices.isEmpty)
    }

    @Test func pairedPhoneReconnectsWhenWirelessDebuggingComesBack() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "P") }
        try await adb.act { try $0.showPairingCode(serial: "P", code: "123456") }
        await model.refresh()
        await model.pair(service: model.pairingServices[0], code: "123456")?.value
        #expect(model.devices.count == 1)

        try await adb.act { try $0.setWirelessDebugging(serial: "P", on: false) }
        await model.refresh()
        #expect(model.devices.isEmpty)

        try await adb.act { try $0.setWirelessDebugging(serial: "P", on: true) }
        try await waitUntil {
            await model.refresh()
            return model.devices.count == 1
        }
    }
}

// MARK: - macOS Local Network privacy

/// What happened on the real Mac: an adb server started by a process without Local Network permission
/// can't see or reach phones, while macOS itself (Bonjour) sees them fine.
@Suite("adb server blocked from the local network")
@MainActor
struct BlockedNetworkTests {
    func blockedWorld() async throws -> (SimulatedADB, PairingModel, PairingDialog) {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "1A031FDF6004L3", model: "Pixel_6", host: "192.168.0.228") }
        let dialog = try await adb.act {
            $0.localNetworkBlocked = true
            return try $0.showPairingCode(serial: "1A031FDF6004L3", code: "679016")
        }
        return (adb, model, dialog)
    }

    @Test func pairingExplainsAndRestartFixesIt() async throws {
        let (_, model, dialog) = try await blockedWorld()
        await model.refresh()
        #expect(model.pairingServices.isEmpty) // adb's mDNS sees nothing

        await model.pairManually(address: "192.168.0.228:\(dialog.port)", code: "679016")?.value
        #expect(model.networkBlocked)
        guard case .failed(let message) = model.codePhase else { Issue.record("\(model.codePhase)"); return }
        #expect(message == Wording.networkBlocked)

        await model.restartAdbServer()?.value
        #expect(!model.networkBlocked)
        #expect(model.pairingServices.count == 1) // the restarted server can see the network

        await model.pair(service: model.pairingServices[0], code: "679016")?.value
        #expect(model.codePhase == .done("Connected to Pixel 6"))
    }

    @Test func bonjourSeesPhonesThatAdbDoesNot() async throws {
        let (_, model, _) = try await blockedWorld()
        model.noteBonjourServices(["adb-1A031FDF6004L3-9ZcBAZ"])
        for _ in 1..<PairingModel.blindPollsBeforeWarning {
            await model.refresh()
            #expect(!model.networkBlocked) // give adb's discovery a moment first
        }
        await model.refresh()
        #expect(model.networkBlocked)

        await model.restartAdbServer()?.value
        await model.refresh()
        #expect(!model.networkBlocked)
    }

    /// Seen on a real Mac: adb (started from Terminal) is connected to the phone over Wi-Fi, yet its mDNS
    /// list stays empty while Bonjour sees the phone. The server plainly reaches the network.
    @Test func noWarningWhileConnectedOverWifi() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        let phone = await adb.act { $0.addPhone(serial: "1A031FDF6004L3", host: "192.168.0.228") }
        try await adb.act { sim in
            try sim.update(serial: phone.serial) { $0.paired = true; $0.connectedAs = "\(phone.guid)._adb-tls-connect._tcp" }
            sim.mdnsDropsConnectServices = true
        }
        model.noteBonjourServices([phone.guid])
        for _ in 0..<(PairingModel.blindPollsBeforeWarning * 2) { await model.refresh() }
        #expect(model.phones.count == 1)
        #expect(!model.networkBlocked)
    }

    @Test func warningClearsOnceAdbSeesTheNetwork() async throws {
        let (adb, model, _) = try await blockedWorld()
        model.noteBonjourServices(["adb-1A031FDF6004L3-9ZcBAZ"])
        for _ in 0..<PairingModel.blindPollsBeforeWarning { await model.refresh() }
        #expect(model.networkBlocked)

        await adb.act { $0.localNetworkBlocked = false } // e.g. the user flipped the switch in Settings
        await model.refresh()
        #expect(!model.networkBlocked)
    }

    @Test func noWarningWhenNobodySeesAnything() async throws {
        let (_, model, _) = try await blockedWorld()
        model.noteBonjourServices([])
        for _ in 0..<(PairingModel.blindPollsBeforeWarning * 2) { await model.refresh() }
        #expect(!model.networkBlocked)
    }

    @Test func noWarningWhenAdbSeesTheSame() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        let phone = await adb.act { $0.addPhone(serial: "OK") }
        model.noteBonjourServices([phone.guid])
        for _ in 0..<(PairingModel.blindPollsBeforeWarning * 2) { await model.refresh() }
        #expect(!model.networkBlocked)
    }
}

// MARK: - Helpers

extension UserDefaults {
    /// A throwaway settings domain, so tests never touch the app's real preferences.
    static func isolated() -> UserDefaults {
        let name = "wadb-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}

struct TimedOut: Error {}

@MainActor
func waitUntil(timeout: Duration = .seconds(3), _ condition: @MainActor () async -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("condition not met within \(timeout)")
    throw TimedOut()
}
