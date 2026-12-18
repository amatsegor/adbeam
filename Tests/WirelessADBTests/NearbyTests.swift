import ADBSimulator
import Foundation
import Testing
@testable import WirelessADBCore

@Suite("Nearby phones")
@MainActor
struct NearbyTests {
    /// A paired phone that is connected over Wi-Fi.
    func connectedPhone(_ adb: SimulatedADB, serial: String, host: String) async throws {
        let phone = await adb.act { $0.addPhone(serial: serial, host: host) }
        try await adb.act { sim in
            try sim.update(serial: serial) { $0.paired = true; $0.connectedAs = "\(phone.guid)._adb-tls-connect._tcp" }
        }
    }

    @Test func listsPhonesAdbIsNotConnectedTo() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        try await connectedPhone(adb, serial: "MINE", host: "10.0.0.2")
        let other = await adb.act { $0.addPhone(serial: "OTHER", host: "10.0.0.3", autoConnect: false) }
        await model.refresh()

        #expect(model.phones.count == 1)
        #expect(model.nearby.map(\.name) == ["OTHER"])
        #expect(model.nearby.first?.kind == .readyToConnect)
        #expect(model.nearby.first?.service.address == "10.0.0.3:\(other.connectPort)")
    }

    @Test func anOpenPairingDialogIsOneEntry() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "DLG", autoConnect: false) }
        try await adb.act { _ = try $0.showPairingCode(serial: "DLG") }
        await model.refresh()
        #expect(model.nearby.count == 1) // not one for the dialog and one for the connect service
        #expect(model.nearby.first?.kind == .waitingToPair)
    }

    @Test func qrSessionsAreNotPhonesNearby() {
        let services = [
            MdnsService(name: "studio-AbCdEfGhIj", kind: .pairing, host: "10.0.0.4", port: 4000),
            MdnsService(name: "debug-795b083a", kind: .pairing, host: "10.0.0.5", port: 4001),
        ]
        #expect(NearbyPhone.list(services: services, devices: []).isEmpty)
    }

    @Test func steadyWhileAdbsListIsFlaky() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "FLAKY", autoConnect: false) }
        await model.refresh()
        #expect(model.nearby.count == 1)

        // Real adb 37 leaves a phone out of every other list or so: two misses in a row must not drop it.
        await adb.act { $0.mdnsDropsConnectServices = true }
        for _ in 0..<2 {
            await model.refresh()
            #expect(model.nearby.count == 1)
        }
        for _ in 2..<max(2, PairingModel.nearbyMissedPollsToForget) { await model.refresh() }
        await model.refresh()
        #expect(model.nearby.isEmpty) // gone for real
    }

    @Test func connectAPairedPhone() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "PAIRED", autoConnect: false) }
        try await adb.act { try $0.update(serial: "PAIRED") { $0.paired = true } }
        await model.refresh()
        let phone = try #require(model.nearby.first)

        await model.connect(phone)?.value
        #expect(model.phones.count == 1)
        #expect(model.nearby.isEmpty)
        #expect(model.nearbyStatus.isEmpty)
    }

    @Test func connectExplainsAPhoneThatIsNotPaired() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "STRANGER", autoConnect: false) }
        await model.refresh()
        let phone = try #require(model.nearby.first)

        await model.connect(phone)?.value
        guard case .failed(let message) = model.nearbyStatus[phone.id] else {
            Issue.record("\(String(describing: model.nearbyStatus[phone.id]))"); return
        }
        #expect(message.contains("isn't paired"))
        #expect(model.phones.isEmpty)
    }

    @Test func namedAfterWhatItWasWhenConnected() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        try await connectedPhone(adb, serial: "KNOWN", host: "10.0.0.6")
        await model.refresh()
        let name = try #require(model.phones.first?.name)
        #expect(name != "KNOWN")

        await model.disconnect(model.phones[0])?.value
        await model.refresh()
        #expect(model.nearby.first?.name == name)
    }

    @Test func usbOnlyPhoneCanAddWifi() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "CABLE", autoConnect: false) }
        try await adb.act { try $0.update(serial: "CABLE") { $0.usbConnected = true } }
        await model.refresh()
        #expect(model.nearby.first?.onUsb == true)
    }

    @Test func nothingNearbyWhileNotLooking() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "QUIET", autoConnect: false) }
        await model.refresh()
        #expect(model.nearby.count == 1)

        model.alwaysDiscover = false
        await model.refresh()
        #expect(model.nearby.isEmpty)
        model.discoverForPairing()
        await model.refresh()
        #expect(model.nearby.count == 1)
    }
}
