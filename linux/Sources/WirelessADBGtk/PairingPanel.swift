import CAdwaita
import WirelessADBCore

/// The left side: "Pair a new phone", with the QR code and pairing-code methods.
@MainActor
final class PairingPanel {
    let widget: Widget
    private let store: Store
    private let stack: OpaquePointer
    private let qr: QRPage
    private let code: CodePage

    init(store: Store) {
        self.store = store
        let t = store.texts

        let scanSwitch = gtk_switch_new()!
        gtk_widget_set_valign(scanSwitch, GTK_ALIGN_CENTER)
        gtk_widget_set_tooltip_text(scanSwitch, t.scanForPhonesHelp)
        let scanLabel = UI.label(t.scanForPhones, ["caption-heading"])
        on(scanSwitch, "notify::active") {
            store.perform(.setAlwaysDiscover(on: gtk_switch_get_active(cast(scanSwitch)) != 0))
        }
        store.subscribe(\.scan.alwaysDiscover) { on in
            if (gtk_switch_get_active(cast(scanSwitch)) != 0) != on { gtk_switch_set_active(cast(scanSwitch), gbool(on)) }
        }

        qr = QRPage(store: store)
        code = CodePage(store: store)
        stack = cast(adw_view_stack_new()!)
        _ = adw_view_stack_add_titled_with_icon(stack, qr.widget, "qr", t.qrTab, "camera-photo-symbolic")
        _ = adw_view_stack_add_titled_with_icon(stack, code.widget, "code", t.codeTab, "input-dialpad-symbolic")
        let switcher = adw_view_switcher_new()!
        adw_view_switcher_set_stack(cast(switcher), stack)
        adw_view_switcher_set_policy(cast(switcher), ADW_VIEW_SWITCHER_POLICY_WIDE)
        gtk_widget_set_halign(switcher, GTK_ALIGN_CENTER)

        let stackWidget: Widget = cast(stack)
        gtk_widget_set_vexpand(stackWidget, gbool(true))
        let content = UI.vbox(spacing: 14, ["card", "section-card"], [switcher, stackWidget])
        let header = SectionHeader.make(t.pairTitle, accessory: UI.hbox(spacing: 8, [], [scanLabel, scanSwitch]))
        widget = UI.vbox(spacing: 8, [], [header, content])
        // A fixed column: the phones on the right take whatever width is left.
        gtk_widget_set_size_request(widget, 430, -1)
        gtk_widget_set_hexpand(widget, gbool(false))
    }

    /// Nearby's "Pair…": open the pairing-code tab on that phone's dialog.
    func pair(serviceId: String) {
        adw_view_stack_set_visible_child_name(stack, "code")
        store.perform(.selectPairingService(id: serviceId))
    }
}

// MARK: - QR code

@MainActor
private final class QRPage {
    let widget: Widget

    init(store: Store) {
        let t = store.texts
        let code = QRCodeView()
        let qrFrame = UI.vbox(spacing: 0, ["qr-frame"], [code.widget])
        UI.expand(code.widget, h: true, v: true)

        let showButton = UI.button(t.showQrCode, ["suggested-action", "pill"]) { store.perform(.scanNow) }
        UI.tooltip(showButton, t.showQrCodeHelp)
        UI.align(showButton, h: GTK_ALIGN_CENTER, v: GTK_ALIGN_CENTER)

        let badgeSpinner = UI.spinner()
        gtk_widget_set_size_request(badgeSpinner, 48, 48)
        let badgeIcon = UI.icon("emblem-ok-symbolic", size: 64)
        let badge = UI.vbox(spacing: 0, [], [badgeSpinner, badgeIcon])
        UI.align(badge, h: GTK_ALIGN_CENTER, v: GTK_ALIGN_CENTER)

        let overlay = gtk_overlay_new()!
        gtk_overlay_set_child(cast(overlay), qrFrame)
        gtk_overlay_add_overlay(cast(overlay), showButton)
        gtk_overlay_add_overlay(cast(overlay), badge)
        let square = gtk_aspect_frame_new(0.5, 0, 1, gbool(false))!
        gtk_aspect_frame_set_child(cast(square), overlay)
        gtk_widget_set_size_request(square, 220, 220)
        UI.expand(square, h: true, v: true)

        // Right-click › "Copy pairing payload": handy with `fake-adb sim scan '<payload>'` without a phone.
        let menu = gtk_popover_new()!
        let copy = UI.button(t.copyPayload, ["flat"]) {
            if case .copy(let text) = store.perform(.copyPayload) {
                gdk_clipboard_set_text(gdk_display_get_clipboard(gtk_widget_get_display(overlay)), text)
            }
            gtk_popover_popdown(cast(menu))
        }
        gtk_popover_set_child(cast(menu), copy)
        gtk_popover_set_has_arrow(cast(menu), gbool(false))
        gtk_widget_set_parent(menu, overlay)
        let click = gtk_gesture_click_new()!
        gtk_gesture_single_set_button(cast(click), 3)
        on(click, "pressed") {
            var x = 0.0, y = 0.0
            let sequence = gtk_gesture_single_get_current_sequence(cast(click))
            if gtk_gesture_get_point(cast(click), sequence, &x, &y) != 0 {
                var at = GdkRectangle(x: Int32(x), y: Int32(y), width: 1, height: 1)
                gtk_popover_set_pointing_to(cast(menu), &at)
            }
            gtk_popover_popup(cast(menu))
        }
        gtk_widget_add_controller(overlay, cast(click))

        let status = PhaseLine()
        gtk_widget_set_hexpand(status.widget, gbool(false))
        let another = UI.button(t.pairAnother) { store.perform(.newQrCode) }
        let newCode = UI.button(t.newCode, ["flat"]) { store.perform(.newQrCode) }
        let stopScanning = UI.button(t.stopScanning, ["flat"]) { store.perform(.stopScanning) }
        let statusRow = UI.hbox(spacing: 8, ["qr-status"], [status.widget, another, newCode, stopScanning])
        gtk_widget_set_halign(statusRow, GTK_ALIGN_CENTER)

        widget = UI.vbox(spacing: 14, [], [square, statusRow, Steps.make(t.qrSteps)])

        struct Part: Equatable {
            var qr: ViewState.Qr
            var canStop: Bool
        }
        store.subscribe({ Part(qr: $0.qr, canStop: $0.scan.canStop) }) { p in
            let qr = p.qr
            code.show(qr.payload)
            UI.setClass(qrFrame, "paused", qr.look == .paused)
            UI.setClass(qrFrame, "dimmed", qr.look == .busy)
            UI.show(showButton, qr.showButton)
            UI.show(badge, qr.badge != .none)
            UI.show(badgeSpinner, qr.badge == .progress)
            UI.show(badgeIcon, qr.badge == .success || qr.badge == .failure)
            Indicator.style(badgeIcon, qr.badge)
            status.set(qr.status)
            UI.show(another, qr.showPairAnother)
            UI.show(newCode, qr.showNewCode)
            UI.show(stopScanning, qr.showNewCode && p.canStop)
        }
    }
}

// MARK: - Pairing code

@MainActor
private final class CodePage {
    let widget: Widget

    init(store: Store) {
        let t = store.texts
        let list = gtk_list_box_new()!
        gtk_list_box_set_selection_mode(cast(list), GTK_SELECTION_SINGLE)
        UI.style(list, ["boxed-list", "service-list"])

        // Shown while no phone is offering to pair.
        let scanningSpinner = UI.spinner()
        let placeholderText = UI.label("", ["dim-label"], wrap: true)
        let scanNow = UI.button(t.scanNow) { store.perform(.scanNow) }
        UI.tooltip(scanNow, t.scanNowHelp)
        let stopScanning = UI.button(t.stopScanning, ["flat"]) { store.perform(.stopScanning) }
        let placeholder = UI.hbox(spacing: 8, ["list-placeholder"], [scanningSpinner, placeholderText, scanNow, stopScanning])
        gtk_list_box_set_placeholder(cast(list), placeholder)

        let detached = PhaseLine()

        // "Phone not listed? Pair by address".
        let address = UI.entry(placeholder: t.manualAddressPlaceholder)
        gtk_widget_set_hexpand(address, gbool(true))
        let manualCode = UI.entry(placeholder: t.codeShort)
        UI.digits(manualCode, max: store.state.code.codeLength)
        gtk_editable_set_width_chars(cast(manualCode), 7)
        let manualPair = UI.button(t.pair) {
            store.perform(.pairManually(address: UI.entryText(address), code: store.state.code.manualDraft))
        }
        let manualPhase = PhaseLine()
        let manual = UI.vbox(spacing: 8, [], [UI.hbox(spacing: 6, [], [address, manualCode, manualPair]), manualPhase.widget])
        UI.margins(manual, 8, 0, 0, 0)
        let expander = gtk_expander_new(t.manualPairing)!
        gtk_expander_set_child(cast(expander), manual)
        on(manualCode, "changed") { store.perform(.editManualCode(text: UI.entryText(manualCode))) }
        on(manualCode, "activate") { gtk_widget_activate(manualPair) }

        widget = UI.vbox(spacing: 12, [], [Steps.make(t.codeSteps), list, detached.widget, expander])

        var selecting = false
        let rows = KeyedList<ViewState.Code.Service, ServiceRow>(
            container: list, isListBox: true, id: \.id,
            make: { _ in ServiceRow(store: store) }, widget: \.row, update: { _, _ in })

        on(list, "row-selected") {
            guard !selecting else { return }
            let selected = gtk_list_box_get_selected_row(cast(list)).map { UnsafeMutableRawPointer($0) }
            let id = rows.rows.first { UnsafeMutableRawPointer($0.row.row) == selected }?.id
            if id != store.state.code.services.first(where: \.selected)?.id {
                store.perform(.selectPairingService(id: id))
            }
        }

        struct Part: Equatable {
            var code: ViewState.Code
            var canStop: Bool
        }
        store.subscribe({ Part(code: $0.code, canStop: $0.scan.canStop) }) { p in
            let code = p.code
            rows.set(code.services)
            for (service, entry) in zip(code.services, rows.rows) { entry.row.show(service, code: code) }

            selecting = true
            if let selected = code.services.first(where: \.selected), let row = rows.row(for: selected.id) {
                gtk_list_box_select_row(cast(list), cast(row.row))
            } else {
                gtk_list_box_unselect_all(cast(list))
            }
            selecting = false

            UI.show(scanningSpinner, code.empty == .scanning)
            UI.setText(placeholderText, code.empty == .scanning ? t.scanningForPairing : t.notScanning)
            UI.show(scanNow, code.empty == .notScanning)
            UI.show(stopScanning, code.empty == .scanning && p.canStop)

            detached.set(code.detachedPhase)
            manualPhase.set(code.manualPhase)
            UI.setEntryText(manualCode, code.manualDraft)
            UI.sensitive(manualPair, code.manualDraft.count == code.codeLength && !code.busy)
        }
    }
}

/// One phone with its "Pair device with pairing code" dialog open; the code box shows while it's selected.
@MainActor
private final class ServiceRow {
    let row: Widget
    private let name = UI.label("")
    private let address = UI.label("", ["caption", "dim-label"])
    private let code: Widget
    private let entryBox: Widget
    private let pairButton: Widget
    private let phase = PhaseLine()
    private var wasSelected = false

    init(store: Store) {
        let t = store.texts
        code = UI.entry(placeholder: t.codePlaceholder)
        UI.digits(code, max: store.state.code.codeLength)
        UI.style(code, ["pairing-code", "monospace"])
        gtk_editable_set_width_chars(cast(code), 12)
        pairButton = UI.button(t.pair, ["suggested-action"]) { store.perform(.pairSelected) }
        UI.tooltip(pairButton, t.pairHelp)
        entryBox = UI.hbox(spacing: 8, [], [code, pairButton])
        let texts = UI.vbox(spacing: 2, [], [name, address])
        let top = UI.hbox(spacing: 10, [], [UI.icon("phone-symbolic"), texts])
        let content = UI.vbox(spacing: 8, [], [top, entryBox, phase.widget])
        UI.margins(content, 10, 12, 10, 12)
        row = gtk_list_box_row_new()
        gtk_list_box_row_set_child(cast(row), content)

        on(code, "changed") { [code] in store.perform(.editPairingCode(text: UI.entryText(code))) }
        on(code, "activate") { store.perform(.pairSelected) }
    }

    func show(_ service: ViewState.Code.Service, code state: ViewState.Code) {
        UI.setText(name, service.name)
        UI.setText(address, service.address)
        UI.show(entryBox, service.selected)
        if service.selected {
            UI.setEntryText(code, state.draft)
            UI.sensitive(pairButton, state.draft.count == state.codeLength && !state.busy)
            if !wasSelected { idle { [code] in gtk_widget_grab_focus(code) } }
        }
        wasSelected = service.selected
        phase.set(service.selected ? state.selectedPhase : nil)
    }
}
