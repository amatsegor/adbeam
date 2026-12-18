import ADBSimulator
import Foundation
import Testing
@testable import WirelessADBCore

/// An adb that answers with fixed output, for states the simulator doesn't make (unauthorized, offline) and
/// for the golden snapshot (no random names or ports).
struct CannedADB: ADBRunning {
    var path = "/canned/adb"
    var devices = ""
    var mdns = ""
    /// `adb -s <serial> shell …` output (DeviceInfo.shellCommand) per serial.
    var info: [String: String] = [:]

    func run(_ args: [String], timeout: TimeInterval) async -> CommandResult {
        switch args.first {
        case "version":
            return CommandResult(status: 0, stdout: "Android Debug Bridge version 1.0.41\nVersion 37.0.0-14910828\nInstalled as \(path)\n")
        case "devices":
            return CommandResult(status: 0, stdout: "List of devices attached\n\(devices)\n")
        case "mdns" where args.dropFirst().first == "check":
            return CommandResult(status: 0, stdout: "mdns daemon version [Openscreen discovery 0.0.0]\n")
        case "mdns":
            return CommandResult(status: 0, stdout: "List of discovered mdns services\n\(mdns)\n")
        case "-s":
            guard let text = info[args[1]] else { return CommandResult(status: 1, stdout: "", stderr: "error: closed") }
            return CommandResult(status: 0, stdout: text)
        default:
            return CommandResult(status: 0, stdout: "")
        }
    }
}

@MainActor
func makeModel(canned adb: CannedADB) async -> PairingModel {
    let model = PairingModel(timing: .fast, defaults: .isolated(), makeRunner: { _ in adb })
    await model.setUp()
    await model.refresh()
    return model
}

/// The test file's folder, for the JSON fixtures (Tests/WirelessADBTests/Fixtures, read by path).
func fixtureURL(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
}

@Suite("What the UIs get: ViewState")
@MainActor
struct ViewStateTests {
    /// A Pixel 6 on USB and Wi-Fi, an unauthorized phone, a stale Wi-Fi transport; nearby, one phone showing a
    /// pairing code and one ready to connect.
    static let busyDesk = CannedADB(
        devices: """
        1A031FDF6004L3         device usb:1-1 product:oriole model:Pixel_6 device:oriole transport_id:1
        adb-1A031FDF6004L3-AbCdEf._adb-tls-connect._tcp device product:oriole model:Pixel_6 device:oriole transport_id:2
        0A1B2C3D               unauthorized usb:1-2 transport_id:3
        192.168.1.40:5555      offline transport_id:4
        """,
        mdns: """
        adb-1A031FDF6004L3-AbCdEf\t_adb-tls-connect._tcp\t192.168.1.20:40101
        adb-R5CT1234-XyZabc\t_adb-tls-pairing._tcp\t192.168.1.21:37123
        adb-SM0001-QwErTy\t_adb-tls-connect._tcp\t192.168.1.22:40555
        """,
        info: [
            "1A031FDF6004L3": DeviceInfoTests.pixel6.replacingOccurrences(of: "level: 100", with: "level: 24")
                .replacingOccurrences(of: "Wireless powered: true", with: "Wireless powered: false")
                .replacingOccurrences(of: "status: 4", with: "status: 3"),
            "adb-1A031FDF6004L3-AbCdEf._adb-tls-connect._tcp": DeviceInfoTests.pixel6,
        ])

    @Test func adbMissing() async {
        let state = ViewState(await makeModel(nil))
        #expect(state.banner?.severity == .warning)
        #expect(state.banner?.action == .init(kind: .chooseAdb, title: Wording.chooseAdb))
        #expect(state.banner?.message.hasPrefix("adb wasn't found") == true)
        #expect(state.footer.adbSummary == "adb not found")
        #expect(state.settings == .init(inUse: "not found", problem: nil, customAdbPath: nil,
                                        canUseAutomatic: false, canRestart: false))
        #expect(state.phones.isEmpty)
        #expect(state.nearby.phones.isEmpty)
        #expect(state.abi == 1)
        #expect(state.texts == ViewState.Texts())
    }

    @Test func adbFound() async {
        let state = ViewState(await makeModel(SimulatedADB()))
        #expect(state.banner == nil)
        #expect(state.footer.adbSummary.hasPrefix("adb ") && state.footer.adbSummary.hasSuffix(" · /simulated/adb"))
        #expect(state.settings.inUse.hasPrefix("/simulated/adb\n"))
        #expect(state.settings.canRestart)
        #expect(!state.settings.canUseAutomatic)
    }

    @Test func qrWaitingLiveAndPaused() async {
        let model = await makeModel(SimulatedADB())
        var state = ViewState(model)
        #expect(state.scan == .init(alwaysDiscover: true, isDiscovering: true, canStop: false))
        #expect(state.qr.payload == model.qrPayload)
        #expect(state.qr.look == .live)
        #expect(!state.qr.showButton)
        #expect(state.qr.badge == .none)
        #expect(state.qr.status == .init(indicator: .progress, text: Wording.waitingForScan, secondary: true, selectable: false))
        #expect(state.qr.showNewCode)
        #expect(!state.qr.showPairAnother)
        #expect(state.code.empty == .scanning)
        #expect(state.nearby.scanning)

        model.alwaysDiscover = false
        state = ViewState(model)
        #expect(state.qr.look == .paused)
        #expect(state.qr.showButton)
        #expect(!state.qr.showNewCode)
        #expect(state.qr.status == .init(indicator: .none, text: Wording.notScanning, secondary: true, selectable: false))
        #expect(state.code.empty == .notScanning)
        #expect(!state.nearby.scanning)
        #expect(!state.scan.canStop)

        model.discoverForPairing()
        state = ViewState(model)
        #expect(state.scan == .init(alwaysDiscover: false, isDiscovering: true, canStop: true))
        #expect(state.qr.look == .live)
        #expect(state.qr.showNewCode)
    }

    @Test func qrScannedAndPaired() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        let phone = await adb.act { $0.addPhone(serial: "R5CT1234", model: "Pixel_8") }
        let payload = model.qrPayload
        try await adb.act { try $0.scanQr(serial: phone.serial, payload: payload) }
        await model.refresh()

        let state = ViewState(model)
        #expect(state.qr.look == .busy)
        #expect(state.qr.badge == .success)
        #expect(state.qr.status == .init(indicator: .success, text: "Connected to Pixel 8", secondary: false, selectable: false))
        #expect(state.qr.showPairAnother)
        #expect(!state.qr.showNewCode && !state.qr.showButton)
    }

    @Test func phaseLines() {
        #expect(ViewState.PhaseLine(.idle, waiting: "x") == nil)
        #expect(ViewState.PhaseLine(.pairing("10.0.0.2:5"), waiting: "")
            == .init(indicator: .progress, text: "Pairing with 10.0.0.2:5…", secondary: false, selectable: false))
        #expect(ViewState.PhaseLine(.failed("nope"), waiting: "")
            == .init(indicator: .failure, text: "nope", secondary: false, selectable: true))
    }

    @Test func codeFlow() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "A-PHONE") }
        await adb.act { $0.addPhone(serial: "B-PHONE") }
        try await adb.act { _ = try $0.showPairingCode(serial: "A-PHONE", code: "111111") }
        try await adb.act { _ = try $0.showPairingCode(serial: "B-PHONE", code: "222222") }
        await model.refresh()

        var state = ViewState(model)
        #expect(state.code.services.map(\.name) == ["A-PHONE", "B-PHONE"])
        #expect(state.code.services.allSatisfy { !$0.selected })
        #expect(state.code.empty == nil)
        #expect(state.code.codeLength == 6)
        let b = model.pairingServices[1]
        #expect(state.code.services[1].address == b.address)

        model.perform(.selectPairingService(id: b.id))
        model.perform(.editPairingCode(text: "22 22-22x9"))
        state = ViewState(model)
        #expect(state.code.services.map(\.selected) == [false, true])
        #expect(state.code.draft == "222222")
        #expect(state.code.selectedPhase == nil)

        await model.run(.pairSelected).task?.value
        state = ViewState(model)
        #expect(!state.code.busy)
        // The dialog closed after pairing: the result moves from the row to the detached line.
        #expect(state.code.services.map(\.name) == ["A-PHONE"])
        #expect(state.code.selectedPhase == nil)
        #expect(state.code.detachedPhase?.indicator == .success)
        #expect(state.code.detachedPhase?.text == "Connected to Pixel 8")
        #expect(state.code.manualPhase == nil)
    }

    @Test func codeResultUnderTheSelectedRow() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "P") }
        try await adb.act { _ = try $0.showPairingCode(serial: "P", code: "111111") }
        await model.refresh()
        let id = try #require(model.pairingServices.first?.id)

        model.perform(.selectPairingService(id: id))
        await model.run(.pairCode(serviceId: id, code: "999999")).task?.value
        let state = ViewState(model)
        #expect(state.code.selectedPhase == .init(indicator: .failure, text: "The phone rejected the code. Check it and try again.",
                                                  secondary: false, selectable: true))
        #expect(state.code.detachedPhase == nil)
    }

    @Test func manualAddressError() async {
        let model = await makeModel(SimulatedADB())
        model.perform(.editManualCode(text: "１２3456789"))
        model.perform(.pairManually(address: "garbage", code: "123456"))
        let state = ViewState(model)
        #expect(state.code.manualDraft == "345678") // ASCII digits only, six at most
        #expect(state.code.manualPhase == .init(indicator: .failure, text: "Enter the address as IP:port, e.g. 192.168.1.20:37123",
                                                secondary: false, selectable: true))
        #expect(state.code.selectedPhase == nil && state.code.detachedPhase == nil)
    }

    @Test func phonesConnectedOfflineUnauthorized() async throws {
        let state = ViewState(await makeModel(canned: Self.busyDesk))
        #expect(state.phones.count == 3)

        let pixel = try #require(state.phones.first { $0.serial == "1A031FDF6004L3" })
        #expect(pixel.name == "Google Pixel 6")
        #expect(pixel.online)
        #expect(pixel.status == .init(text: "online", health: .online))
        #expect(pixel.disconnect == .init(title: "Disconnect Wi-Fi",
                                          help: "adb disconnect adb-1A031FDF6004L3-AbCdEf._adb-tls-connect._tcp"))
        #expect(pixel.system == "Android 17 · API 37")
        #expect(pixel.connectionsLabel == "Connections")
        #expect(pixel.transports.map(\.link) == [.usb, .wifi])
        #expect(pixel.transports.map(\.label) == ["USB", "Wi-Fi · 192.168.1.20:40101"])
        #expect(pixel.transports.allSatisfy { $0.online })
        #expect(pixel.problems.isEmpty)
        #expect(!pixel.readingDetails)
        let battery = try #require(pixel.battery)
        #expect(battery.level == 24 || battery.level == 100) // either transport's details
        #expect(battery.step == min((battery.level + 5) / 10, 10))
        #expect(battery.state == (battery.level == 24 ? .low : .normal))

        let unauthorized = try #require(state.phones.first { $0.transports.first?.serial == "0A1B2C3D" })
        #expect(unauthorized.status == .init(text: "unauthorized", health: .attention))
        #expect(!unauthorized.online)
        #expect(unauthorized.disconnect == nil)
        #expect(unauthorized.battery == nil && unauthorized.system == nil)
        #expect(unauthorized.problems.first?.hasPrefix("Unlock the phone") == true)

        let offline = try #require(state.phones.first { $0.transports.first?.serial == "192.168.1.40:5555" })
        #expect(offline.status == .init(text: "offline", health: .attention))
        #expect(offline.disconnect?.title == "Disconnect")
        #expect(offline.transports == [.init(serial: "192.168.1.40:5555", label: "Wi-Fi · 192.168.1.40:5555 · offline",
                                             link: .wifi, online: false)])
        #expect(offline.problems.first?.hasPrefix("adb lost this phone") == true)
    }

    @Test func batterySteps() {
        func step(_ level: Int, charging: Bool = false) -> ViewState.PhoneState.Battery? {
            let info = DeviceInfo(batteryLevel: level, batteryStatus: charging ? 2 : 3)
            let device = ADBDevice(serial: "S", state: "device")
            let phone = Phone(id: "S", transports: [.init(device: device, link: .usb, address: nil)], info: info,
                              serialNumber: nil)
            return ViewState.PhoneState(phone).battery
        }
        #expect(step(0)?.step == 0)
        #expect(step(4)?.step == 0)
        #expect(step(5)?.step == 1)
        #expect(step(15)?.state == .critical)
        #expect(step(30)?.state == .low)
        #expect(step(94)?.step == 9)
        #expect(step(100)?.step == 10)
        #expect(step(50, charging: true)?.state == .charging)
    }

    @Test func nearbyPhones() async throws {
        let state = ViewState(await makeModel(canned: Self.busyDesk))
        #expect(state.nearby.scanning)
        let pairing = try #require(state.nearby.phones.first { $0.kind == .waitingToPair })
        #expect(pairing.name == "R5CT1234")
        #expect(pairing.pairingServiceId == state.code.services.first?.id)
        #expect(pairing.action == .init(title: "Pair…", help: Wording.pairHelp, enabled: true))
        let ready = try #require(state.nearby.phones.first { $0.kind == .readyToConnect })
        #expect(ready.subtitle == "192.168.1.22:40555 · ready to connect")
        #expect(ready.pairingServiceId == nil)
        #expect(ready.action == .init(title: "Connect", help: "adb connect 192.168.1.22:40555", enabled: true))
        #expect(!ready.busy && ready.failure == nil)
    }

    @Test func nearbyConnectFailure() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "STRANGER", autoConnect: false) }
        await model.refresh()
        let id = try #require(model.nearby.first?.id)

        await model.run(.connect(nearbyId: id)).task?.value
        let entry = try #require(ViewState(model).nearby.phones.first)
        #expect(entry.failure?.contains("isn't paired") == true)
        #expect(!entry.busy && entry.action.enabled)
    }

    @Test func stepRunsAndCredit() {
        #expect(Wording.stepRuns("Tap **Pair device with QR code** and scan this code") == [
            .init(text: "Tap ", bold: false), .init(text: "Pair device with QR code", bold: true),
            .init(text: " and scan this code", bold: false),
        ])
        #expect(Wording.stepRuns("**Bold** start") == [.init(text: "Bold", bold: true), .init(text: " start", bold: false)])
        #expect(Wording.stepRuns("plain") == [.init(text: "plain", bold: false)])
        #expect(ViewState.Texts().codeSteps.count == Wording.codeSteps.count)
        #expect(Wording.creditBeforeFlag + " 🇺🇦" + Wording.creditAfterFlag == Wording.credit)
    }

    /// The JSON every UI reads, pinned for one full state (Fixtures/viewstate.json, made on macOS). Elsewhere
    /// some texts differ (`Wording.computer`, adb hints), so there only the shape is compared.
    @Test func goldenJSON() async throws {
        let model = await makeModel(canned: Self.busyDesk)
        model.perform(.selectPairingService(id: model.pairingServices.first?.id))
        model.perform(.editPairingCode(text: "12a34"))
        model.perform(.pairManually(address: "192.168.1.21", code: "123456")) // no port: a manual error line
        var state = ViewState(model)
        state.qr.payload = "WIFI:T:ADB;S:studio-0123456789;P:abcdefghijkl;;" // random per session

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(state)
        let json = String(decoding: data, as: UTF8.self) + "\n"
        let expected = try String(contentsOf: fixtureURL("viewstate.json"), encoding: .utf8)
        #if os(macOS)
        let same = json == expected
        #else
        let same = try Self.keyPaths(data) == Self.keyPaths(Data(expected.utf8))
        #endif
        if !same {
            let actual = FileManager.default.temporaryDirectory.appendingPathComponent("viewstate.actual.json")
            try ADB.write(Data(json.utf8), to: actual)
            Issue.record("viewstate.json differs; actual output in \(actual.path)")
        }
        // And the fixture reads back as a ViewState (the same one on macOS).
        let decoded = try JSONDecoder().decode(ViewState.self, from: Data(expected.utf8))
        #if os(macOS)
        #expect(decoded == state)
        #endif
        _ = decoded
    }

    /// Every key path in a JSON document ("phones.transports.link"), arrays folded.
    static func keyPaths(_ data: Data) throws -> Set<String> {
        func walk(_ value: Any, _ path: String, into paths: inout Set<String>) {
            if let object = value as? [String: Any] {
                for (key, child) in object {
                    let sub = path.isEmpty ? key : "\(path).\(key)"
                    paths.insert(sub)
                    walk(child, sub, into: &paths)
                }
            } else if let array = value as? [Any] {
                for child in array { walk(child, path, into: &paths) }
            }
        }
        var paths = Set<String>()
        walk(try JSONSerialization.jsonObject(with: data), "", into: &paths)
        return paths
    }
}
