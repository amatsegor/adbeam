import ADBSimulator
import Foundation
import Testing
@testable import WirelessADBCore
#if os(Windows)
import WinSDK
#endif

/// Runs the whole app logic through real processes: PairingModel → ProcessADB → the `fake-adb` binary,
/// which shares its simulated world with the test through a state file.
@Suite("End to end through the fake-adb binary", .serialized, .enabled(if: FakeAdbBinary.path != nil, "build fake-adb first"))
@MainActor
final class FakeAdbEndToEndTests {
    let store: SimulationStore
    let adb: ProcessADB

    init() throws {
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("fake-adb-\(UUID().uuidString)/state.json")
        store = SimulationStore(url: state)
        // fake-adb finds the state file through this variable; the tests run fake-adb as a child process.
        #if os(Windows)
        _ = SetEnvironmentVariableW(Array("FAKE_ADB_STATE".utf16) + [0], Array(state.nativePath.utf16) + [0])
        #else
        setenv("FAKE_ADB_STATE", state.path, 1)
        #endif
        adb = ProcessADB(path: FakeAdbBinary.path!)
        try store.withSimulation { $0.autoConnectDelay = 0.1 }
    }

    deinit { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }

    @Test func qrFlow() async throws {
        let adb = self.adb
        let model = PairingModel(timing: .fast, defaults: .isolated(), makeRunner: { _ in adb })
        await model.setUp()
        #expect(model.adbVersion == "37.0.1-simulated")

        let payload = model.qrPayload
        try store.withSimulation { sim in
            sim.addPhone(serial: "E2E", model: "Pixel_9")
            try sim.scanQr(serial: "E2E", payload: payload)
        }
        await model.refresh()
        #expect(model.qrPhase == .done("Connected to Pixel 9"))
    }

    @Test func codeFlow() async throws {
        let adb = self.adb
        let model = PairingModel(timing: .fast, defaults: .isolated(), makeRunner: { _ in adb })
        await model.setUp()
        let dialog = try store.withSimulation { sim in
            sim.addPhone(serial: "E2E", model: "Pixel_9")
            return try sim.showPairingCode(serial: "E2E", code: "246810")
        }
        await model.refresh()
        let service = try #require(model.pairingServices.first)
        #expect(service.port == dialog.port)

        await model.pair(service: service, code: "246810")?.value
        #expect(model.codePhase == .done("Connected to Pixel 9"))
    }

    @Test func simCommandLine() async throws {
        let add = await adb.run(["sim", "add-phone", "--serial", "CLI1", "--model", "Pixel_6"], timeout: 10)
        #expect(add.status == 0)
        #expect(add.stdout.hasPrefix("Added Pixel_6 CLI1"))
        let show = await adb.run(["sim", "show-code", "--code", "135790"], timeout: 10)
        #expect(show.stdout.contains("135790"))
        let services = await adb.run(["mdns", "services"], timeout: 10)
        #expect(ADB.parseMdnsServices(services.stdout).contains { $0.kind == .pairing && $0.deviceSerialHint == "CLI1" })
    }
}

enum FakeAdbBinary {
    /// The `fake-adb` built next to these tests in `.build`.
    static let path: String? = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let build = root.appendingPathComponent(".build")
        #if os(Windows)
        return ["debug/fake-adb.exe", "aarch64-unknown-windows-msvc/debug/fake-adb.exe", "x86_64-unknown-windows-msvc/debug/fake-adb.exe"]
            .map { build.appendingPathComponent($0).nativePath }
            .first { FileManager.default.fileExists(atPath: $0) }
        #else
        let candidates = ["out/Products/Debug/fake-adb", "debug/fake-adb", "arm64-apple-macosx/debug/fake-adb", "x86_64-apple-macosx/debug/fake-adb"]
            .map { build.appendingPathComponent($0).path }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
        #endif
    }()
}
