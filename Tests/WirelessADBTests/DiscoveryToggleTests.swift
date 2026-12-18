import ADBSimulator
import Foundation
import Testing
@testable import WirelessADBCore

@Suite("Looking for phones to pair only when asked")
@MainActor
struct DiscoveryToggleTests {
    func quietModel(_ adb: SimulatedADB, defaults: UserDefaults = .isolated()) -> PairingModel {
        let model = PairingModel(timing: .fast, defaults: defaults, makeRunner: { _ in adb })
        model.alwaysDiscover = false
        return model
    }

    func mdnsPolls(_ adb: SimulatedADB) async -> Int {
        await adb.commands(named: "mdns").filter { $0.contains("services") }.count
    }

    @Test func onByDefaultAndRemembered() {
        let defaults = UserDefaults.isolated()
        let model = PairingModel(timing: .fast, defaults: defaults, makeRunner: { _ in nil })
        #expect(model.alwaysDiscover)
        #expect(model.isDiscovering)
        model.alwaysDiscover = false
        #expect(!model.isDiscovering)
        #expect(!PairingModel(timing: .fast, defaults: defaults, makeRunner: { _ in nil }).alwaysDiscover)
    }

    @Test func connectedPhonesStayLive() async throws {
        let adb = SimulatedADB()
        let model = quietModel(adb)
        model.start()
        defer { model.stop() }
        try await Task.sleep(for: .milliseconds(80))
        #expect(model.phones.isEmpty)
        let phone = await adb.act { $0.addPhone(serial: "LIVE", host: "10.0.0.7") }
        try await adb.act { sim in
            try sim.update(serial: "LIVE") { $0.paired = true; $0.connectedAs = "\(phone.guid)._adb-tls-connect._tcp" }
        }
        // It shows up, address included: a new Wi-Fi connection gets one mDNS look.
        try await waitUntil { model.phones.first?.wifiTransports.first?.address == "10.0.0.7:\(phone.connectPort)" }
        #expect(await mdnsPolls(adb) == 1)

        // Ten more polls (~100 ms at full speed; a busy machine, like a small Linux VM running the suite in
        // parallel, takes longer, so wait for the polls rather than a fixed time): still that one mDNS look.
        let polled = await adb.commands(named: "devices").count
        try await waitUntil { await adb.commands(named: "devices").count >= polled + 10 }
        #expect(await mdnsPolls(adb) == 1)
    }

    /// adb's list happened to miss the phone when its connection appeared: ask again until the address is known.
    @Test func addressFoundEvenIfTheFirstLookMissedIt() async throws {
        let adb = SimulatedADB()
        let model = quietModel(adb)
        let phone = await adb.act { $0.addPhone(serial: "LATE", host: "10.0.0.8") }
        try await adb.act { sim in
            try sim.update(serial: "LATE") { $0.paired = true; $0.connectedAs = "\(phone.guid)._adb-tls-connect._tcp" }
            sim.mdnsDropsConnectServices = true
        }
        await model.setUp()
        await model.refresh()
        await model.refresh()
        #expect(model.phones.count == 1)
        #expect(model.phones.first?.wifiTransports.first?.address == nil)

        await adb.act { $0.mdnsDropsConnectServices = false }
        await model.refresh()
        #expect(model.phones.first?.wifiTransports.first?.address == "10.0.0.8:\(phone.connectPort)")
        let polls = await mdnsPolls(adb)
        await model.refresh()
        #expect(await mdnsPolls(adb) == polls) // known now: no more asking
    }

    @Test func noPairingDialogsOffered() async throws {
        let adb = SimulatedADB()
        await adb.act { $0.addPhone(serial: "DLG") }
        let model = quietModel(adb)
        model.start()
        defer { model.stop() }
        try await adb.act { _ = try $0.showPairingCode(serial: "DLG") }
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.pairingServices.isEmpty)

        model.discoverForPairing()
        try await waitUntil { model.pairingServices.count == 1 }
        model.stopDiscovering()
        try await waitUntil { model.pairingServices.isEmpty } // not offered once we stop looking
    }

    @Test func aScanIsNoticedOnlyWhileLooking() async throws {
        let adb = SimulatedADB()
        await adb.act { $0.addPhone(serial: "SCAN") }
        let model = quietModel(adb)
        model.start()
        defer { model.stop() }
        let payload = model.qrPayload
        try await adb.act { try $0.scanQr(serial: "SCAN", payload: payload) }
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.qrPhase == .waiting)
        #expect(await mdnsPolls(adb) == 0)

        model.discoverForPairing()
        #expect(model.isDiscovering)
        try await waitUntil { model.qrPhase == .done("Connected to Pixel 8") }
    }

    @Test func lookingEndsByItself() async throws {
        let adb = SimulatedADB()
        let model = quietModel(adb)
        model.start()
        defer { model.stop() }
        model.discoverForPairing(for: .milliseconds(60))
        #expect(model.isDiscovering)
        try await waitUntil { model.discoveryEnds == nil }
        #expect(!model.isDiscovering)
        let polls = await mdnsPolls(adb)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await mdnsPolls(adb) == polls)
    }

    @Test func turningItBackOn() async throws {
        let adb = SimulatedADB()
        let model = quietModel(adb)
        model.start()
        defer { model.stop() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await mdnsPolls(adb) == 0)
        model.alwaysDiscover = true
        try await waitUntil { await mdnsPolls(adb) >= 3 }
    }
}
