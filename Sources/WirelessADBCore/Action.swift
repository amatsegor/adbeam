import Foundation

// The other half of the UI contract (see ViewState): every user action, as one value. Each UI sends these
// instead of calling the model's methods, so the rules about when an action applies live here, once.

extension PairingModel {
    /// What the user did. Synthesized Codable (externally tagged, labelled fields):
    /// `{"scanNow":{}}`, `{"pairCode":{"serviceId":"…","code":"123456"}}`. A nil optional may be omitted or null.
    public enum Action: Codable, Equatable, Sendable {
        /// The "Scan for phones" toggle.
        case setAlwaysDiscover(on: Bool)
        /// "Show QR code", "Scan now".
        case scanNow
        case stopScanning
        /// "New code", "Pair another device".
        case newQrCode
        /// "Copy pairing payload": `perform` returns the text for the clipboard.
        case copyPayload
        /// A row of the pairing-code list, or Nearby's "Pair…"; nil selects nothing.
        case selectPairingService(id: String?)
        /// Typing in the selected row's code box: the model keeps the digits (`ViewState.code.draft`).
        case editPairingCode(text: String)
        /// Typing in the "Phone not listed?" code box (`ViewState.code.manualDraft`).
        case editManualCode(text: String)
        /// Pair (or Enter) in the selected row: pairs the selected service with `code.draft`.
        case pairSelected
        /// Pair a listed service with a code.
        case pairCode(serviceId: String, code: String)
        /// Pair in "Phone not listed?".
        case pairManually(address: String, code: String)
        /// Nearby's "Connect" / "Connect Wi-Fi".
        case connect(nearbyId: String)
        /// "Disconnect" / "Disconnect Wi-Fi" on a connected phone.
        case disconnect(phoneId: String)
        /// Drops one adb transport.
        case disconnectTransport(serial: String)
        /// The adb the user picked or typed.
        case useAdb(path: String)
        /// "Detect automatically".
        case useAutomaticAdb
        case restartAdbServer
    }

    public enum ActionResult: Equatable, Sendable {
        case done
        /// Nothing happened (stale id, busy, not a 6-digit code…); the reason is for logs and tests.
        case ignored(String)
        /// Text for the UI to put on the clipboard (the core has none).
        case copy(String)
    }

    /// Does what the user asked, if it still applies.
    @discardableResult
    public func perform(_ action: Action) -> ActionResult {
        run(action).result
    }

    /// `perform`, plus the work it started, for tests to wait on.
    func run(_ action: Action) -> (result: ActionResult, task: Task<Void, Never>?) {
        switch action {
        case .setAlwaysDiscover(let on):
            guard on != alwaysDiscover else { return (.ignored("already \(on ? "on" : "off")"), nil) }
            alwaysDiscover = on
        case .scanNow:
            discoverForPairing()
        case .stopScanning:
            stopDiscovering()
        case .newQrCode:
            newQrSession()
        case .copyPayload:
            return (.copy(qrPayload), nil)
        case .selectPairingService(let id):
            if let id, !pairingServices.contains(where: { $0.id == id }) {
                return (.ignored("no pairing service \(id)"), nil)
            }
            selectPairingService(id)
        case .editPairingCode(let text):
            pairingCodeDraft = Wording.pairingCode(text)
        case .editManualCode(let text):
            manualCodeDraft = Wording.pairingCode(text)
        case .pairSelected:
            guard let id = selectedPairingService else { return (.ignored("no pairing service selected"), nil) }
            return pair(serviceId: id, code: pairingCodeDraft)
        case .pairCode(let serviceId, let code):
            return pair(serviceId: serviceId, code: code)
        case .pairManually(let address, let code):
            guard Self.isPairingCode(code) else { return (.ignored("not a 6-digit code"), nil) }
            guard !codePhase.isBusy else { return (.ignored("busy pairing"), nil) }
            return (.done, pairManually(address: address, code: code))
        case .connect(let nearbyId):
            guard let phone = nearby.first(where: { $0.id == nearbyId }) else {
                return (.ignored("no nearby phone \(nearbyId)"), nil)
            }
            guard let task = connect(phone) else { return (.ignored("busy, or no adb"), nil) }
            return (.done, task)
        case .disconnect(let phoneId):
            guard let phone = phones.first(where: { $0.id == phoneId }) else {
                return (.ignored("no phone \(phoneId)"), nil)
            }
            guard let task = disconnect(phone) else { return (.ignored("no adb"), nil) }
            return (.done, task)
        case .disconnectTransport(let serial):
            guard let device = devices.first(where: { $0.serial == serial }) else {
                return (.ignored("no transport \(serial)"), nil)
            }
            guard let task = disconnect(device) else { return (.ignored("no adb"), nil) }
            return (.done, task)
        case .useAdb(let path):
            return (.done, useAdb(at: path))
        case .useAutomaticAdb:
            return (.done, useAutomaticAdb())
        case .restartAdbServer:
            guard let task = restartAdbServer() else { return (.ignored("no adb"), nil) }
            return (.done, task)
        }
        return (.done, nil)
    }

    /// Selects a service in the pairing-code list (nil: none). A new selection empties the code box and,
    /// unless a pairing is running, clears the last result.
    public func selectPairingService(_ id: String?) {
        guard id != selectedPairingService else { return }
        selectedPairingService = id
        pairingCodeDraft = ""
        if !codePhase.isBusy { resetCodeFlow() }
    }

    /// Pairs the selected service with the code typed for it. Nil if nothing is selected, the code isn't
    /// 6 digits, or a pairing is running.
    @discardableResult
    public func pairSelected() -> Task<Void, Never>? {
        guard let id = selectedPairingService else { return nil }
        return pair(serviceId: id, code: pairingCodeDraft).task
    }

    private func pair(serviceId: String, code: String) -> (result: ActionResult, task: Task<Void, Never>?) {
        guard let service = pairingServices.first(where: { $0.id == serviceId }) else {
            return (.ignored("no pairing service \(serviceId)"), nil)
        }
        guard Self.isPairingCode(code) else { return (.ignored("not a 6-digit code"), nil) }
        guard let task = pair(service: service, code: code) else { return (.ignored("busy pairing"), nil) }
        return (.done, task)
    }

    /// Exactly six ASCII digits.
    static func isPairingCode(_ code: String) -> Bool {
        code.count == 6 && Wording.pairingCode(code) == code
    }
}
