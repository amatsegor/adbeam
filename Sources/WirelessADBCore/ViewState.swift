import Foundation

/// Everything a UI draws, already worded: one snapshot of `PairingModel` through the Presentation helpers.
/// Platform-neutral (OS differences stay in `Wording` and `Banner`). The JSON form (camelCase; nil fields are
/// left out) is the C ABI's view state; the Swift UIs can use the struct directly.
/// User actions go back through `PairingModel.perform(_:)`.
public struct ViewState: Codable, Equatable, Sendable {
    /// The schema version, bumped on incompatible changes.
    public static let abiVersion = 1

    public var banner: BannerState?
    public var scan: Scan
    public var qr: Qr
    public var code: Code
    public var phones: [PhoneState]
    public var nearby: Nearby
    public var footer: Footer
    public var log: [String]
    public var settings: Settings
    public var texts: Texts
    public var abi: Int

    // MARK: Shared pieces

    public enum Indicator: String, Codable, Sendable {
        case none, progress, success, failure

        init(_ indicator: PairingModel.Phase.Indicator) {
            switch indicator {
            case .none: self = .none
            case .progress: self = .progress
            case .success: self = .success
            case .failure: self = .failure
            }
        }
    }

    /// A status line with what goes in front of it.
    public struct PhaseLine: Codable, Equatable, Sendable {
        public var indicator: Indicator
        public var text: String
        /// Drawn in the secondary color (still waiting).
        public var secondary: Bool
        /// The text can be selected and copied (failures).
        public var selectable: Bool

        public init(indicator: Indicator, text: String, secondary: Bool, selectable: Bool) {
            self.indicator = indicator
            self.text = text
            self.secondary = secondary
            self.selectable = selectable
        }

        /// Nil when the phase has no line (`.idle`).
        public init?(_ phase: PairingModel.Phase, waiting: String) {
            guard let text = phase.line(waiting: waiting) else { return nil }
            let indicator = Indicator(phase.indicator)
            self.init(indicator: indicator, text: text, secondary: phase == .waiting, selectable: indicator == .failure)
        }
    }

    /// A piece of text, bold or not.
    public struct Run: Codable, Equatable, Sendable {
        public var text: String
        public var bold: Bool

        public init(text: String, bold: Bool) {
            self.text = text
            self.bold = bold
        }
    }

    // MARK: Sections

    public struct BannerState: Codable, Equatable, Sendable {
        public enum Severity: String, Codable, Sendable { case warning, info }
        public enum Kind: String, Codable, Sendable { case chooseAdb, restartAdbServer, openLocalNetworkSettings }
        public struct Action: Codable, Equatable, Sendable {
            public var kind: Kind
            public var title: String
        }

        public var message: String
        public var severity: Severity
        public var action: Action?
    }

    public struct Scan: Codable, Equatable, Sendable {
        public var alwaysDiscover: Bool
        public var isDiscovering: Bool
        /// Show "Stop scanning": scanning for a while because the user asked.
        public var canStop: Bool
    }

    public struct Qr: Codable, Equatable, Sendable {
        /// live: the code can be scanned; paused: not scanning, code hidden; busy: pairing or done.
        public enum Look: String, Codable, Sendable { case live, paused, busy }

        public var payload: String
        public var look: Look
        /// Show "Show QR code" over the hidden code.
        public var showButton: Bool
        /// What goes over the code: none while waiting.
        public var badge: Indicator
        public var status: PhaseLine?
        public var showPairAnother: Bool
        public var showNewCode: Bool
    }

    public struct Code: Codable, Equatable, Sendable {
        public enum Empty: String, Codable, Sendable { case scanning, notScanning }
        public struct Service: Codable, Equatable, Sendable {
            public var id: String
            public var name: String
            public var address: String
            public var selected: Bool
        }

        public var services: [Service]
        public var codeLength: Int
        /// Why the list is empty, or nil when it isn't.
        public var empty: Empty?
        public var busy: Bool
        /// The digits in the selected service's code box, as `perform(.editPairingCode)` kept them.
        public var draft: String
        /// The digits in the "Phone not listed?" code box (`perform(.editManualCode)`).
        public var manualDraft: String
        /// The code flow's line under the selected service.
        public var selectedPhase: PhaseLine?
        /// The code flow's line for a service that has gone from the list.
        public var detachedPhase: PhaseLine?
        /// The code flow's line under "Phone not listed?".
        public var manualPhase: PhaseLine?
    }

    public struct PhoneState: Codable, Equatable, Sendable {
        public enum Health: String, Codable, Sendable { case online, attention }
        public enum BatteryState: String, Codable, Sendable { case charging, normal, low, critical }
        public enum Link: String, Codable, Sendable { case usb, wifi }

        public struct Status: Codable, Equatable, Sendable {
            public var text: String
            public var health: Health
        }
        public struct Disconnect: Codable, Equatable, Sendable {
            public var title: String
            public var help: String
        }
        public struct Battery: Codable, Equatable, Sendable {
            public var text: String
            public var level: Int
            /// 0…10, the level rounded to tens (for a battery glyph).
            public var step: Int
            public var state: BatteryState
        }
        public struct Transport: Codable, Equatable, Sendable {
            public var serial: String
            public var label: String
            public var link: Link
            public var online: Bool
        }

        public var id: String
        public var name: String
        public var online: Bool
        public var status: Status
        public var disconnect: Disconnect?
        public var system: String?
        public var battery: Battery?
        public var serial: String?
        public var connectionsLabel: String
        public var transports: [Transport]
        public var readingDetails: Bool
        public var problems: [String]
    }

    public struct Nearby: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case waitingToPair, readyToConnect }
        public struct Action: Codable, Equatable, Sendable {
            public var title: String
            public var help: String
            public var enabled: Bool
        }
        public struct Entry: Codable, Equatable, Sendable {
            public var id: String
            public var name: String
            public var subtitle: String
            public var kind: Kind
            /// What "Pair…" selects (`selectPairingService`); nil unless waiting to pair.
            public var pairingServiceId: String?
            public var action: Action
            public var busy: Bool
            public var failure: String?
        }

        public var scanning: Bool
        public var phones: [Entry]
    }

    public struct Footer: Codable, Equatable, Sendable {
        public var adbSummary: String
    }

    public struct Settings: Codable, Equatable, Sendable {
        public var inUse: String
        public var problem: String?
        public var customAdbPath: String?
        public var canUseAutomatic: Bool
        public var canRestart: Bool
    }

    /// The fixed texts, the same in every snapshot (`Wording`).
    public struct Texts: Codable, Equatable, Sendable {
        public var appName = Wording.appName
        public var scanForPhones = Wording.scanForPhones
        public var scanForPhonesHelp = Wording.scanForPhonesHelp
        public var notScanning = Wording.notScanning
        public var scanNow = Wording.scanNow
        public var scanNowHelp = Wording.scanNowHelp
        public var stopScanning = Wording.stopScanning
        public var qrTab = Wording.qrTab
        public var codeTab = Wording.codeTab
        public var showQrCode = Wording.showQrCode
        public var showQrCodeHelp = Wording.showQrCodeHelp
        public var newCode = Wording.newCode
        public var pairAnother = Wording.pairAnother
        public var copyPayload = Wording.copyPayload
        public var waitingForScan = Wording.waitingForScan
        public var qrSteps = Wording.qrSteps.map(Wording.stepRuns)
        public var codeSteps = Wording.codeSteps.map(Wording.stepRuns)
        public var scanningForPairing = Wording.scanningForPairing
        public var codePlaceholder = Wording.codePlaceholder
        public var codeShort = Wording.codeShort
        public var pair = Wording.pair
        public var pairHelp = Wording.pairHelp
        public var manualPairing = Wording.manualPairing
        public var manualAddressPlaceholder = Wording.manualAddressPlaceholder
        public var pairTitle = Wording.pairTitle
        public var connectedTitle = Wording.connectedTitle
        public var nearbyTitle = Wording.nearbyTitle
        public var noPhones = Wording.noPhones
        public var noPhonesHint = Wording.noPhonesHint
        public var noNearby = Wording.noNearby
        public var readingDetails = Wording.readingDetails
        public var system = Wording.system
        public var battery = Wording.battery
        public var serial = Wording.serial
        public var log = Wording.log
        public var settings = Wording.settings
        public var chooseAdb = Wording.chooseAdb
        public var chooseAdbTitle = Wording.chooseAdbTitle
        public var restartAdbServer = Wording.restartAdbServer
        public var adbSettingsHelp = Wording.adbSettingsHelp
        public var inUse = Wording.inUse
        public var useThisAdb = Wording.useThisAdb
        public var detectAutomatically = Wording.detectAutomatically
        public var browse = Wording.browse
        public var apply = Wording.apply
        public var close = Wording.close
        public var adbNotFound = Wording.adbNotFound
        public var credit = Wording.credit
        public var creditBeforeFlag = Wording.creditBeforeFlag
        public var creditAfterFlag = Wording.creditAfterFlag

        public init() {}
    }
}

// MARK: - Building it from the model

extension ViewState {
    @MainActor
    public init(_ model: PairingModel) {
        banner = model.banner.map(BannerState.init)
        scan = Scan(alwaysDiscover: model.alwaysDiscover, isDiscovering: model.isDiscovering,
                    canStop: model.canStopScanning)
        qr = Qr(model)
        code = Code(model)
        phones = model.phones.map(PhoneState.init)
        nearby = Nearby(model)
        footer = Footer(adbSummary: model.adbSummary)
        log = model.log
        settings = Settings(inUse: model.adbInUse,
                            problem: model.adbProblem, customAdbPath: model.customAdbPath,
                            canUseAutomatic: model.customAdbPath != nil, canRestart: model.adbPath != nil)
        texts = Texts()
        abi = Self.abiVersion
    }
}

extension ViewState.BannerState {
    init(_ banner: Banner) {
        message = banner.message
        severity = switch banner.severity {
        case .warning: .warning
        case .info: .info
        }
        action = banner.action.map { action in
            let kind: Kind = switch action {
            case .chooseAdb: .chooseAdb
            case .restartAdbServer: .restartAdbServer
            case .openLocalNetworkSettings: .openLocalNetworkSettings
            }
            return Action(kind: kind, title: action.title)
        }
    }
}

extension ViewState.Qr {
    /// The QR tab's state; the SwiftUI app builds it straight from the model.
    @MainActor
    public init(_ model: PairingModel) {
        let phase = model.qrPhase
        let waiting = phase == .waiting
        payload = model.qrPayload
        look = waiting ? (model.isDiscovering ? .live : .paused) : .busy
        showButton = waiting && !model.isDiscovering
        badge = phase == .waiting || phase == .idle ? .none : ViewState.Indicator(phase.indicator)
        status = waiting && !model.isDiscovering
            ? ViewState.PhaseLine(indicator: .none, text: Wording.notScanning, secondary: true, selectable: false)
            : ViewState.PhaseLine(phase, waiting: Wording.waitingForScan)
        showPairAnother = !phase.isBusy && !waiting
        showNewCode = waiting && model.isDiscovering
    }
}

extension ViewState.Code {
    /// The pairing-code tab's state; the SwiftUI app builds it straight from the model.
    @MainActor
    public init(_ model: PairingModel) {
        let selected = model.selectedPairingService
        let ids = Set(model.pairingServices.map(\.id))
        let target = model.codeTarget
        let phase = model.codePhase
        services = model.pairingServices.map {
            Service(id: $0.id, name: $0.deviceSerialHint ?? $0.name, address: $0.address, selected: $0.id == selected)
        }
        codeLength = 6
        empty = services.isEmpty ? (model.isDiscovering ? .scanning : .notScanning) : nil
        busy = phase.isBusy
        draft = model.pairingCodeDraft
        manualDraft = model.manualCodeDraft
        // Under the selected row while it's listed; once it's gone, as the detached line instead.
        selectedPhase = if let target, target == selected, ids.contains(target) {
            ViewState.PhaseLine(phase, waiting: "")
        } else {
            nil
        }
        detachedPhase = if let target, target != PairingModel.manualTarget, !ids.contains(target), phase != .idle {
            ViewState.PhaseLine(phase, waiting: "")
        } else {
            nil
        }
        manualPhase = target == PairingModel.manualTarget ? ViewState.PhaseLine(phase, waiting: "") : nil
    }
}

extension ViewState.PhoneState {
    init(_ phone: Phone) {
        id = phone.id
        name = phone.name
        online = phone.isOnline
        let status = phone.status
        self.status = Status(text: status.text, health: status.health == .online ? .online : .attention)
        disconnect = phone.disconnectTitle.map { Disconnect(title: $0, help: phone.disconnectHelp) }
        system = phone.systemDescription
        battery = phone.info.flatMap { info in
            guard let text = info.batteryDescription, let level = info.batteryLevel,
                  let state = info.batteryState else { return nil }
            let mapped: BatteryState = switch state {
            case .charging: .charging
            case .normal: .normal
            case .low: .low
            case .critical: .critical
            }
            return Battery(text: text, level: level, step: min(max((level + 5) / 10, 0), 10), state: mapped)
        }
        serial = phone.serialNumber
        connectionsLabel = phone.connectionsLabel
        transports = phone.transports.map {
            Transport(serial: $0.device.serial, label: $0.label, link: $0.link == .usb ? .usb : .wifi,
                      online: $0.device.isOnline)
        }
        readingDetails = phone.isReadingDetails
        problems = phone.problems
    }
}

extension ViewState.Nearby {
    @MainActor
    init(_ model: PairingModel) {
        scanning = model.isDiscovering
        phones = model.nearby.map { phone in
            let status = model.nearbyStatus[phone.id]
            let busy = status?.isBusy == true
            let failure: String? = if case .failed(let message) = status { message } else { nil }
            let waiting = phone.kind == .waitingToPair
            return Entry(id: phone.id, name: phone.name, subtitle: phone.subtitle,
                         kind: waiting ? .waitingToPair : .readyToConnect,
                         pairingServiceId: waiting ? phone.service.id : nil,
                         action: Action(title: phone.actionTitle, help: phone.actionHelp, enabled: !busy),
                         busy: busy, failure: failure)
        }
    }
}
