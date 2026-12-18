import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import WirelessADBCore

struct ContentView: View {
    @Environment(PairingModel.self) private var model
    @State private var mode: Mode = .qr

    enum Mode: CaseIterable, Identifiable {
        case qr, code
        var id: Self { self }

        var title: String {
            switch self {
            case .qr: Wording.qrTab
            case .code: Wording.codeTab
            }
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            if let banner = model.banner {
                BannerView(banner: banner) { run($0) }
            }

            HStack(alignment: .top, spacing: 14) {
                // Pairing on the left, phones on the right: room for many phones at once.
                PairingCard(mode: $mode)
                    .frame(width: 420)
                VStack(spacing: 14) {
                    DevicesView()
                    NearbyView {
                        mode = .code
                        model.selectPairingService($0.id)
                    }
                }
                .frame(minWidth: 400, maxWidth: .infinity)
            }
            .frame(maxHeight: .infinity)

            FooterView()
        }
        .padding([.horizontal, .top], 14)
        .frame(minWidth: 862, minHeight: 560, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func run(_ action: WirelessADBCore.Banner.Action) {
        switch action {
        case .chooseAdb:
            AdbPicker.choose(for: model)
        case .restartAdbServer:
            model.restartAdbServer()
        case .openLocalNetworkSettings:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!)
        }
    }
}

struct PairingCard: View {
    @Environment(PairingModel.self) private var model
    @Binding var mode: ContentView.Mode

    var body: some View {
        Card(Wording.pairTitle) {
            Toggle(isOn: Binding(get: { model.alwaysDiscover }, set: { model.alwaysDiscover = $0 })) {
                Text(Wording.scanForPhones)
                    .font(.body.weight(.medium))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .fixedSize()
            .help(Wording.scanForPhonesHelp)
        } content: {
            Picker(Wording.pairingMethod, selection: $mode) {
                ForEach(ContentView.Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Group {
                switch mode {
                case .qr: QRPairingView()
                case .code: CodePairingView()
                }
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

// MARK: - QR

struct QRPairingView: View {
    @Environment(PairingModel.self) private var model

    var body: some View {
        let qr = ViewState.Qr(model)
        VStack(spacing: 14) {
            ZStack {
                QRCodeImage(payload: qr.payload)
                    .opacity(qr.look == .busy ? 0.15 : 1)
                    .blur(radius: model.isDiscovering ? 0 : 10)
                if qr.badge != .none {
                    PhaseBadge(indicator: qr.badge)
                        .padding(.horizontal, 20)
                } else if qr.showButton {
                    // Nothing would notice a scan now, so don't offer the code until we watch for one.
                    Button(Wording.showQrCode) { model.discoverForPairing() }
                        .controlSize(.large)
                        .buttonStyle(.borderedProminent)
                        .help(Wording.showQrCodeHelp)
                }
            }
            .padding(14)
            .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.stroke))
            .aspectRatio(1, contentMode: .fit)
            .frame(minWidth: 200, maxWidth: 340, minHeight: 200, maxHeight: .infinity)
            .contextMenu {
                // Handy with `fake-adb sim scan '<payload>'` when testing without a phone.
                Button(Wording.copyPayload) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.qrPayload, forType: .string)
                }
            }

            HStack(spacing: 8) {
                if let status = qr.status {
                    PhaseLine(status)
                }
                if qr.showPairAnother {
                    Button(Wording.pairAnother) { model.newQrSession() }
                } else if qr.showNewCode {
                    Button(Wording.newCode) { model.newQrSession() }
                        .buttonStyle(.link)
                    StopWatchingButton()
                }
            }
            .font(.callout)

            Steps(Wording.qrSteps)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shown while "Scan for phones" is off but the app scans for a few minutes on request.
struct StopWatchingButton: View {
    @Environment(PairingModel.self) private var model

    var body: some View {
        if model.canStopScanning {
            Button(Wording.stopScanning) { model.stopDiscovering() }
                .buttonStyle(.link)
        }
    }
}

struct QRCodeImage: View {
    let payload: String

    var body: some View {
        if let image = Self.render(payload) {
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
        } else {
            Image(systemName: "qrcode").resizable().scaledToFit().foregroundStyle(.secondary)
        }
    }

    static func render(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: output.extent.width, height: output.extent.height))
    }
}

// MARK: - Pairing code

struct CodePairingView: View {
    @Environment(PairingModel.self) private var model
    @State private var code = ""
    @State private var manualAddress = ""
    @State private var manualCode = ""
    @State private var showManual = false

    var body: some View {
        let state = ViewState.Code(model)
        VStack(alignment: .leading, spacing: 12) {
            Steps(Wording.codeSteps)

            List(selection: Binding(get: { model.selectedPairingService },
                                    set: { model.selectPairingService($0) })) {
                if let empty = state.empty {
                    HStack(spacing: 8) {
                        switch empty {
                        case .scanning:
                            ProgressView().controlSize(.small)
                            Text(Wording.scanningForPairing).foregroundStyle(.secondary)
                            StopWatchingButton()
                        case .notScanning:
                            Text(Wording.notScanning).foregroundStyle(.secondary)
                            Button(Wording.scanNow) { model.discoverForPairing() }
                                .help(Wording.scanNowHelp)
                        }
                    }
                    .selectionDisabled()
                }
                ForEach(state.services, id: \.id) { svc in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                            VStack(alignment: .leading, spacing: 1) {
                                Text(svc.name)
                                Text(svc.address).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if svc.selected {
                            codeEntry(for: svc.id, state: state)
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(svc.id)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: false))
            .frame(minHeight: 140, maxHeight: .infinity)

            // The model resets the flow on a new selection (`selectPairingService`); the code box is ours.
            .onChange(of: model.selectedPairingService) { _, _ in code = "" }

            // The phone closes its pairing dialog once paired, taking its row (and the status in it) along:
            // keep saying what's happening until it's connected.
            if let line = state.detachedPhase {
                PhaseLine(line)
            }

            DisclosureGroup(Wording.manualPairing, isExpanded: $showManual) {
                HStack {
                    TextField(Wording.manualAddressPlaceholder, text: $manualAddress)
                    TextField(Wording.codeShort, text: $manualCode)
                        .frame(width: 80)
                        .onChange(of: manualCode) { _, v in manualCode = Wording.pairingCode(v) }
                    Button(Wording.pair) { model.pairManually(address: manualAddress, code: manualCode) }
                        .disabled(manualCode.count != state.codeLength || manualAddress.isEmpty || state.busy)
                }
                .padding(.top, 6)
                if let line = state.manualPhase {
                    PhaseLine(line)
                        .padding(.top, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func codeEntry(for id: String, state: ViewState.Code) -> some View {
        HStack {
            TextField(Wording.codePlaceholder, text: $code)
                .textFieldStyle(.roundedBorder)
                .font(.system(.title3, design: .monospaced))
                .frame(width: 140)
                .onChange(of: code) { _, v in code = Wording.pairingCode(v) }
                .onSubmit { if code.count == state.codeLength { pair(id) } }
            Button(Wording.pair) { pair(id) }
                .keyboardShortcut(.defaultAction)
                .disabled(code.count != state.codeLength || state.busy)
        }
        if let line = state.selectedPhase {
            PhaseLine(line)
        }
    }

    private func pair(_ id: String) {
        guard let service = model.pairingServices.first(where: { $0.id == id }) else { return }
        model.pair(service: service, code: code)
    }
}

// MARK: - Devices

struct DevicesView: View {
    @Environment(PairingModel.self) private var model

    var body: some View {
        Card(Wording.connectedTitle) {
            if !model.phones.isEmpty {
                CountPill(count: model.phones.count)
            }
        } content: {
            if model.phones.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "iphone.gen3")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(Wording.noPhones)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text(Wording.noPhonesHint)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(model.phones) { PhoneRow(phone: $0) }
                    }
                }
                .scrollIndicators(.automatic)
            }
        }
    }
}

// MARK: - Nearby

struct NearbyView: View {
    @Environment(PairingModel.self) private var model
    /// Open the pairing-code tab on this phone's pairing dialog.
    let onPair: (MdnsService) -> Void

    var body: some View {
        Card(Wording.nearbyTitle, fills: false) {
            if !model.nearby.isEmpty {
                CountPill(count: model.nearby.count)
            }
        } content: {
            if !model.isDiscovering {
                HStack(spacing: 8) {
                    Text(Wording.notScanning).foregroundStyle(.secondary)
                    Button(Wording.scanNow) { model.discoverForPairing() }
                        .controlSize(.small)
                }
                .font(.callout)
            } else if model.nearby.isEmpty {
                Text(Wording.noNearby)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(model.nearby) { NearbyRow(phone: $0, onPair: onPair) }
                }
            }
        }
    }
}

struct NearbyRow: View {
    @Environment(PairingModel.self) private var model
    let phone: NearbyPhone
    let onPair: (MdnsService) -> Void

    var body: some View {
        let status = model.nearbyStatus[phone.id]
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: phone.kind == .waitingToPair ? "qrcode.viewfinder" : "wifi")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.secondary.opacity(0.12)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(phone.name).font(.body.weight(.semibold))
                    Text(phone.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                switch phone.kind {
                case .waitingToPair:
                    Button(phone.actionTitle) { onPair(phone.service) }
                        .controlSize(.small)
                        .help(phone.actionHelp)
                case .readyToConnect:
                    if status?.isBusy == true {
                        ProgressView().controlSize(.small)
                    }
                    Button(phone.actionTitle) { model.connect(phone) }
                        .controlSize(.small)
                        .disabled(status?.isBusy == true)
                        .help(phone.actionHelp)
                }
            }
            if case .failed(let message) = status {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.inset))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.stroke))
    }
}

struct PhoneRow: View {
    @Environment(PairingModel.self) private var model
    let phone: Phone

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "iphone.gen3")
                .font(.title3)
                .foregroundStyle(phone.isOnline ? Color.accentColor : .secondary)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill((phone.isOnline ? Color.accentColor : .secondary).opacity(0.12)))
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 10) {
                    Text(phone.name).font(.title3.weight(.semibold))
                    Spacer()
                    StatusDot(status)
                    if let title = phone.disconnectTitle {
                        Button(title) { model.disconnect(phone) }
                            .controlSize(.small)
                            .help(phone.disconnectHelp)
                    }
                }
                details
                ForEach(phone.problems, id: \.self) { problem in
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.inset))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.stroke))
    }

    private var status: (text: String, color: Color) {
        let status = phone.status
        return (status.text, status.health == .online ? .green : .orange)
    }

    /// One fact per line, labels in a column: Android, Battery, Serial, Connection.
    private var details: some View {
        let info = phone.info
        return Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 5) {
            if let system = phone.systemDescription {
                GridRow {
                    label(Wording.system)
                    Chip(text: system)
                }
            }
            if let battery = info?.batteryDescription, let level = info?.batteryLevel, let state = info?.batteryState {
                GridRow {
                    label(Wording.battery)
                    Label {
                        Text(battery)
                    } icon: {
                        Image(systemName: Self.batterySymbol(level: level, charging: state == .charging))
                            .foregroundStyle(Self.batteryColor(state))
                    }
                }
            }
            if let serial = phone.serialNumber {
                GridRow {
                    label(Wording.serial)
                    Text(serial).fontDesign(.monospaced)
                }
            }
            GridRow {
                label(phone.connectionsLabel)
                HStack(spacing: 6) {
                    ForEach(phone.transports) { TransportChip(transport: $0) }
                }
            }
            if phone.isReadingDetails {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    Text(Wording.readingDetails).foregroundStyle(.tertiary)
                }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
        .padding(.top, 2)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.tertiary)
            .gridColumnAlignment(.leading)
    }

    static func batteryColor(_ state: DeviceInfo.BatteryState) -> Color {
        switch state {
        case .charging: .green
        case .critical: .red
        case .low: .orange
        case .normal: .secondary
        }
    }

    static func batterySymbol(level: Int, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        switch level {
        case 88...: return "battery.100percent"
        case 63...: return "battery.75percent"
        case 38...: return "battery.50percent"
        case 13...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }
}

/// A small capsule with one fact in it.
struct Chip: View {
    let text: String
    var systemImage: String?
    /// nil: the usual neutral look.
    var tint: Color?

    var body: some View {
        Group {
            if let systemImage {
                Label(text, systemImage: systemImage)
            } else {
                Text(text)
            }
        }
        .font(.caption)
        .lineLimit(1)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .foregroundStyle(tint ?? Color.primary)
        .background(Capsule().fill((tint ?? Color.secondary).opacity(0.14)))
    }
}

struct TransportChip: View {
    let transport: Phone.Transport

    var body: some View {
        Chip(text: transport.label, systemImage: transport.link == .usb ? "cable.connector" : "wifi",
             tint: transport.device.isOnline ? nil : .orange)
            .help(transport.device.serial)
    }
}

struct FooterView: View {
    @Environment(PairingModel.self) private var model
    @State private var showLog = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(model.adbSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.adbPath ?? "")
                Spacer()
                Button(Wording.log) { showLog.toggle() }
                    .buttonStyle(.link)
                    .font(.caption)
                    .popover(isPresented: $showLog) { LogView() }
            }
            Text(Wording.credit)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 10)
    }
}

struct LogView: View {
    @Environment(PairingModel.self) private var model

    var body: some View {
        ScrollView {
            Text(model.log.joined(separator: "\n"))
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        .frame(width: 420, height: 260)
    }
}

// MARK: - Small pieces

/// The core's banner (`PairingModel.banner`), drawn the Mac way.
struct BannerView: View {
    let banner: WirelessADBCore.Banner
    let perform: (WirelessADBCore.Banner.Action) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Label(banner.message, systemImage: systemImage)
                .fixedSize(horizontal: false, vertical: true)
            if let action = banner.action {
                Spacer(minLength: 0)
                Button(action.title) { perform(action) }
            }
        }
        .font(.callout)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.35)))
    }

    /// Network trouble gets the crossed-out network; anything else the warning triangle.
    private var systemImage: String {
        switch banner.action {
        case .openLocalNetworkSettings, .restartAdbServer: "network.slash"
        case .chooseAdb, nil: "exclamationmark.triangle.fill"
        }
    }

    /// The Mac draws both severities in orange, as it always has.
    private var tint: Color {
        switch banner.severity {
        case .warning, .info: .orange
        }
    }
}

// MARK: - Cards

enum Palette {
    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
    /// A card on the window background.
    static let card = dynamic(light: .white, dark: NSColor(white: 1, alpha: 0.055))
    /// A box inside a card.
    static let inset = dynamic(light: NSColor(white: 0.975, alpha: 1), dark: NSColor(white: 1, alpha: 0.04))
    static let stroke = dynamic(light: NSColor(white: 0, alpha: 0.09), dark: NSColor(white: 1, alpha: 0.09))
}

/// A titled panel: small-caps title, optional accessory on the right, then the content.
struct Card<Accessory: View, Content: View>: View {
    let title: String
    /// Take all the height offered (otherwise only what the content needs).
    var fills = true
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(_ title: String, fills: Bool = true, @ViewBuilder accessory: () -> Accessory,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.fills = fills
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text(title.uppercased())
                    .font(.caption.weight(.semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                accessory
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(minHeight: 18)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.stroke))
        .shadow(color: .black.opacity(0.06), radius: 4, y: 1)
    }
}

struct CountPill: View {
    let count: Int

    var body: some View {
        Text("\(count)")
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.secondary.opacity(0.15)))
    }
}

struct StatusDot: View {
    let text: String
    let color: Color

    init(_ status: (text: String, color: Color)) {
        text = status.text
        color = status.color
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption.weight(.medium)).foregroundStyle(color)
        }
    }
}

/// Numbered instructions, like on a setup card. Each step's `**…**` is drawn bold (`Wording.stepRuns`).
struct Steps: View {
    let steps: [AttributedString]

    init(_ steps: [String]) { self.steps = steps.map(Self.styled) }

    private static func styled(_ step: String) -> AttributedString {
        Wording.stepRuns(step).reduce(into: AttributedString()) { text, run in
            var piece = AttributedString(run.text)
            if run.bold { piece.inlinePresentationIntent = .stronglyEmphasized }
            text += piece
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text("\(index + 1)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.accentColor.opacity(0.14)))
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    Text(step)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A phase's status line (`ViewState.PhaseLine`): its indicator, then its text.
struct PhaseLine: View {
    let line: ViewState.PhaseLine

    init(_ line: ViewState.PhaseLine) { self.line = line }

    var body: some View {
        HStack(spacing: 6) {
            switch line.indicator {
            case .none:
                EmptyView()
            case .progress:
                ProgressView().controlSize(.small)
            case .success:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failure:
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
            }
            text
        }
        .font(.callout)
    }

    /// Waiting is dimmed, results wrap, failures can be copied.
    private var text: some View {
        Text(line.text)
            .applying(line.secondary) { $0.foregroundStyle(.secondary) }
            .applying(line.indicator == .success || line.indicator == .failure) {
                $0.fixedSize(horizontal: false, vertical: true)
            }
            .applying(line.selectable) { $0.textSelection(.enabled) }
    }
}

extension View {
    /// `transform` applied only when `condition` holds.
    @ViewBuilder
    func applying<Result: View>(_ condition: Bool, _ transform: (Self) -> Result) -> some View {
        if condition { transform(self) } else { self }
    }
}

struct PhaseBadge: View {
    let indicator: ViewState.Indicator

    var body: some View {
        VStack(spacing: 10) {
            switch indicator {
            case .progress:
                ProgressView()
            case .success:
                Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(.green)
            case .failure:
                Image(systemName: "xmark.octagon.fill").font(.system(size: 48)).foregroundStyle(.red)
            case .none:
                EmptyView()
            }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @Environment(PairingModel.self) private var model
    @State private var draft = ""

    var body: some View {
        Form {
            Section("adb") {
                LabeledContent(Wording.inUse) {
                    Text(model.adbInUse)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }
                HStack {
                    TextField(Wording.useThisAdb, text: $draft, prompt: Text(Wording.detectAutomatically))
                        .onSubmit { model.useAdb(at: draft) }
                    Button(Wording.browse) {
                        if let path = AdbPicker.choose(for: model) { draft = path }
                    }
                }
                if let problem = model.adbProblem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button(Wording.apply) { model.useAdb(at: draft) }
                        .disabled(draft == (model.customAdbPath ?? ""))
                    Button(Wording.detectAutomatically) {
                        draft = ""
                        model.useAutomaticAdb()
                    }
                    .disabled(model.customAdbPath == nil)
                    Spacer()
                    Button(Wording.restartAdbServer) { model.restartAdbServer() }
                        .disabled(model.adbPath == nil)
                }
                Text(Wording.adbSettingsHelp)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        .onAppear { draft = model.customAdbPath ?? "" }
        .onChange(of: model.customAdbPath) { _, path in draft = path ?? "" }
    }
}

enum AdbPicker {
    /// Asks for adb (or a folder holding it) and switches to it. Returns what was picked.
    @MainActor
    @discardableResult
    static func choose(for model: PairingModel) -> String? {
        let panel = NSOpenPanel()
        panel.title = Wording.chooseAdbTitle
        panel.message = Wording.chooseAdbMessage
        panel.prompt = Wording.chooseAdbAccept
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        let sdk = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Android/sdk")
        panel.directoryURL = FileManager.default.fileExists(atPath: sdk.path) ? sdk : URL(fileURLWithPath: "/opt/homebrew/bin")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        model.useAdb(at: url.path)
        return url.path
    }
}
