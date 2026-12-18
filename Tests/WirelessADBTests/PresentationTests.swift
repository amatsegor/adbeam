import Foundation
import Testing
@testable import WirelessADBCore

/// The words and indicators every UI shows (Presentation.swift).
@Suite("What the UIs show")
struct PresentationTests {
    func transport(_ serial: String, _ state: String = "device", _ link: Phone.Link = .wifi,
                   address: String? = nil) -> Phone.Transport {
        Phone.Transport(device: ADBDevice(serial: serial, state: state, model: "Pixel_8"), link: link, address: address)
    }

    func phone(_ transports: [Phone.Transport], info: DeviceInfo? = nil) -> Phone {
        Phone(id: "P", transports: transports, info: info, serialNumber: info?.hardwareSerial)
    }

    @Test func phoneStatus() {
        #expect(phone([transport("a")]).status.text == "online")
        #expect(phone([transport("a")]).status.health == .online)
        #expect(phone([transport("a", "unauthorized", .usb)]).status.text == "unauthorized")
        #expect(phone([transport("a", "offline")]).status == ("offline", .attention))
    }

    @Test func systemAndConnections() {
        let info = DeviceInfo(androidVersion: "16", apiLevel: "36")
        let p = phone([transport("R5CT", "device", .usb), transport("10.0.0.2:5555", address: "10.0.0.2:5555")], info: info)
        #expect(p.systemDescription == "Android 16 · API 36")
        #expect(p.connectionsLabel == "Connections")
        #expect(p.transports.map(\.label) == ["USB", "Wi-Fi · 10.0.0.2:5555"])
        #expect(p.disconnectTitle == "Disconnect Wi-Fi")
        #expect(p.disconnectHelp == "adb disconnect 10.0.0.2:5555")
        #expect(!p.isReadingDetails)

        let wifiOnly = phone([transport("10.0.0.2:5555")])
        #expect(wifiOnly.disconnectTitle == "Disconnect")
        #expect(wifiOnly.connectionsLabel == "Connection")
        #expect(wifiOnly.systemDescription == nil)
        #expect(wifiOnly.isReadingDetails)

        #expect(phone([transport("R5CT", "device", .usb)]).disconnectTitle == nil) // nothing to disconnect over USB
        #expect(transport("x:1", "offline").label == "Wi-Fi · offline")
    }

    @Test func problems() {
        #expect(phone([transport("a", "unauthorized", .usb)]).problems
            == ["Unlock the phone and allow USB debugging for this \(Wording.computer) when it asks."])
        #expect(phone([transport("a", "offline")]).problems.first?.hasPrefix("adb lost this phone") == true)
        #expect(phone([transport("a"), transport("b", "offline")]).problems.isEmpty) // online through another transport
        #expect(phone([transport("a", "no permissions", .usb)]).problems.first?.hasPrefix("adb isn't allowed") == true)
    }

    @Test func battery() {
        #expect(DeviceInfo(batteryLevel: 80, batteryStatus: 2).batteryState == .charging)
        #expect(DeviceInfo(batteryLevel: 80).batteryState == .normal)
        #expect(DeviceInfo(batteryLevel: 30).batteryState == .low)
        #expect(DeviceInfo(batteryLevel: 15).batteryState == .critical)
        #expect(DeviceInfo().batteryState == nil)
    }

    @Test func nearby() {
        let pairing = NearbyPhone(service: MdnsService(name: "adb-R5CT-x", kind: .pairing, host: "10.0.0.2", port: 41000),
                                  kind: .waitingToPair)
        #expect(pairing.subtitle == "10.0.0.2:41000 · waiting to pair")
        #expect(pairing.actionTitle == "Pair…")
        let usb = NearbyPhone(service: MdnsService(name: "adb-R5CT-x", kind: .connect, host: "10.0.0.2", port: 5555),
                              kind: .readyToConnect, onUsb: true)
        #expect(usb.actionTitle == "Connect Wi-Fi")
        #expect(usb.stateDescription == "on USB, not on Wi-Fi")
        #expect(usb.actionHelp == "adb connect 10.0.0.2:5555")
    }

    @Test func phases() {
        typealias Phase = PairingModel.Phase
        #expect(Phase.idle.line(waiting: "w") == nil)
        #expect(Phase.idle.indicator == .none)
        #expect(Phase.waiting.line(waiting: "Waiting…") == "Waiting…")
        #expect(Phase.pairing("1.2.3.4:5").line(waiting: "") == "Pairing with 1.2.3.4:5…")
        #expect(Phase.connecting("1.2.3.4").line(waiting: "") == "Paired. Connecting to 1.2.3.4…")
        #expect(Phase.done("Connected to Pixel 9").indicator == .success)
        #expect(Phase.failed("No").indicator == .failure)
        #expect(Phase.pairing("x").indicator == .progress)
    }

    @Test func pairingCodeField() {
        #expect(Wording.pairingCode("12a3 45-678") == "123456")
        #expect(Wording.pairingCode("١٢٣") == "") // ASCII digits only
    }

    @Test @MainActor func bannerWhenAdbIsMissing() async {
        let model = PairingModel(timing: .fast, defaults: .isolated(), makeRunner: { _ in nil })
        await model.setUp()
        #expect(model.banner?.action == .chooseAdb)
        #expect(model.banner?.message.contains(Wording.installAdb) == true)
        #expect(model.adbSummary == "adb not found")
    }

    @Test @MainActor func noBannerWhenAllIsWell() async {
        let sim = SimulatedADBForPresentation()
        let model = PairingModel(timing: .fast, defaults: .isolated(), makeRunner: { _ in sim })
        await model.setUp()
        #expect(model.banner == nil)
        #expect(model.adbSummary.hasPrefix("adb 99.0.0 · "))
    }
}

/// Just enough adb for `setUp()` to succeed.
private struct SimulatedADBForPresentation: ADBRunning {
    var path: String { ADB.path("sdk", ADB.executableName) }
    func run(_ args: [String], timeout: TimeInterval) async -> CommandResult {
        switch args.first {
        case "version": CommandResult(status: 0, stdout: "Android Debug Bridge version 1.0.41\nVersion 99.0.0\n")
        case "mdns": CommandResult(status: 0, stdout: "mdns daemon version [test]\n")
        default: CommandResult(status: 0, stdout: "")
        }
    }
}
