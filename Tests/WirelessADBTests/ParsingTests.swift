import Testing
@testable import WirelessADBCore

@Suite("Parsing adb output")
struct ParsingTests {
    @Test func mdnsServicesOfEveryKind() {
        let text = """
        List of discovered mdns services
        adb-R5CT1234-AbCdEf\t_adb-tls-connect._tcp\t192.168.1.20:40101
        adb-R5CT1234-AbCdEf\t_adb-tls-pairing._tcp.\t192.168.1.20:37123
        studio-x1Y2z3W4v5\t_adb-tls-pairing._tcp\t192.168.1.21:41000
        emulator-legacy\t_adb._tcp\t192.168.1.30:5555
        """
        let services = ADB.parseMdnsServices(text)
        #expect(services == [
            MdnsService(name: "adb-R5CT1234-AbCdEf", kind: .connect, host: "192.168.1.20", port: 40101),
            MdnsService(name: "adb-R5CT1234-AbCdEf", kind: .pairing, host: "192.168.1.20", port: 37123),
            MdnsService(name: "studio-x1Y2z3W4v5", kind: .pairing, host: "192.168.1.21", port: 41000),
            MdnsService(name: "emulator-legacy", kind: .legacy, host: "192.168.1.30", port: 5555),
        ])
    }

    @Test func mdnsIgnoresJunkAndUnknownTypes() {
        let text = """
        List of discovered mdns services

        something\t_unknown._tcp\t10.0.0.1:1
        no-port\t_adb-tls-pairing._tcp\t10.0.0.1
        bad-port\t_adb-tls-pairing._tcp\t10.0.0.1:abc
        * daemon started successfully
        """
        #expect(ADB.parseMdnsServices(text).isEmpty)
    }

    @Test func mdnsIPv6() {
        let s = ADB.parseMdnsServices("adb-X-Y\t_adb-tls-pairing._tcp\t[fe80::1]:37000")
        #expect(s.first?.host == "fe80::1")
        #expect(s.first?.port == 37000)
        #expect(s.first?.address == "[fe80::1]:37000")
    }

    @Test func devicesWithProperties() {
        let text = """
        * daemon not running; starting now at tcp:5037
        * daemon started successfully
        List of devices attached
        adb-R5CT1234-AbCdEf._adb-tls-connect._tcp device product:shiba model:Pixel_8 device:shiba transport_id:3
        192.168.1.40:5555      offline transport_id:4
        0A1B2C3D               unauthorized usb:1-1 transport_id:5
        emulator-5554          device product:sdk_gphone64_arm64 model:sdk_gphone64_arm64 device:emu64a transport_id:1

        """
        let devices = ADB.parseDevices(text)
        #expect(devices.map(\.serial) == [
            "adb-R5CT1234-AbCdEf._adb-tls-connect._tcp", "192.168.1.40:5555", "0A1B2C3D", "emulator-5554",
        ])
        #expect(devices[0].displayName == "Pixel 8")
        #expect(devices[0].isWireless && devices[0].isOnline)
        #expect(devices[1].isWireless && !devices[1].isOnline)
        #expect(!devices[2].isWireless && devices[2].state == "unauthorized")
        #expect(devices[2].displayName == "0A1B2C3D")
        #expect(!devices[3].isWireless)
    }

    @Test func noDevices() {
        #expect(ADB.parseDevices("List of devices attached\n\n").isEmpty)
    }

    @Test func serialHintFromPhoneServiceName() {
        func hint(_ name: String) -> String? { MdnsService(name: name, kind: .pairing, host: "h", port: 1).deviceSerialHint }
        #expect(hint("adb-R5CT1234-AbCdEf") == "R5CT1234")
        #expect(hint("adb-SER-IAL-xyz") == "SER-IAL")
        #expect(hint("studio-abc") == nil)
        #expect(hint("adb-nohyphen") == nil)
    }

    @Test func qrSessionsAreRecognised() {
        #expect(MdnsService(name: "studio-abcdefghij", kind: .pairing, host: "h", port: 1).isQrSession)
        #expect(!MdnsService(name: "adb-R5CT-abc", kind: .pairing, host: "h", port: 1).isQrSession)
    }

    @Test func qrPayloadRoundTrip() throws {
        let payload = ADB.qrPayload(serviceName: "studio-abc", password: "p@ss!*/<>{}")
        #expect(payload == "WIFI:T:ADB;S:studio-abc;P:p@ss!*/<>{};;")
        let parsed = try #require(ADB.parseQrPayload(payload))
        #expect(parsed.serviceName == "studio-abc")
        #expect(parsed.password == "p@ss!*/<>{}")
    }

    @Test(arguments: ["", "WIFI:T:WPA;S:home;P:secret;;", "WIFI:T:ADB;S:x;;", "hello"])
    func qrPayloadRejectsOtherCodes(_ payload: String) {
        #expect(ADB.parseQrPayload(payload) == nil)
    }

    // adb 37 prints this for every pairing failure; the server log tells them apart.
    static let protocolFault = CommandResult(status: 1, stdout: "", stderr: "error: protocol fault (couldn't read status message): Undefined error: 0")

    // These log lines are copied from a real adb 37.0.1 server log, pairing a Pixel 6 on Android 17.
    @Test func wrongCodeFromServerLog() {
        let f = PairingModel.explainPairingFailure(Self.protocolFault, serverLog: """
            12-18 12:01:57.374  4689 34597080 E adb     : pairing_auth.cpp:191 Unable to decrypt data
            12-18 12:01:57.374  4689 34597080 E adb     : pairing_connection.cpp:389 Failed to decrypt
            """)
        #expect(f == .init(message: "The phone rejected the code. Check it and try again."))
    }

    @Test func blockedNetworkFromServerLog() {
        let f = PairingModel.explainPairingFailure(Self.protocolFault, serverLog: """
            12-18 12:00:39.016 47974 34595625 W adb     : network.cpp:149 failed to connect to '192.168.0.228:37825': No route to host
            12-18 12:00:39.017 47974 34595625 E adb     : pairing_client.cpp:133 Failed to start pairing connection client [failed to connect to '192.168.0.228:37825': No route to host]
            """)
        #expect(f.networkBlocked)
        #expect(f.message == "macOS is blocking adb from your local network. Restart the adb server from this app, and click Allow if macOS asks.")
        #if os(macOS)
        #expect(f.message.hasPrefix("macOS is blocking adb from your local network"))
        #endif
    }

    @Test func otherPairingFailures() {
        #expect(PairingModel.explainPairingFailure(CommandResult(status: 1, stdout: "Failed: Wrong password or connection was dropped."))
            .message == "The phone rejected the code. Check it and try again.")
        #expect(PairingModel.explainPairingFailure(CommandResult(status: ADB.timedOutStatus, stdout: ""))
            .message.contains("timed out"))
        #expect(PairingModel.explainPairingFailure(Self.protocolFault, serverLog: "failed to connect to '1.2.3.4:5': Connection refused", address: "1.2.3.4:5")
            .message == "Nothing is listening at 1.2.3.4:5. Is the pairing dialog still open on the phone?")
        // No log to go on (e.g. the log lives elsewhere): say both possibilities rather than guess.
        #expect(PairingModel.explainPairingFailure(Self.protocolFault).message.contains("code may be wrong, or adb couldn't reach"))
        #expect(!PairingModel.explainPairingFailure(Self.protocolFault).networkBlocked)
    }
}
