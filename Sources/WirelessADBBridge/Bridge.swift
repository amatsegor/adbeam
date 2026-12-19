import Foundation
import Observation
import QRCodeGenerator
import WirelessADBCore

public typealias WadbListener = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void

/// What a `wadb_model *` points at: one PairingModel and the listener the host set on it.
@MainActor
final class Bridge {
    let model: PairingModel
    private var listener: WadbListener?
    private var context: UnsafeMutableRawPointer?
    private var lastSent: String?
    /// Bumped by each `observe()`, so only the latest tracking schedules a rebuild (no doubled callbacks
    /// when `setListener` runs while a rebuild is queued).
    private var generation = 0

    init(model: PairingModel) {
        self.model = model
    }

    nonisolated static func json<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(value)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    func viewStateJSON() -> String {
        Self.json(ViewState(model))
    }

    func setListener(_ callback: WadbListener?, _ context: UnsafeMutableRawPointer?) {
        listener = callback
        self.context = context
        lastSent = nil
        generation += 1
        if callback != nil { observe() }
    }

    /// Builds the JSON while tracking what it reads. Tracking is one-shot and fires in `willSet`, so a burst of
    /// changes schedules one rebuild on the next main-queue turn. The listener only hears about new JSON.
    private func observe() {
        guard listener != nil else { return }
        generation += 1
        let current = generation
        let json = withObservationTracking { viewStateJSON() } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == current else { return }
                    self.observe()
                }
            }
        }
        guard let listener, json != lastSent else { return }
        lastSent = json
        json.withCString { listener(context, $0) }
    }

    /// `wadb_perform`'s answer: nil when done, else `{"error"|"ignored"|"copy": "…"}`.
    func perform(_ actionJSON: String) -> String? {
        let action: PairingModel.Action
        do {
            action = try JSONDecoder().decode(PairingModel.Action.self, from: Data(actionJSON.utf8))
        } catch {
            return Self.json(["error": "not an action: \(error)"])
        }
        switch model.perform(action) {
        case .done: return nil
        case .ignored(let reason): return Self.json(["ignored": reason])
        case .copy(let text): return Self.json(["copy": text])
        }
    }
}

/// The QR code for `text` (medium error correction, like the Mac app's CoreImage code): its side in modules and
/// size*size bytes, row-major, 1 = dark. No quiet zone. Nil for empty text or text too long for a QR code.
func qrModules(_ text: String) -> (size: Int, modules: [UInt8])? {
    guard !text.isEmpty, let qr = try? QRCode.encode(text: text, ecl: .medium) else { return nil }
    var modules = [UInt8](repeating: 0, count: qr.size * qr.size)
    for y in 0..<qr.size {
        for x in 0..<qr.size where qr.getModule(x: x, y: y) {
            modules[y * qr.size + x] = 1
        }
    }
    return (qr.size, modules)
}
