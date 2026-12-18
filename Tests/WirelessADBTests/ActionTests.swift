import ADBSimulator
import Foundation
import Testing
@testable import WirelessADBCore

typealias Action = PairingModel.Action

@Suite("Actions: their JSON")
struct ActionJSONTests {
    static let pairingId = "adb-R5CT1234-XyZabc|_adb-tls-pairing._tcp|192.168.1.21:37123"

    /// In the order of Fixtures/actions.json, one per line.
    static let all: [Action] = [
        .setAlwaysDiscover(on: true),
        .scanNow,
        .stopScanning,
        .newQrCode,
        .copyPayload,
        .selectPairingService(id: pairingId),
        .selectPairingService(id: nil),
        .editPairingCode(text: "12a34"),
        .editManualCode(text: "123456"),
        .pairSelected,
        .pairCode(serviceId: pairingId, code: "123456"),
        .pairManually(address: "192.168.1.20:37123", code: "123456"),
        .connect(nearbyId: "R5CT1234"),
        .disconnect(phoneId: "1A031FDF6004L3"),
        .disconnectTransport(serial: "192.168.1.20:5555"),
        .useAdb(path: #"C:\Android\platform-tools\adb.exe"#),
        .useAutomaticAdb,
        .restartAdbServer,
    ]

    static func fixtureLines() throws -> [String] {
        try String(contentsOf: fixtureURL("actions.json"), encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map { String($0.hasSuffix(",") ? $0.dropLast() : $0[...]) }
            .filter { $0.hasPrefix("{") }
    }

    @Test func everyFormBothWays() throws {
        let lines = try Self.fixtureLines()
        #expect(lines.count == Self.all.count)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        for (action, line) in zip(Self.all, lines) {
            #expect(String(decoding: try encoder.encode(action), as: UTF8.self) == line)
            #expect(try JSONDecoder().decode(Action.self, from: Data(line.utf8)) == action)
        }
        // The whole file is one JSON array of them.
        let data = try Data(contentsOf: fixtureURL("actions.json"))
        #expect(try JSONDecoder().decode([Action].self, from: data) == Self.all)
    }

    @Test func nullIsNone() throws {
        let json = Data(#"{"selectPairingService":{"id":null}}"#.utf8)
        #expect(try JSONDecoder().decode(Action.self, from: json) == .selectPairingService(id: nil))
    }

    @Test(arguments: [#"{"nope":{}}"#, #"{"pairCode":{"code":"123456"}}"#, #"{"scanNow":{},"stopScanning":{}}"#, "[]"])
    func badJSONDoesNotDecode(_ json: String) {
        #expect(throws: (any Error).self) { try JSONDecoder().decode(Action.self, from: Data(json.utf8)) }
    }
}

@Suite("Actions: what perform does")
@MainActor
struct PerformTests {
    /// A model with one phone showing pairing code 123456, listed.
    func codeWorld() async throws -> (SimulatedADB, PairingModel, MdnsService) {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "P") }
        try await adb.act { _ = try $0.showPairingCode(serial: "P", code: "123456") }
        await model.refresh()
        return (adb, model, try #require(model.pairingServices.first))
    }

    @Test func scanning() async {
        let model = await makeModel(SimulatedADB())
        #expect(model.perform(.setAlwaysDiscover(on: true)) == .ignored("already on"))
        #expect(model.perform(.setAlwaysDiscover(on: false)) == .done)
        #expect(!model.alwaysDiscover && !model.isDiscovering)

        #expect(model.perform(.scanNow) == .done)
        #expect(model.isDiscovering && model.discoveryEnds != nil)
        #expect(model.perform(.stopScanning) == .done)
        #expect(!model.isDiscovering && model.discoveryEnds == nil)

        #expect(model.perform(.setAlwaysDiscover(on: true)) == .done)
        #expect(model.alwaysDiscover)
    }

    @Test func qrCode() async {
        let model = await makeModel(SimulatedADB())
        let first = model.qrPayload
        #expect(model.perform(.copyPayload) == .copy(first))
        #expect(model.perform(.newQrCode) == .done)
        #expect(model.qrPayload != first)
        #expect(model.perform(.copyPayload) == .copy(model.qrPayload))
    }

    @Test func selectingAService() async throws {
        let (_, model, service) = try await codeWorld()
        #expect(model.perform(.selectPairingService(id: "gone")) == .ignored("no pairing service gone"))
        #expect(model.selectedPairingService == nil)

        // A failed manual attempt, then picking a row: a fresh start.
        model.perform(.pairManually(address: "garbage", code: "123456"))
        model.perform(.editPairingCode(text: "12"))
        #expect(model.perform(.selectPairingService(id: service.id)) == .done)
        #expect(model.selectedPairingService == service.id)
        #expect(model.codePhase == .idle && model.codeTarget == nil)
        #expect(model.pairingCodeDraft == "")

        // Picking the same row again keeps what's there.
        await model.run(.pairCode(serviceId: service.id, code: "999999")).task?.value
        model.perform(.editPairingCode(text: "1"))
        model.perform(.selectPairingService(id: service.id))
        #expect(model.codePhase.indicator == .failure)
        #expect(model.pairingCodeDraft == "1")

        #expect(model.perform(.selectPairingService(id: nil)) == .done)
        #expect(model.selectedPairingService == nil && model.codePhase == .idle && model.pairingCodeDraft == "")
    }

    @Test func selectingWhileBusyKeepsThePairingGoing() async throws {
        let (_, model, service) = try await codeWorld()
        let pairing = model.run(.pairCode(serviceId: service.id, code: "123456"))
        #expect(pairing.result == .done)
        #expect(model.codePhase.isBusy)
        model.perform(.selectPairingService(id: nil))
        #expect(model.codePhase.isBusy)
        #expect(model.codeTarget == service.id)
        await pairing.task?.value
        #expect(model.codePhase == .done("Connected to Pixel 8"))
    }

    @Test func editingCodes() async {
        let model = await makeModel(nil)
        #expect(model.perform(.editPairingCode(text: "4 8 2-9a13999")) == .done)
        #expect(model.pairingCodeDraft == "482913")
        model.perform(.editManualCode(text: "٤٥٦12"))
        #expect(model.manualCodeDraft == "12") // ASCII digits only
        #expect(model.pairingCodeDraft == "482913")
    }

    @Test func pairCode() async throws {
        let (adb, model, service) = try await codeWorld()
        #expect(model.perform(.pairCode(serviceId: "gone", code: "123456")) == .ignored("no pairing service gone"))
        for bad in ["12345", "1234567", "12345a", "12 345", ""] {
            #expect(model.perform(.pairCode(serviceId: service.id, code: bad)) == .ignored("not a 6-digit code"))
        }
        #expect(await adb.commands(named: "pair").isEmpty)

        let first = model.run(.pairCode(serviceId: service.id, code: "123456"))
        #expect(first.result == .done)
        #expect(model.perform(.pairCode(serviceId: service.id, code: "123456")) == .ignored("busy pairing"))
        await first.task?.value
        #expect(model.codePhase == .done("Connected to Pixel 8"))
        #expect(await adb.commands(named: "pair").count == 1)
    }

    @Test func pairSelected() async throws {
        let (adb, model, service) = try await codeWorld()
        #expect(model.perform(.pairSelected) == .ignored("no pairing service selected"))
        model.perform(.selectPairingService(id: service.id))
        model.perform(.editPairingCode(text: "1234"))
        #expect(model.perform(.pairSelected) == .ignored("not a 6-digit code"))
        model.perform(.editPairingCode(text: "123456"))
        let run = model.run(.pairSelected)
        #expect(run.result == .done)
        await run.task?.value
        #expect(model.codePhase == .done("Connected to Pixel 8"))
        #expect(await adb.commands(named: "pair").first?.last == "123456")
    }

    @Test func pairManually() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "HIDDEN", host: "10.0.0.7") }
        let dialog = try await adb.act { try $0.showPairingCode(serial: "HIDDEN", code: "654321") }

        #expect(model.perform(.pairManually(address: "10.0.0.7:\(dialog.port)", code: "65432")) == .ignored("not a 6-digit code"))
        let run = model.run(.pairManually(address: "10.0.0.7:\(dialog.port)", code: "654321"))
        #expect(run.result == .done)
        #expect(model.perform(.pairManually(address: "10.0.0.7:\(dialog.port)", code: "654321")) == .ignored("busy pairing"))
        await run.task?.value
        #expect(model.codeTarget == PairingModel.manualTarget)
        #expect(model.codePhase == .done("Connected to Pixel 8"))
    }

    @Test func connectNearby() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "PAIRED", autoConnect: false) }
        try await adb.act { try $0.update(serial: "PAIRED") { $0.paired = true } }
        await model.refresh()
        let id = try #require(model.nearby.first?.id)

        #expect(model.perform(.connect(nearbyId: "gone")) == .ignored("no nearby phone gone"))
        let run = model.run(.connect(nearbyId: id))
        #expect(run.result == .done)
        #expect(model.perform(.connect(nearbyId: id)) == .ignored("busy, or no adb"))
        await run.task?.value
        #expect(model.phones.count == 1)
        #expect(await adb.commands(named: "connect").count == 1)
    }

    @Test func disconnecting() async throws {
        let (adb, model, service) = try await codeWorld()
        await model.run(.pairCode(serviceId: service.id, code: "123456")).task?.value
        let phone = try #require(model.phones.first)
        let serial = try #require(phone.wifiTransports.first?.device.serial)

        #expect(model.perform(.disconnect(phoneId: "gone")) == .ignored("no phone gone"))
        #expect(model.perform(.disconnectTransport(serial: "gone")) == .ignored("no transport gone"))
        await model.run(.disconnect(phoneId: phone.id)).task?.value
        #expect(await adb.commands(named: "disconnect") == [["disconnect", serial]])
        #expect(model.phones.isEmpty)
    }

    @Test func disconnectATransport() async throws {
        let (adb, model, service) = try await codeWorld()
        await model.run(.pairCode(serviceId: service.id, code: "123456")).task?.value
        let serial = try #require(model.devices.first?.serial)
        let run = model.run(.disconnectTransport(serial: serial))
        #expect(run.result == .done)
        await run.task?.value
        #expect(await adb.commands(named: "disconnect") == [["disconnect", serial]])
        #expect(model.devices.isEmpty)
    }

    @Test func adbChoice() async {
        let model = await makeModel(SimulatedADB())
        let run = model.run(.useAdb(path: "/no/such/adb"))
        #expect(run.result == .done)
        await run.task?.value
        #expect(model.adbProblem?.hasPrefix("There's no adb at /no/such/adb") == true)

        let automatic = model.run(.useAutomaticAdb)
        #expect(automatic.result == .done)
        #expect(model.adbProblem == nil)
        await automatic.task?.value
        #expect(model.adbPath == "/simulated/adb")
    }

    @Test func restartingTheServer() async {
        #expect(await makeModel(nil).perform(.restartAdbServer) == .ignored("no adb"))
        #expect(await makeModel(nil).perform(.disconnectTransport(serial: "x")) == .ignored("no transport x"))

        let adb = SimulatedADB()
        let model = await makeModel(adb)
        let run = model.run(.restartAdbServer)
        #expect(run.result == .done)
        await run.task?.value
        #expect(await adb.commands(named: "kill-server").count == 1)
    }
}
