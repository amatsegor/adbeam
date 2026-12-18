import dnssd
import Foundation
import Network
import WirelessADBCore

/// Watches what macOS itself sees over Bonjour, so we can tell when the adb server is blind to the network.
@MainActor
final class BonjourWatcher {
    static let serviceTypes = [MdnsService.Kind.pairing, .connect].map(\.rawValue)

    private var browsers: [NWBrowser] = []
    private var namesByType: [String: Set<String>] = [:]

    /// `onDenied(true)` when macOS refuses this app local network access (TN3179: the browser waits with
    /// kDNSServiceErr_PolicyDenied), `false` once browsing works.
    func start(onChange: @escaping @MainActor (Set<String>) -> Void,
               onDenied: @escaping @MainActor (Bool) -> Void = { _ in }) {
        guard browsers.isEmpty else { return }
        for type in Self.serviceTypes {
            let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: .tcp)
            browser.stateUpdateHandler = { state in
                let denied: Bool?
                switch state {
                case .waiting(let error), .failed(let error):
                    if case .dns(let code) = error, Int(code) == kDNSServiceErr_PolicyDenied { denied = true } else { denied = nil }
                case .ready:
                    denied = false
                default:
                    denied = nil
                }
                if let denied { MainActor.assumeIsolated { onDenied(denied) } }
            }
            browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
                let names = Set(results.compactMap { result -> String? in
                    if case let .service(name, _, _, _) = result.endpoint { return name }
                    return nil
                })
                MainActor.assumeIsolated {
                    // A late callback from a browser stop() already cancelled must not bring its names back.
                    guard let self, let browser, self.browsers.contains(where: { $0 === browser }) else { return }
                    self.namesByType[type] = names
                    onChange(self.namesByType.values.reduce(into: Set<String>()) { $0.formUnion($1) })
                }
            }
            browser.start(queue: .main)
            browsers.append(browser)
        }
    }

    /// Stops browsing; what was seen is forgotten.
    func stop() {
        browsers.forEach { $0.cancel() }
        browsers = []
        namesByType = [:]
    }
}
