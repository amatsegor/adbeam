import Foundation
import WirelessADBCore

/// The GTK side of the shared UI contract: one `ViewState` snapshot of the model, redrawn piece by piece
/// when it changes, and every user action sent back as a `PairingModel.Action`. No wording or rules here.
@MainActor
final class Store {
    private let model: PairingModel
    private(set) var state: ViewState
    private var subscribers: [Int: (ViewState) -> Void] = [:]
    private var nextID = 0
    let texts = ViewState.Texts()

    init(model: PairingModel) {
        self.model = model
        state = ViewState(model)
        watch({ ViewState(model) }) { [unowned self] state in
            self.state = state
            for id in subscribers.keys.sorted() { subscribers[id]?(state) }
        }
        // `ADBEAM_TRACE=1`: the log on stdout too, as the Windows app does.
        if ProcessInfo.processInfo.environment["ADBEAM_TRACE"] == "1" {
            var printed = 0
            subscribe(\.log) { lines in
                // The model keeps the last 200 lines: print what's new since last time.
                let new = lines.count > printed ? lines[printed...] : lines.suffix(1)
                for line in new { print("[log] \(line)") }
                fflush(stdout)
                printed = lines.count
            }
        }
    }

    @discardableResult
    func perform(_ action: PairingModel.Action) -> PairingModel.ActionResult {
        model.perform(action)
    }

    /// Calls `apply` with `part` of the state now, and again whenever that part changes.
    @discardableResult
    func subscribe<Part: Equatable>(_ part: @escaping (ViewState) -> Part, _ apply: @escaping (Part) -> Void) -> Int {
        var last = part(state)
        apply(last)
        let id = nextID
        nextID += 1
        subscribers[id] = { state in
            let now = part(state)
            guard now != last else { return }
            last = now
            apply(now)
        }
        return id
    }

    func unsubscribe(_ id: Int) {
        subscribers[id] = nil
    }
}
