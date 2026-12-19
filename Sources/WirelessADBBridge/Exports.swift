import Foundation
import WirelessADBCore
#if os(Windows)
import WinSDK
#endif

// The C ABI over PairingModel, the same on Windows (.dll), Linux (.so) and macOS (.dylib). See include/wadb.h.
// Everything except wadb_abi_version, wadb_free and wadb_qr_modules runs on the main (UI) thread.

/// Bumped on any incompatible change to the functions or the JSON (ViewState.abiVersion is the JSON's own).
let abiVersion: Int32 = 2

func copyCString(_ s: String) -> UnsafeMutablePointer<CChar>? {
    let bytes = Array(s.utf8CString)
    guard let p = malloc(bytes.count)?.bindMemory(to: CChar.self, capacity: bytes.count) else { return nil }
    p.initialize(from: bytes, count: bytes.count)
    return p
}

/// A retained Bridge as the opaque `wadb_model *` (tests make them over a simulated adb).
func handle(_ bridge: Bridge) -> OpaquePointer {
    OpaquePointer(Unmanaged.passRetained(bridge).toOpaque())
}

/// The Bridge behind a handle (a MainActor class, so it may cross into the main-actor closures below).
private func bridge(_ m: OpaquePointer?) -> Bridge? {
    m.map { Unmanaged<Bridge>.fromOpaque(UnsafeRawPointer($0)).takeUnretainedValue() }
}

@_cdecl("wadb_abi_version")
public func wadb_abi_version() -> Int32 { abiVersion }

@_cdecl("wadb_free")
public func wadb_free(_ p: UnsafeMutableRawPointer?) { free(p) }

// MARK: Lifecycle

/// A new model, or NULL with *error set (release it with wadb_free) when not called on the main thread.
@_cdecl("wadb_create")
public func wadb_create(_ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> OpaquePointer? {
    error?.pointee = nil
    guard Thread.isMainThread else {
        error?.pointee = copyCString("wadb_create must be called on the main (UI) thread")
        return nil
    }
    return handle(MainActor.assumeIsolated { Bridge(model: PairingModel()) })
}

@_cdecl("wadb_start")
public func wadb_start(_ m: OpaquePointer?) {
    let b = bridge(m)
    MainActor.assumeIsolated { b?.model.start() }
}

/// Stops polling and clears the listener.
@_cdecl("wadb_stop")
public func wadb_stop(_ m: OpaquePointer?) {
    let b = bridge(m)
    MainActor.assumeIsolated {
        b?.setListener(nil, nil)
        b?.model.stop()
    }
}

/// Stops the model and releases it; `m` is invalid afterwards.
@_cdecl("wadb_destroy")
public func wadb_destroy(_ m: OpaquePointer?) {
    guard let m else { return }
    wadb_stop(m)
    Unmanaged<Bridge>.fromOpaque(UnsafeRawPointer(m)).release()
}

// MARK: State and actions

/// The callback runs on the main thread, at once and then whenever the view state JSON changes (at most once
/// per main-queue turn), with JSON valid only during the call. NULL turns it off.
@_cdecl("wadb_set_listener")
public func wadb_set_listener(_ m: OpaquePointer?, _ callback: WadbListener?, _ context: UnsafeMutableRawPointer?) {
    let b = bridge(m)
    MainActor.assumeIsolated { b?.setListener(callback, context) }
}

/// The ViewState as JSON (malloc'd, release with wadb_free). NULL for a NULL model.
@_cdecl("wadb_view_state")
public func wadb_view_state(_ m: OpaquePointer?) -> UnsafeMutablePointer<CChar>? {
    let b = bridge(m)
    return MainActor.assumeIsolated { b?.viewStateJSON() }.flatMap(copyCString)
}

/// Decodes a PairingModel.Action and performs it. NULL = done; else `{"error":…}`, `{"ignored":…}` or `{"copy":…}`.
@_cdecl("wadb_perform")
public func wadb_perform(_ m: OpaquePointer?, _ actionJSON: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    guard let actionJSON else { return copyCString(Bridge.json(["error": "no action"])) }
    let json = String(cString: actionJSON)
    guard let b = bridge(m) else { return copyCString(Bridge.json(["error": "no model"])) }
    return MainActor.assumeIsolated { b.perform(json) }.flatMap(copyCString)
}

/// QR modules for `text` (ViewState.qr.payload): size*size bytes, row-major, 1 = dark, no quiet zone.
/// *outSize = size (0 on NULL). NULL for NULL/empty text or text that does not fit a QR code. Any thread.
@_cdecl("wadb_qr_modules")
public func wadb_qr_modules(_ text: UnsafePointer<CChar>?, _ outSize: UnsafeMutablePointer<Int32>?) -> UnsafeMutablePointer<UInt8>? {
    outSize?.pointee = 0
    guard let text, let qr = qrModules(String(cString: text)),
          let p = malloc(qr.modules.count)?.bindMemory(to: UInt8.self, capacity: qr.modules.count) else { return nil }
    p.initialize(from: qr.modules, count: qr.modules.count)
    outSize?.pointee = Int32(qr.size)
    return p
}

// MARK: Main queue

#if os(Windows)
private typealias GetMainQueueHandle = @convention(c) () -> HANDLE?
private typealias DrainMainQueue = @convention(c) (UnsafeMutableRawPointer?) -> Void

private func dispatchSymbol<T>(_ name: String, as: T.Type) -> T? {
    let module = "dispatch.dll".withCString(encodedAs: UTF16.self) { GetModuleHandleW($0) ?? LoadLibraryW($0) }
    guard let module, let address = GetProcAddress(module, name) else { return nil }
    return unsafeBitCast(address, to: T.self)
}

private let getMainQueueHandle =
    dispatchSymbol("_dispatch_get_main_queue_handle_4CF", as: GetMainQueueHandle.self)
private let drainMainQueue =
    dispatchSymbol("_dispatch_main_queue_callback_4CF", as: DrainMainQueue.self)
#endif

/// Windows: the Win32 event libdispatch signals when work is queued on the main queue. NULL elsewhere.
@_cdecl("wadb_main_queue_handle")
public func wadb_main_queue_handle() -> UnsafeMutableRawPointer? {
    #if os(Windows)
    return getMainQueueHandle?()
    #else
    return nil
    #endif
}

/// Windows: runs what is queued on the main queue (main thread only). A no-op elsewhere.
@_cdecl("wadb_drain_main_queue")
public func wadb_drain_main_queue() {
    #if os(Windows)
    drainMainQueue?(nil)
    #endif
}
