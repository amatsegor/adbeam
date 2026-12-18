import CAdwaita
import Foundation
import Observation

// Small helpers for driving GTK's C API from Swift: pointer casts, signals, the main loop, and observation.

// MARK: - Pointers

/// Anything that points at a GObject. GTK's headers give some types as full structs
/// (`UnsafeMutablePointer<GtkWidget>`) and others as opaque ones (`OpaquePointer`).
protocol GPointer {
    var raw: gpointer { get }
}

extension UnsafeMutablePointer: GPointer {
    var raw: gpointer { UnsafeMutableRawPointer(self) }
}

extension OpaquePointer: GPointer {
    var raw: gpointer { UnsafeMutableRawPointer(self) }
}

extension UnsafeMutableRawPointer: GPointer {
    var raw: gpointer { self }
}

/// The same object seen as another C type (GTK_BOX(w), GTK_WIDGET(b)…), for a typed parameter.
@inline(__always) func cast<T>(_ p: some GPointer) -> UnsafeMutablePointer<T> {
    p.raw.assumingMemoryBound(to: T.self)
}

/// The same object for a parameter of an opaque C type.
@inline(__always) func cast(_ p: some GPointer) -> OpaquePointer {
    OpaquePointer(p.raw)
}

typealias Widget = UnsafeMutablePointer<GtkWidget>

@inline(__always) func gbool(_ b: Bool) -> gboolean { b ? 1 : 0 }

func string(_ p: UnsafePointer<CChar>?) -> String {
    p.map { String(cString: $0) } ?? ""
}

// MARK: - Signals

private final class Handler {
    let body: @MainActor () -> Void
    init(_ body: @escaping @MainActor () -> Void) { self.body = body }
}

/// Connects `body` to a signal. The handler is connected "swapped", so whatever the signal's own
/// arguments are, the C function GLib calls receives our data first; `body` asks the widget for any state
/// it needs. For signals without a return value.
@discardableResult
func on(_ object: some GPointer, _ signal: String, _ body: @escaping @MainActor () -> Void) -> gulong {
    let data = Unmanaged.passRetained(Handler(body)).toOpaque()
    let trampoline: @convention(c) (gpointer?) -> Void = { data in
        guard let data else { return }
        let handler = Unmanaged<Handler>.fromOpaque(data).takeUnretainedValue()
        MainActor.assumeIsolated { handler.body() }
    }
    return g_signal_connect_data(
        object.raw, signal, unsafeBitCast(trampoline, to: GCallback.self), data,
        { data, _ in if let data { Unmanaged<Handler>.fromOpaque(data).release() } },
        G_CONNECT_SWAPPED)
}

// MARK: - Main loop

/// Swift's main actor runs its jobs on the dispatch main queue. On Linux nothing drains that queue while
/// GLib's main loop runs, so `@MainActor` work (all of PairingModel) would never run. libdispatch can wake
/// a run loop through an eventfd instead, which is how Foundation's RunLoop does it: watch that fd from GLib
/// and drain the queue whenever it fires.
@_silgen_name("_dispatch_get_main_queue_handle_4CF")
private func dispatchMainQueueHandle() -> Int32

@_silgen_name("_dispatch_main_queue_callback_4CF")
private func dispatchMainQueueCallback(_ message: UnsafeMutableRawPointer?)

enum MainQueue {
    static func attachToGLib() {
        let fd = dispatchMainQueueHandle()
        _ = g_unix_fd_add(fd, G_IO_IN, { fd, _, _ in
            var value: eventfd_t = 0
            _ = eventfd_read(fd, &value)
            dispatchMainQueueCallback(nil)
            return gbool(true)  // G_SOURCE_CONTINUE
        }, nil)
        // Anything queued before the watch existed.
        dispatchMainQueueCallback(nil)
    }
}

/// Runs `body` on the next GLib main-loop turn.
func idle(_ body: @escaping @MainActor () -> Void) {
    let data = Unmanaged.passRetained(Handler(body)).toOpaque()
    g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, { data in
        guard let data else { return 0 }
        let handler = Unmanaged<Handler>.fromOpaque(data).takeRetainedValue()
        MainActor.assumeIsolated { handler.body() }
        return 0  // G_SOURCE_REMOVE
    }, data, nil)
}

/// Runs `body` every `seconds` while the app runs.
func every(seconds: UInt32, _ body: @escaping @MainActor () -> Void) {
    let data = Unmanaged.passRetained(Handler(body)).toOpaque()
    g_timeout_add_seconds_full(G_PRIORITY_DEFAULT, seconds, { data in
        guard let data else { return 0 }
        let handler = Unmanaged<Handler>.fromOpaque(data).takeUnretainedValue()
        MainActor.assumeIsolated { handler.body() }
        return 1  // G_SOURCE_CONTINUE
    }, data, nil)
}

// MARK: - Observation

/// Watches stay alive for the app's lifetime, or until cancelled.
@MainActor private var liveWatches: [AnyObject] = []

/// Calls `apply` with what `read` returns now, and again whenever the `@Observable` state `read` looked at
/// changes and gives a different value. Widgets are updated only when their data really changed.
@MainActor
final class Watch<Value: Equatable> {
    private let read: @MainActor () -> Value
    private let apply: @MainActor (Value) -> Void
    private var last: Value?
    private var scheduled = false
    private var cancelled = false

    init(_ read: @escaping @MainActor () -> Value, apply: @escaping @MainActor (Value) -> Void) {
        self.read = read
        self.apply = apply
        liveWatches.append(self)
        run()
    }


    /// Stops updating (for widgets that go away, like a dialog's).
    func cancel() {
        cancelled = true
        liveWatches.removeAll { $0 === self }
    }

    private func run() {
        scheduled = false
        guard !cancelled else { return }
        let value = withObservationTracking { read() } onChange: { [weak self] in
            // Called just before the change happens: read the new state on the next main-loop turn.
            Task { @MainActor in self?.schedule() }
        }
        if value != last {
            last = value
            apply(value)
        }
    }

    fileprivate func schedule() {
        guard !scheduled else { return }
        scheduled = true
        idle { [weak self] in self?.run() }
    }
}

/// Calls `apply` now and whenever what `read` returns changes (see `Watch`).
@MainActor
@discardableResult
func watch<Value: Equatable>(_ read: @escaping @MainActor () -> Value,
                             apply: @escaping @MainActor (Value) -> Void) -> Watch<Value> {
    Watch(read, apply: apply)
}
