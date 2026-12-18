import ADBSimulator
import Foundation
import Testing
@testable import WirelessADBCore

/// avahi as the mDNS source when adb has none (Debian's and Ubuntu's adb package): parsing `avahi-browse -rptk`
/// output, and the model pairing and connecting with what it finds.
@Suite("Finding phones with avahi")
struct AvahiParsingTests {
    /// The shape of real `avahi-browse -rptk _adb-tls-connect._tcp` output (made-up serials and addresses).
    static let connectOutput = """
    +;enp0s1;IPv6;adb-1A2B3C4D5E6F-9ZcBAZ;_adb-tls-connect._tcp;local
    +;enp0s1;IPv4;adb-1A2B3C4D5E6F-9ZcBAZ;_adb-tls-connect._tcp;local
    =;enp0s1;IPv6;adb-1A2B3C4D5E6F-9ZcBAZ;_adb-tls-connect._tcp;local;Android_JF98OP8Z.local;fd24:7c58:3f35:26af::5;45991;"name=Pixel 6" "api=37.1" "v=2.1"
    =;enp0s1;IPv4;adb-1A2B3C4D5E6F-9ZcBAZ;_adb-tls-connect._tcp;local;Android_JF98OP8Z.local;192.168.0.228;45991;"name=Pixel 6" "api=37.1" "v=2.1"
    """

    @Test func prefersIPv4AndSkipsUnresolvedLines() {
        #expect(Avahi.parse(Self.connectOutput) == [
            MdnsService(name: "adb-1A2B3C4D5E6F-9ZcBAZ", kind: .connect, host: "192.168.0.228", port: 45991),
        ])
    }

    /// Seen with a real Pixel 6: the protocol field doesn't match the address on the line.
    @Test func goesByTheAddressNotTheProtocolField() {
        let text = """
        =;enp0s1;IPv6;adb-1A2B3C4D5E6F-9ZcBAZ;_adb-tls-connect._tcp;local;Android.local;192.168.0.228;45991;""
        =;enp0s1;IPv4;adb-1A2B3C4D5E6F-9ZcBAZ;_adb-tls-connect._tcp;local;Android.local;fe80::f008:81ff:fec5:a3ed;45991;""
        """
        #expect(Avahi.parse(text) == [
            MdnsService(name: "adb-1A2B3C4D5E6F-9ZcBAZ", kind: .connect, host: "192.168.0.228", port: 45991),
        ])
        let v6only = text.split(separator: "\n")[1] + "\n"
        #expect(Avahi.parse(String(v6only)).first?.host == "fe80::f008:81ff:fec5:a3ed%enp0s1")
    }

    @Test func ipv6OnlyLinkLocalGetsItsInterface() {
        let text = """
        =;wlan0;IPv6;studio-AbCdEfGhIj;_adb-tls-pairing._tcp;local;Android.local;fe80::1c2:3ff:fe45:6789;37123;""
        =;wlan0;IPv6;adb-R5CT1234-Qwerty;_adb-tls-pairing._tcp;local;Android-2.local;2001:db8::42;40111;""
        """
        let services = Avahi.parse(text)
        #expect(services == [
            MdnsService(name: "studio-AbCdEfGhIj", kind: .pairing, host: "fe80::1c2:3ff:fe45:6789%wlan0", port: 37123),
            MdnsService(name: "adb-R5CT1234-Qwerty", kind: .pairing, host: "2001:db8::42", port: 40111),
        ])
        #expect(services[1].address == "[2001:db8::42]:40111")
    }

    @Test func escapedNames() {
        let text = #"=;eth0;IPv4;Pixel\0326\032\0402\041\.dev\\x;_adb-tls-connect._tcp;local;h.local;10.0.0.9;5555;"#
        #expect(Avahi.parse(text).map(\.name) == [#"Pixel 6 (2).dev\x"#])
        #expect(Avahi.unescape(#"caf\195\169"#) == "café")  // UTF-8 bytes, escaped one by one
    }

    @Test func ignoresOtherTypesAndJunk() {
        let text = """
        =;eth0;IPv4;Living Room;_airplay._tcp;local;tv.local;10.0.0.5;7000;""
        =;eth0;IPv4;adb-X-1;_adb-tls-connect._tcp;local;x.local;10.0.0.6;notaport;""
        =;eth0;IPv4;adb-X-2;_adb-tls-connect._tcp;local;x.local;;5555;""
        Failed to create client object: Daemon not running
        """
        #expect(Avahi.parse(text).isEmpty)
    }

    @Test func roundTripsThroughAdbsTextForm() {
        let services = [
            MdnsService(name: "adb-R5CT1234-AbCdEf", kind: .pairing, host: "192.168.1.20", port: 37123),
            MdnsService(name: "adb-R5CT1234-AbCdEf", kind: .connect, host: "fe80::1%wlan0", port: 41234),
        ]
        #expect(ADB.parseMdnsServices(ADB.formatMdnsServices(services)) == services)
    }

    @Test func browsesBothTypes() {
        #expect(Avahi.browseArguments(.pairing) == ["-r", "-p", "-t", "-k", "_adb-tls-pairing._tcp"])
        #expect(Avahi.browseArguments(.connect).last == "_adb-tls-connect._tcp")
    }
}

/// An adb built without mDNS, as Debian and Ubuntu ship it, in front of the simulated adb server and phones:
/// `mdns check` and `mdns services` say nothing; everything else (pair, connect, devices) works.
struct DistroAdb: ADBRunning {
    let simulated: SimulatedADB
    var path: String { simulated.path }

    func run(_ args: [String], timeout: TimeInterval) async -> CommandResult {
        switch args {
        case ["mdns", "check"]: return CommandResult(status: 0, stdout: "")
        case ["mdns", "services"]: return CommandResult(status: 0, stdout: "List of discovered mdns services\n")
        default:
            // Debian's adb 34 doesn't say why a connect to a phone it isn't paired with failed.
            let result = await simulated.run(args, timeout: timeout)
            guard args.first == "connect", result.stdout.hasPrefix("failed to authenticate to ") else { return result }
            return CommandResult(status: 1, stdout: "failed to connect to \(args[1])\n")
        }
    }

    /// What avahi would see on the simulated network, as `avahi-browse -rptk` prints it.
    func avahiOutput() async -> String {
        let services = ADB.parseMdnsServices(await simulated.run(["mdns", "services"], timeout: 5).stdout)
        return services.map {
            "=;wlan0;IPv4;\($0.name);\($0.kind.rawValue);local;android.local;\($0.host);\($0.port);\"\"\n"
        }.joined()
    }
}

@Suite("Pairing through avahi when adb has no mDNS")
@MainActor
struct AvahiFallbackTests {
    func makeModel(_ adb: DistroAdb, fallback: PairingModel.MdnsFallback?) async -> PairingModel {
        let model = PairingModel(timing: .fast, defaults: .isolated(), makeRunner: { _ in adb },
                                 mdnsFallback: { fallback })
        await model.setUp()
        return model
    }

    func avahi(_ adb: DistroAdb) -> PairingModel.MdnsFallback {
        PairingModel.MdnsFallback(name: "avahi-browse") { Avahi.parse(await adb.avahiOutput()) }
    }

    @Test func noBannerWhenAvahiFindsPhones() async {
        let adb = DistroAdb(simulated: SimulatedADB())
        let model = await makeModel(adb, fallback: avahi(adb))
        #expect(model.mdnsProblem == nil)
        #expect(model.log.contains { $0.contains("looking for phones with avahi-browse") })
    }

    @Test func bannerWithoutAvahi() async {
        let adb = DistroAdb(simulated: SimulatedADB())
        let model = await makeModel(adb, fallback: nil)
        #expect(model.mdnsProblem == PairingModel.noMdnsProblem)
    }

    /// The adb server can't connect by itself without mDNS, so after `adb pair` the model runs
    /// `adb connect` to the address avahi found.
    @Test func qrPairingThenConnectByAddress() async throws {
        let adb = DistroAdb(simulated: SimulatedADB())
        let model = await makeModel(adb, fallback: avahi(adb))
        let phone = await adb.simulated.act { $0.addPhone(serial: "R5CT1234", model: "Pixel_8", autoConnect: false) }
        await model.refresh()

        try await adb.simulated.act { try $0.scanQr(serial: phone.serial, payload: model.qrPayload) }
        await model.refresh()

        #expect(model.qrPhase == .done("Connected to Pixel 8"))
        let connects = await adb.simulated.commands(named: "connect")
        #expect(connects.count == 1)
        #expect(connects.first?.last == "\(phone.host):\(phone.connectPort)")
        #expect(model.phones.first?.name == "Google Pixel 8")
    }

    @Test func codePairingListAndNearbyComeFromAvahi() async throws {
        let adb = DistroAdb(simulated: SimulatedADB())
        let model = await makeModel(adb, fallback: avahi(adb))
        await adb.simulated.act { $0.addPhone(serial: "NEAR") }
        await adb.simulated.act { $0.addPhone(serial: "CODE", autoConnect: false) }
        try await adb.simulated.act { try $0.showPairingCode(serial: "CODE", code: "123456") }
        await model.refresh()

        #expect(model.pairingServices.map(\.deviceSerialHint) == ["CODE"])
        #expect(Set(model.nearby.map(\.id)) == ["NEAR", "CODE"])

        await model.pair(service: model.pairingServices[0], code: "123456")?.value
        #expect(model.codePhase == .done("Connected to Pixel 8"))
    }

    @Test func connectingWithoutPairingSaysSo() async throws {
        let adb = DistroAdb(simulated: SimulatedADB())
        let model = await makeModel(adb, fallback: avahi(adb))
        await adb.simulated.act { $0.addPhone(serial: "NEAR") }  // not paired yet
        await model.refresh()
        let phone = try #require(model.nearby.first)
        await model.connect(phone)?.value
        guard case .failed(let why)? = model.nearbyStatus[phone.id] else { Issue.record("not failed"); return }
        #expect(why.contains("isn't paired with this phone yet"))
    }

    @Test func aFailingLookupIsIgnored() async {
        let adb = DistroAdb(simulated: SimulatedADB())
        let model = await makeModel(adb, fallback: PairingModel.MdnsFallback(name: "avahi-browse") { nil })
        await adb.simulated.act { $0.addPhone(serial: "NEAR") }
        await model.refresh()
        #expect(model.nearby.isEmpty)
        #expect(model.mdnsProblem == nil)
    }
}
