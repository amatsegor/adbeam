import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import WirelessADBCore

struct ContentView: View {
    @Environment(PairingModel.self) private var model
    @State private var mode: Mode = .qr

    enum Mode: String, CaseIterable, Identifiable {
        case qr = "QR code"
        case code = "Pairing code"
        var id: Self { self }
    }

    var body: some View {
        VStack(spacing: 12) {
            if let problem = model.adbProblem {
                Banner(text: problem, systemImage: "exclamationmark.triangle.fill",
                       actionTitle: "Choose adb…") { AdbPicker.choose(for: model) }
            } else if model.adbPath == nil {
                Banner(text: "adb wasn't found. Install Android platform-tools (brew install android-platform-tools) — the app picks it up by itself — or point it at an adb you already have.",
                       systemImage: "exclamationmark.triangle.fill",
                       actionTitle: "Choose adb…") { AdbPicker.choose(for: model) }
            } else if model.appLocalNetworkDenied {
                Banner(text: "macOS doesn't let Wireless ADB use your local network, so neither it nor the adb server it starts can reach phones. Turn Wireless ADB on in Privacy & Security › Local Network (if it's already on, remove it with − and reopen the app).",
                       systemImage: "network.slash",
                       actionTitle: "Open Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!)
                }
            } else if model.networkBlocked {
                Banner(text: "macOS is blocking the adb server from your local network (Local Network privacy), so it can't see or reach phones. Restart it from this app, and click Allow if macOS asks.",
                       systemImage: "network.slash",
                       actionTitle: "Restart adb server") { model.restartAdbServer() }
            } else if let problem = model.mdnsProblem {
                Banner(text: problem, systemImage: "exclamationmark.triangle.fill")
            }


            HStack(alignment: .top, spacing: 14) {
                // Pairing on the left, phones on the right: room for many phones at once.
                PairingCard(mode: $mode)
                    .frame(width: 420)
                VStack(spacing: 14) {
                    DevicesView()
                    NearbyView {
                        mode = .code
                        model.selectedPairingService = $0.id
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
}

struct PairingCard: View {
    @Environment(PairingModel.self) private var model
    @Binding var mode: ContentView.Mode

    var body: some View {
        Card("Pair a new phone") {
            Toggle(isOn: Binding(get: { model.alwaysDiscover }, set: { model.alwaysDiscover = $0 })) {
                Text("Scan for phones")
                    .font(.body.weight(.medium))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .fixedSize()
            .help("Scan the network for phones to pair or connect, all the time. Off: only when you ask, for a few minutes. The Connected list stays live either way.")
        } content: {
            Picker("Pairing method", selection: $mode) {
                ForEach(ContentView.Mode.allCases) { Text($0.rawValue).tag($0) }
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
        VStack(spacing: 14) {
            ZStack {
                QRCodeImage(payload: model.qrPayload)
                    .opacity(model.qrPhase == .waiting ? 1 : 0.15)
                    .blur(radius: paused ? 10 : 0)
                if model.qrPhase != .waiting {
                    PhaseBadge(phase: model.qrPhase)
                        .padding(.horizontal, 20)
                } else if paused {
                    // Nothing would notice a scan now, so don't offer the code until we watch for one.
                    Button("Show QR code") { model.discoverForPairing() }
                        .controlSize(.large)
                        .buttonStyle(.borderedProminent)
                        .help("Shows the code and scans for phones for \(PairingModel.discoveryLength.components.seconds / 60) minutes.")
                }
            }
            .padding(14)
            .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.stroke))
            .aspectRatio(1, contentMode: .fit)
            .frame(minWidth: 200, maxWidth: 340, minHeight: 200, maxHeight: .infinity)
            .contextMenu {
                // Handy with `fake-adb sim scan '<payload>'` when testing without a phone.
                Button("Copy pairing payload") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.qrPayload, forType: .string)
                }
            }

            HStack(spacing: 8) {
                if paused && model.qrPhase == .waiting {
                    Text("Not scanning for phones.").foregroundStyle(.secondary)
                } else {
                    PhaseLine(phase: model.qrPhase, waitingText: "Waiting for a phone to scan…")
                }
                if !model.qrPhase.isBusy && model.qrPhase != .waiting {
                    Button("Pair another device") { model.newQrSession() }
                } else if model.qrPhase == .waiting && !paused {
                    Button("New code") { model.newQrSession() }
                        .buttonStyle(.link)
                    StopWatchingButton()
                }
            }
            .font(.callout)

            Steps([
                "On the phone: **Developer options › Wireless debugging**",
                "Tap **Pair device with QR code** and scan this code",
            ])
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var paused: Bool { !model.isDiscovering }
}

/// Shown while "Scan for phones" is off but the app scans for a few minutes on request.
struct StopWatchingButton: View {
    @Environment(PairingModel.self) private var model

    var body: some View {
        if !model.alwaysDiscover && model.discoveryEnds != nil {
            Button("Stop scanning") { model.stopDiscovering() }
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
        VStack(alignment: .leading, spacing: 12) {
            Steps([
                "On the phone: **Developer options › Wireless debugging**",
                "Tap **Pair device with pairing code**",
                "Pick the phone below and type the 6-digit code",
            ])

            List(selection: Binding(get: { model.selectedPairingService },
                                    set: { model.selectedPairingService = $0 })) {
                if model.pairingServices.isEmpty {
                    HStack(spacing: 8) {
                        if model.isDiscovering {
                            ProgressView().controlSize(.small)
                            Text("Scanning for phones ready to pair…").foregroundStyle(.secondary)
                            StopWatchingButton()
                        } else {
                            Text("Not scanning for phones.").foregroundStyle(.secondary)
                            Button("Scan now") { model.discoverForPairing() }
                                .help("Scans for phones ready to pair for \(PairingModel.discoveryLength.components.seconds / 60) minutes.")
                        }
                    }
                    .selectionDisabled()
                }
                ForEach(model.pairingServices) { svc in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                            VStack(alignment: .leading, spacing: 1) {
                                Text(svc.deviceSerialHint ?? svc.name)
                                Text(svc.address).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if model.selectedPairingService == svc.id {
                            codeEntry(for: svc)
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(svc.id)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: false))
            .frame(minHeight: 140, maxHeight: .infinity)

            .onChange(of: model.selectedPairingService) { _, _ in
                code = ""
                if !model.codePhase.isBusy { model.resetCodeFlow() }
            }

            // The phone closes its pairing dialog once paired, taking its row (and the status in it) along:
            // keep saying what's happening until it's connected.
            if let target = model.codeTarget, target != PairingModel.manualTarget,
               !model.pairingServices.contains(where: { $0.id == target }), model.codePhase != .idle {
                PhaseLine(phase: model.codePhase, waitingText: "")
            }

            DisclosureGroup("Phone not listed? Pair by address", isExpanded: $showManual) {
                HStack {
                    TextField("IP:port from the pairing dialog", text: $manualAddress)
                    TextField("Code", text: $manualCode)
                        .frame(width: 80)
                        .onChange(of: manualCode) { _, v in manualCode = String(v.filter(\.isNumber).prefix(6)) }
                    Button("Pair") { model.pairManually(address: manualAddress, code: manualCode) }
                        .disabled(manualCode.count != 6 || manualAddress.isEmpty || model.codePhase.isBusy)
                }
                .padding(.top, 6)
                if model.codeTarget == PairingModel.manualTarget {
                    PhaseLine(phase: model.codePhase, waitingText: "")
                        .padding(.top, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func codeEntry(for svc: MdnsService) -> some View {
        HStack {
            TextField("6-digit code", text: $code)
                .textFieldStyle(.roundedBorder)
                .font(.system(.title3, design: .monospaced))
                .frame(width: 140)
                .onChange(of: code) { _, v in code = String(v.filter(\.isNumber).prefix(6)) }
                .onSubmit { if code.count == 6 { model.pair(service: svc, code: code) } }
            Button("Pair") { model.pair(service: svc, code: code) }
                .keyboardShortcut(.defaultAction)
                .disabled(code.count != 6 || model.codePhase.isBusy)
        }
        if model.codeTarget == svc.id {
            PhaseLine(phase: model.codePhase, waitingText: "")
        }
    }
}

// MARK: - Devices

struct DevicesView: View {
    @Environment(PairingModel.self) private var model

    var body: some View {
        Card("Connected") {
            if !model.phones.isEmpty {
                CountPill(count: model.phones.count)
            }
        } content: {
            if model.phones.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "iphone.gen3")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("No phones yet")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text("Pair one on the left, or plug one in with USB debugging on.")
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
        Card("Nearby", fills: false) {
            if !model.nearby.isEmpty {
                CountPill(count: model.nearby.count)
            }
        } content: {
            if !model.isDiscovering {
                HStack(spacing: 8) {
                    Text("Not scanning for phones.").foregroundStyle(.secondary)
                    Button("Scan now") { model.discoverForPairing() }
                        .controlSize(.small)
                }
                .font(.callout)
            } else if model.nearby.isEmpty {
                Text("No other phones with Wireless debugging on.")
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
                    Text("\(phone.service.address) · \(what)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                switch phone.kind {
                case .waitingToPair:
                    Button("Pair…") { onPair(phone.service) }
                        .controlSize(.small)
                        .help("Enter the 6-digit code the phone shows")
                case .readyToConnect:
                    if status?.isBusy == true {
                        ProgressView().controlSize(.small)
                    }
                    Button(phone.onUsb ? "Connect Wi-Fi" : "Connect") { model.connect(phone) }
                        .controlSize(.small)
                        .disabled(status?.isBusy == true)
                        .help("adb connect \(phone.service.address)")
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

    private var what: String {
        switch phone.kind {
        case .waitingToPair: "waiting to pair"
        case .readyToConnect: phone.onUsb ? "on USB, not on Wi-Fi" : "ready to connect"
        }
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
                    if phone.wifiTransports.contains(where: { $0.device.isOnline || $0.device.state == "offline" }) {
                        Button(phone.transports.contains { $0.link == .usb } ? "Disconnect Wi-Fi" : "Disconnect") {
                            model.disconnect(phone)
                        }
                        .controlSize(.small)
                        .help("adb disconnect \(phone.wifiTransports.map(\.device.serial).joined(separator: " "))")
                    }
                }
                details
                ForEach(problems, id: \.self) { problem in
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
        if phone.isOnline { return ("online", .green) }
        if phone.transports.contains(where: { $0.device.state == "unauthorized" }) { return ("unauthorized", .orange) }
        return (phone.transports.first?.device.state ?? "offline", .orange)
    }

    /// One fact per line, labels in a column: Android, Battery, Serial, Connection.
    private var details: some View {
        let info = phone.info
        return Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 5) {
            if let version = info?.androidVersion {
                GridRow {
                    label("System")
                    Chip(text: "Android \(version)" + (info?.apiLevel.map { " · API \($0)" } ?? ""))
                }
            }
            if let battery = info?.batteryDescription, let level = info?.batteryLevel {
                GridRow {
                    label("Battery")
                    Label {
                        Text(battery)
                    } icon: {
                        Image(systemName: Self.batterySymbol(level: level, charging: info?.isCharging == true))
                            .foregroundStyle(Self.batteryColor(level: level, charging: info?.isCharging == true))
                    }
                }
            }
            if let serial = phone.serialNumber {
                GridRow {
                    label("Serial")
                    Text(serial).fontDesign(.monospaced)
                }
            }
            GridRow {
                label(phone.transports.count > 1 ? "Connections" : "Connection")
                HStack(spacing: 6) {
                    ForEach(phone.transports) { TransportChip(transport: $0) }
                }
            }
            if info == nil && phone.isOnline {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    Text("Reading details…").foregroundStyle(.tertiary)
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

    static func batteryColor(level: Int, charging: Bool) -> Color {
        if charging { return .green }
        if level <= 15 { return .red }
        if level <= 30 { return .orange }
        return .secondary
    }

    /// Plain-language hints for transports that aren't usable.
    private var problems: [String] {
        var out: [String] = []
        let states = Set(phone.transports.map(\.device.state))
        if states.contains("unauthorized") {
            out.append("Unlock the phone and allow USB debugging for this Mac when it asks.")
        }
        if states.contains("offline") && !phone.isOnline {
            out.append("adb lost this phone. Toggle Wireless debugging off and on, or disconnect to clear it.")
        }
        if states.contains("no") || states.contains("no permissions") {
            out.append("adb isn't allowed to talk to this phone over USB.")
        }
        return out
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
        Chip(text: text, systemImage: transport.link == .usb ? "cable.connector" : "wifi",
             tint: transport.device.isOnline ? nil : .orange)
            .help(transport.device.serial)
    }

    private var text: String {
        var parts = [transport.link.rawValue]
        if let address = transport.address { parts.append(address) }
        if !transport.device.isOnline { parts.append(transport.device.state) }
        return parts.joined(separator: " · ")
    }
}

struct FooterView: View {
    @Environment(PairingModel.self) private var model
    @State private var showLog = false

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(model.adbPath.map { "adb \(model.adbVersion) · \($0)" } ?? "adb not found")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.adbPath ?? "")
                Spacer()
                Button("Log") { showLog.toggle() }
                    .buttonStyle(.link)
                    .font(.caption)
                    .popover(isPresented: $showLog) { LogView() }
            }
            Text("Made in Ukraine 🇺🇦. Artur Matsehor 2026")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity)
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

struct Banner: View {
    let text: String
    let systemImage: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Label(text, systemImage: systemImage)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Spacer(minLength: 0)
                Button(actionTitle, action: action)
            }
        }
        .font(.callout)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.orange.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.orange.opacity(0.35)))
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

/// Numbered instructions, like on a setup card.
struct Steps: View {
    let steps: [LocalizedStringKey]

    init(_ steps: [LocalizedStringKey]) { self.steps = steps }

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

struct PhaseLine: View {
    let phase: PairingModel.Phase
    let waitingText: String

    var body: some View {
        HStack(spacing: 6) {
            switch phase {
            case .idle:
                EmptyView()
            case .waiting:
                ProgressView().controlSize(.small)
                Text(waitingText).foregroundStyle(.secondary)
            case .pairing(let address):
                ProgressView().controlSize(.small)
                Text("Pairing with \(address)…")
            case .connecting(let host):
                ProgressView().controlSize(.small)
                Text("Paired. Connecting to \(host)…")
            case .done(let message):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(message).fixedSize(horizontal: false, vertical: true)
            case .failed(let message):
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                Text(message).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .font(.callout)
    }
}

struct PhaseBadge: View {
    let phase: PairingModel.Phase

    var body: some View {
        VStack(spacing: 10) {
            switch phase {
            case .pairing, .connecting:
                ProgressView()
            case .done:
                Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(.green)
            case .failed:
                Image(systemName: "xmark.octagon.fill").font(.system(size: 48)).foregroundStyle(.red)
            default:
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
                LabeledContent("In use") {
                    Text(model.adbPath.map { "\($0)\n\(model.adbVersion)" } ?? "not found")
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }
                HStack {
                    TextField("Use this adb", text: $draft, prompt: Text("Detect automatically"))
                        .onSubmit { model.useAdb(at: draft) }
                    Button("Choose…") {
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
                    Button("Apply") { model.useAdb(at: draft) }
                        .disabled(draft == (model.customAdbPath ?? ""))
                    Button("Detect automatically") {
                        draft = ""
                        model.useAutomaticAdb()
                    }
                    .disabled(model.customAdbPath == nil)
                    Spacer()
                    Button("Restart adb server") { model.restartAdbServer() }
                        .disabled(model.adbPath == nil)
                }
                Text("You can pick the adb file, or the Android SDK or platform-tools folder. Automatic detection tries your shell's PATH, then ANDROID_HOME, ~/Library/Android/sdk and Homebrew. Use the same adb as your terminal: two different adb versions keep restarting each other's server.")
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
        panel.title = "Choose adb"
        panel.message = "Choose the adb program, or the Android SDK or platform-tools folder."
        panel.prompt = "Use"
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
