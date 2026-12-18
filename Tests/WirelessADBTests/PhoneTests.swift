import ADBSimulator
import Foundation
import Testing
@testable import WirelessADBCore

@Suite("Phone details")
struct DeviceInfoTests {
    /// Verbatim from a Pixel 6 on Android 17, on a wireless charger at 100%.
    static let pixel6 = """
        Google
        Pixel 6
        17
        37
        1A031FDF6004L3
          AC powered: false
          USB powered: false
          Wireless powered: true
          Dock powered: false
          status: 4
          level: 100

        """

    @Test func parsesARealPhone() {
        let info = DeviceInfo.parse(Self.pixel6)
        #expect(info == DeviceInfo(manufacturer: "Google", model: "Pixel 6", androidVersion: "17", apiLevel: "37",
                                   hardwareSerial: "1A031FDF6004L3", batteryLevel: 100, batteryStatus: 4,
                                   powerSource: "Wireless"))
        #expect(info.androidDescription == "Android 17 (API 37)")
        #expect(info.batteryDescription == "100%, on wireless power")
    }

    @Test func missingPropertiesAndNoBattery() {
        let info = DeviceInfo.parse("samsung\r\nSM-S921B\r\n\r\n\r\n\r\n")
        #expect(info.manufacturer == "samsung")
        #expect(info.model == "SM-S921B")
        #expect(info.androidVersion == nil && info.hardwareSerial == nil)
        #expect(info.androidDescription == nil)
        #expect(info.batteryDescription == nil)
    }

    @Test(arguments: [
        (82, 2, "USB", "82%, charging (USB)"),
        (40, 2, "AC", "40%, charging (charger)"),
        (55, 2, nil, "55%, charging"),
        (60, 4, "AC", "60%, plugged into a charger"),
        (90, 5, "Dock", "90%, plugged into a dock"),
        (47, 3, nil, "47%"),
    ] as [(Int, Int, String?, String)])
    func batteryWording(level: Int, status: Int, source: String?, expected: String) {
        let info = DeviceInfo(batteryLevel: level, batteryStatus: status, powerSource: source)
        #expect(info.batteryDescription == expected)
    }
}

@Suite("One row per phone")
struct PhoneGroupingTests {
    let usb = ADBDevice(serial: "1A031FDF6004L3", state: "device", model: "Pixel_6", product: "oriole")
    let mdns = ADBDevice(serial: "adb-1A031FDF6004L3-9ZcBAZ._adb-tls-connect._tcp", state: "device", model: "Pixel_6", product: "oriole")
    let connect = MdnsService(name: "adb-1A031FDF6004L3-9ZcBAZ", kind: .connect, host: "192.168.0.228", port: 34011)

    /// What this Mac's adb listed for the Pixel 6 over USB and Wi-Fi at once.
    @Test func usbAndWifiOfTheSamePhone() throws {
        let phones = Phone.group(devices: [mdns, usb], info: [:], services: [connect])
        let phone = try #require(phones.first)
        #expect(phones.count == 1)
        #expect(phone.name == "Pixel 6")
        #expect(phone.serialNumber == "1A031FDF6004L3")
        #expect(phone.transports.map(\.link) == [.usb, .wifi])
        #expect(phone.wifiTransports.first?.address == "192.168.0.228:34011")
    }

    @Test func detailsNameThePhone() {
        let info = DeviceInfo.parse(DeviceInfoTests.pixel6)
        let phones = Phone.group(devices: [mdns], info: [mdns.serial: info], services: [connect])
        #expect(phones.first?.name == "Google Pixel 6")
        #expect(phones.first?.info?.batteryLevel == 100)
    }

    @Test func hardwareSerialJoinsAnIpPortTransport() {
        // `adb connect 192.168.0.228:34011` names the transport by address; the phone's details give its serial.
        let ipPort = ADBDevice(serial: "192.168.0.228:34011", state: "device", model: "Pixel_6")
        let info = DeviceInfo(hardwareSerial: "1A031FDF6004L3")
        let phones = Phone.group(devices: [usb, ipPort], info: [ipPort.serial: info], services: [])
        #expect(phones.count == 1)
        #expect(phones[0].transports.map(\.device.serial) == ["1A031FDF6004L3", "192.168.0.228:34011"])
    }

    @Test func connectServiceJoinsAnIpPortTransport() {
        let ipPort = ADBDevice(serial: "192.168.0.228:34011", state: "device", model: "Pixel_6")
        let phones = Phone.group(devices: [usb, ipPort], info: [:], services: [connect])
        #expect(phones.count == 1)
    }

    @Test func staleTransportAtTheSameAddressFoldsIn() {
        // Wireless debugging was toggled: the port changed, and adb still lists the old one as offline.
        let stale = ADBDevice(serial: "192.168.0.228:40999", state: "offline")
        let phones = Phone.group(devices: [mdns, stale], info: [:], services: [connect])
        #expect(phones.count == 1)
        #expect(phones[0].transports.last?.device.serial == "192.168.0.228:40999")
        #expect(phones[0].isOnline)
    }

    @Test func staleTransportByModelOnlyWhenUnambiguous() {
        let stale = ADBDevice(serial: "10.1.1.1:5555", state: "offline", model: "Pixel_6")
        #expect(Phone.group(devices: [mdns, stale], info: [:], services: [connect]).count == 1)

        let otherPixel6 = ADBDevice(serial: "adb-ZZZ999-abc._adb-tls-connect._tcp", state: "device", model: "Pixel_6")
        #expect(Phone.group(devices: [mdns, otherPixel6, stale], info: [:], services: [connect]).count == 3)
    }

    @Test func differentPhonesStaySeparateOnlineFirst() {
        let samsung = ADBDevice(serial: "R5CW31XYZ9A", state: "device", model: "SM_S921B")
        let unauthorized = ADBDevice(serial: "0A1B2C3D", state: "unauthorized")
        let phones = Phone.group(devices: [unauthorized, samsung, usb], info: [:], services: [])
        #expect(phones.map(\.name) == ["Pixel 6", "SM S921B", "0A1B2C3D"])
        #expect(!phones[2].isOnline)
    }

    @Test(arguments: [
        ("samsung", "SM-S921B", "Samsung SM-S921B"),
        ("Google", "Pixel 8", "Google Pixel 8"),
        ("OnePlus", "OnePlus 12", "OnePlus 12"),
    ])
    func names(maker: String, model: String, expected: String) {
        let d = ADBDevice(serial: "S", state: "device")
        let phone = Phone.group(devices: [d], info: ["S": DeviceInfo(manufacturer: maker, model: model)], services: [])[0]
        #expect(phone.name == expected)
    }

    @Test func adbWifiQrSessionsAreNotPairingCodePhones() {
        #expect(MdnsService(name: "debug-795b083a", kind: .pairing, host: "h", port: 1).isQrSession)
    }
}

@Suite("Phones in the app")
@MainActor
struct PhoneModelTests {
    @Test func pairedOverWifiWhilePluggedIn() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        let phone = await adb.act {
            var p = $0.addPhone(serial: "1A031FDF6004L3", model: "Pixel_6")
            p.usbConnected = true
            return p
        }
        try await adb.act { sim in
            try sim.update(serial: phone.serial) {
                $0.usbConnected = true
                $0.androidVersion = "17"
                $0.apiLevel = "37"
                $0.batteryLevel = 64
                $0.batteryStatus = 2
                $0.powerSource = "USB"
            }
            try sim.showPairingCode(serial: phone.serial, code: "123456")
        }
        await model.refresh()
        #expect(model.phones.count == 1)
        #expect(model.phones[0].transports.map(\.link) == [.usb])

        await model.pair(service: model.pairingServices[0], code: "123456")?.value

        let row = try #require(model.phones.first)
        #expect(model.phones.count == 1) // still one row, now with two ways in
        #expect(row.transports.map(\.link) == [.usb, .wifi])
        #expect(row.name == "Google Pixel 6")
        #expect(row.info?.androidDescription == "Android 17 (API 37)")
        #expect(row.info?.batteryDescription == "64%, charging (USB)")

        await model.disconnect(row)?.value
        #expect(model.phones.count == 1)
        #expect(model.phones[0].transports.map(\.link) == [.usb]) // the cable stays
    }

    @Test func detailsAreRefreshed() async throws {
        let adb = SimulatedADB()
        let model = PairingModel(
            timing: .init(pollInterval: .milliseconds(10), connectCheckInterval: .milliseconds(20),
                          checksBeforeManualConnect: 5, connectChecks: 15, pairTimeout: 5, deviceInfoMaxAge: 0.05),
            defaults: .isolated(), makeRunner: { _ in adb })
        await model.setUp()
        try await adb.act { sim in
            sim.addPhone(serial: "P")
            try sim.update(serial: "P") { $0.usbConnected = true; $0.batteryLevel = 50 }
        }
        await model.refresh()
        #expect(model.phones.first?.info?.batteryLevel == 50)

        try await adb.act { try $0.update(serial: "P") { $0.batteryLevel = 49 } }
        await model.refresh()
        #expect(model.phones.first?.info?.batteryLevel == 50) // not asked again yet

        try await Task.sleep(for: .milliseconds(80))
        await model.refresh()
        #expect(model.phones.first?.info?.batteryLevel == 49)
    }

    @Test func detailsAreNotAskedOnEveryPoll() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        try await adb.act { sim in
            sim.addPhone(serial: "P")
            try sim.update(serial: "P") { $0.usbConnected = true }
        }
        for _ in 0..<5 { await model.refresh() }
        #expect(await adb.commands.filter { $0.contains("shell") }.count == 1)
    }

    @Test func staleTransportShowsUnderItsPhone() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        let phone = await adb.act { $0.addPhone(serial: "S1", host: "10.0.0.5") }
        try await adb.act { sim in
            try sim.update(serial: "S1") {
                $0.paired = true
                $0.connectedAs = "\(phone.guid)._adb-tls-connect._tcp"
                $0.staleTransports = ["10.0.0.5:39999"]
            }
        }
        await model.refresh()
        #expect(model.phones.count == 1)
        #expect(model.phones[0].transports.map(\.device.state) == ["device", "offline"])

        await model.disconnect(model.phones[0])?.value // also clears the stale one
        #expect(model.phones.isEmpty)
    }

    @Test func anotherToolsQrSessionIsNotListed() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        await adb.act { $0.addPhone(serial: "P") }
        try await adb.act { try $0.scanQr(serial: "P", payload: "WIFI:T:ADB;S:debug-795b083a;P:c77ff50cfc7959a8;;") }
        await model.refresh()
        #expect(model.pairingServices.isEmpty)
    }
}

@Suite("Steady addresses")
@MainActor
struct SteadyAddressTests {
    /// Real adb 37 sometimes leaves a phone out of `adb mdns services` for one poll.
    @Test func addressSurvivesAFlakyMdnsList() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        let phone = await adb.act { $0.addPhone(serial: "1A031FDF6004L3", host: "192.168.0.228") }
        try await adb.act { sim in
            try sim.update(serial: phone.serial) { $0.paired = true; $0.connectedAs = "\(phone.guid)._adb-tls-connect._tcp" }
        }
        await model.refresh()
        let address = "192.168.0.228:\(phone.connectPort)"
        #expect(model.phones.first?.wifiTransports.first?.address == address)

        await adb.act { $0.mdnsDropsConnectServices = true }
        for _ in 0..<3 {
            await model.refresh()
            #expect(model.phones.first?.wifiTransports.first?.address == address)
        }
    }

    @Test func forgottenOnceTheConnectionIsGone() async throws {
        let adb = SimulatedADB()
        let model = await makeModel(adb)
        let phone = await adb.act { $0.addPhone(serial: "S", host: "10.0.0.9") }
        try await adb.act { sim in
            try sim.update(serial: "S") { $0.paired = true; $0.connectedAs = "\(phone.guid)._adb-tls-connect._tcp" }
        }
        await model.refresh()
        await model.disconnect(model.phones[0])?.value
        #expect(model.phones.isEmpty)

        // It comes back, but adb's list is flaky right now: no stale address from before.
        await adb.act { $0.mdnsDropsConnectServices = true }
        try await adb.act { sim in try sim.update(serial: "S") { $0.connectedAs = "\(phone.guid)._adb-tls-connect._tcp" } }
        await model.refresh()
        #expect(model.phones.first?.wifiTransports.first?.address == nil)
    }
}
