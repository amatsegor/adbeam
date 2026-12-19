import Foundation
import XCTest
@testable import WirelessADBBridge
@testable import WirelessADBCore

/// The C ABI (include/wadb.h), called the way the C# app calls it: on the main thread, strings in and out.
@MainActor
final class BridgeTests: XCTestCase {
    /// A model with no adb and its own defaults, behind a `wadb_model *` (wadb_destroy it).
    private func makeModel() -> OpaquePointer {
        handle(Bridge(model: PairingModel(timing: .fast, defaults: .isolated(), makeRunner: { _ in nil })))
    }

    /// Takes a string the bridge returned.
    private func take(_ p: UnsafeMutablePointer<CChar>?) -> String? {
        guard let p else { return nil }
        defer { wadb_free(p) }
        return String(cString: p)
    }

    private func viewState(_ m: OpaquePointer) throws -> ViewState {
        let json = try XCTUnwrap(take(wadb_view_state(m)))
        return try JSONDecoder().decode(ViewState.self, from: Data(json.utf8))
    }

    private func perform(_ m: OpaquePointer, _ json: String) -> [String: String]? {
        take(wadb_perform(m, json)).map { answer in
            (try? JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: String]) ?? ["unparsed": answer]
        }
    }

    func testAbiVersionAndMainQueue() {
        XCTAssertEqual(wadb_abi_version(), 2)
        #if os(Windows)
        XCTAssertNotNil(wadb_main_queue_handle()) // libdispatch's main-queue event
        #else
        XCTAssertNil(wadb_main_queue_handle())    // Windows only
        #endif
        wadb_drain_main_queue()                 // no-op off Windows
        wadb_free(nil)
    }

    func testCreateOnTheMainThread() throws {
        var error: UnsafeMutablePointer<CChar>?
        let created = try XCTUnwrap(wadb_create(&error))
        XCTAssertNil(error)
        wadb_destroy(created)

        let off = expectation(description: "off the main thread")
        DispatchQueue.global().async {
            var error: UnsafeMutablePointer<CChar>?
            let model = wadb_create(&error)
            XCTAssertNil(model)
            XCTAssertNotNil(error.map { String(cString: $0) })
            wadb_free(error)
            off.fulfill()
        }
        wait(for: [off], timeout: 5)
    }

    func testViewStateDecodes() throws {
        let m = makeModel()
        defer { wadb_destroy(m) }
        let state = try viewState(m)
        XCTAssertEqual(state.abi, ViewState.abiVersion)
        XCTAssertFalse(state.qr.payload.isEmpty)
        XCTAssertNil(wadb_view_state(nil))
    }

    func testPerform() throws {
        let m = makeModel()
        defer { wadb_destroy(m) }
        // Valid: done, and the model applied it (digits only).
        XCTAssertNil(perform(m, #"{"editPairingCode":{"text":"12a34"}}"#))
        XCTAssertEqual(try viewState(m).code.draft, "1234")
        // Not an Action.
        XCTAssertNotNil(perform(m, "not json")?["error"])
        XCTAssertNotNil(perform(m, #"{"nope":{}}"#)?["error"])
        XCTAssertNotNil(take(wadb_perform(m, nil)).flatMap { $0.contains("error") ? $0 : nil })
        // No longer applies.
        XCTAssertNotNil(perform(m, #"{"connect":{"nearbyId":"gone"}}"#)?["ignored"])
        XCTAssertNotNil(perform(m, #"{"pairCode":{"serviceId":"gone","code":"123456"}}"#)?["ignored"])
        // Clipboard text, non-ASCII safe.
        XCTAssertEqual(perform(m, #"{"copyPayload":{}}"#), ["copy": try viewState(m).qr.payload])
        XCTAssertNil(perform(m, #"{"useAdb":{"path":"/tmp/Zażółć/adb"}}"#))
    }

    private static var received: [String] = []
    private static let listener: WadbListener = { context, json in
        XCTAssertEqual(context, UnsafeMutableRawPointer(bitPattern: 42))
        BridgeTests.received.append(String(cString: json!))
    }

    private func spinMainQueue() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    func testListenerFiresOnceAtOnceThenOncePerChange() throws {
        let m = makeModel()
        defer { wadb_destroy(m) }
        Self.received = []
        wadb_set_listener(m, Self.listener, UnsafeMutableRawPointer(bitPattern: 42))
        XCTAssertEqual(Self.received.count, 1) // at once
        spinMainQueue()
        XCTAssertEqual(Self.received.count, 1) // nothing changed

        // A burst of changes in one main-queue turn: one callback, with the last state.
        XCTAssertNil(perform(m, #"{"editPairingCode":{"text":"1"}}"#))
        XCTAssertNil(perform(m, #"{"editPairingCode":{"text":"12"}}"#))
        XCTAssertNil(perform(m, #"{"editPairingCode":{"text":"123"}}"#))
        XCTAssertEqual(Self.received.count, 1) // not before the main queue runs
        spinMainQueue()
        XCTAssertEqual(Self.received.count, 2)
        let state = try JSONDecoder().decode(ViewState.self, from: Data(Self.received[1].utf8))
        XCTAssertEqual(state.code.draft, "123")

        // A change that leaves the JSON as it was: no callback.
        XCTAssertNil(perform(m, #"{"editPairingCode":{"text":"123x"}}"#))
        spinMainQueue()
        XCTAssertEqual(Self.received.count, 2)

        // Off: no more callbacks.
        wadb_set_listener(m, nil, nil)
        XCTAssertNil(perform(m, #"{"editPairingCode":{"text":"9"}}"#))
        spinMainQueue()
        XCTAssertEqual(Self.received.count, 2)
    }

    func testQrModules() throws {
        let m = makeModel()
        defer { wadb_destroy(m) }
        let payload = try viewState(m).qr.payload
        var size: Int32 = 0
        let modules = try XCTUnwrap(payload.withCString { wadb_qr_modules($0, &size) })
        defer { wadb_free(modules) }
        XCTAssertGreaterThanOrEqual(size, 21)
        XCTAssertEqual((size - 17) % 4, 0) // a QR version's side: 17 + 4v
        let n = Int(size)
        let bytes = Array(UnsafeBufferPointer(start: modules, count: n * n))
        XCTAssertTrue(bytes.allSatisfy { $0 <= 1 })
        // Finder patterns in three corners: dark ring, light ring, dark 3x3 center.
        for (ox, oy) in [(0, 0), (n - 7, 0), (0, n - 7)] {
            func at(_ x: Int, _ y: Int) -> UInt8 { bytes[(oy + y) * n + ox + x] }
            XCTAssertEqual(at(0, 0), 1); XCTAssertEqual(at(6, 6), 1); XCTAssertEqual(at(3, 0), 1)
            XCTAssertEqual(at(1, 1), 0); XCTAssertEqual(at(5, 3), 0)
            XCTAssertEqual(at(3, 3), 1); XCTAssertEqual(at(2, 4), 1)
        }

        size = 99
        XCTAssertNil(wadb_qr_modules(nil, &size))
        XCTAssertEqual(size, 0)
        XCTAssertNil("".withCString { wadb_qr_modules($0, &size) })
    }

    #if !os(Windows)
    /// Every function in include/wadb.h is exported under its C name.
    func testHeaderNamesResolve() throws {
        let header = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/WirelessADBBridge/include/wadb.h")
        let text = try String(contentsOf: header, encoding: .utf8)
        let regex = try NSRegularExpression(pattern: #"\b(wadb_[a-z_]+)\("#)
        let names = Set(regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .map { String(text[Range($0.range(at: 1), in: text)!]) })
        XCTAssertEqual(names.count, 12)
        let handle = dlopen(nil, RTLD_NOW)
        for name in names.sorted() {
            XCTAssertNotNil(dlsym(handle, name), name)
        }
    }
    #endif
}
