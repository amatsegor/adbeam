import CAdwaita
import WirelessADBCore

/// The right side: connected phones, then nearby ones.
@MainActor
final class DevicesPanel {
    let widget: Widget

    init(store: Store, onPair: @escaping (String) -> Void) {
        widget = UI.vbox(spacing: 18, [], [connected(store), nearby(store, onPair: onPair)])
        gtk_widget_set_hexpand(widget, gbool(true))
    }
}

// MARK: - Connected

@MainActor
private func connected(_ store: Store) -> Widget {
    let t = store.texts
    let count = UI.countPill()
    let list = gtk_list_box_new()!
    gtk_list_box_set_selection_mode(cast(list), GTK_SELECTION_NONE)
    UI.style(list, ["boxed-list"])

    let empty = adw_status_page_new()!
    adw_status_page_set_icon_name(cast(empty), "phone-symbolic")
    adw_status_page_set_title(cast(empty), t.noPhones)
    adw_status_page_set_description(cast(empty), UI.escape(t.noPhonesHint))
    UI.style(empty, ["compact", "card", "empty-phones"])

    let rows = KeyedList<ViewState.PhoneState, PhoneRow>(
        container: list, isListBox: true, id: \.id,
        make: { _ in PhoneRow(store: store) }, widget: \.row, update: { $0.show($1) })
    store.subscribe(\.phones) { phones in
        rows.set(phones)
        UI.setText(count, "\(phones.count)")
        UI.show(count, !phones.isEmpty)
        UI.show(empty, phones.isEmpty)
        UI.show(list, !phones.isEmpty)
    }
    return UI.vbox(spacing: 8, [], [SectionHeader.make(t.connectedTitle, count: count), empty, list])
}

/// One physical phone, however many ways adb reaches it.
@MainActor
private final class PhoneRow {
    let row: Widget
    private let texts: ViewState.Texts
    private let iconTile = UI.icon("phone-symbolic", ["phone-tile"], size: 20)
    private let name = UI.label("", ["title-4"])
    private let status = UI.label("", ["caption-heading", "status-dot"])
    private let disconnect: Widget
    private let details: Widget
    private let problems = UI.vbox(spacing: 4)
    private var phone: ViewState.PhoneState?

    init(store: Store) {
        texts = store.texts
        details = gtk_grid_new()
        gtk_grid_set_row_spacing(cast(details), 6)
        gtk_grid_set_column_spacing(cast(details), 14)
        disconnect = gtk_button_new_with_label("")
        UI.style(disconnect, ["small-button"])
        gtk_widget_set_valign(disconnect, GTK_ALIGN_CENTER)
        gtk_widget_set_valign(iconTile, GTK_ALIGN_START)
        gtk_widget_set_hexpand(name, gbool(true))
        gtk_label_set_ellipsize(cast(name), PANGO_ELLIPSIZE_END)

        let top = UI.hbox(spacing: 10, [], [name, status, disconnect])
        let column = UI.vbox(spacing: 8, [], [top, details, problems])
        gtk_widget_set_hexpand(column, gbool(true))
        let content = UI.hbox(spacing: 12, [], [iconTile, column])
        UI.margins(content, 12, 14, 12, 14)
        row = gtk_list_box_row_new()
        gtk_list_box_row_set_child(cast(row), content)
        gtk_list_box_row_set_activatable(cast(row), gbool(false))

        on(disconnect, "clicked") { [unowned self] in
            if let phone { store.perform(.disconnect(phoneId: phone.id)) }
        }
    }

    func show(_ phone: ViewState.PhoneState) {
        guard phone != self.phone else { return }
        self.phone = phone
        UI.setText(name, phone.name)
        UI.setClass(iconTile, "online", phone.online)
        UI.setText(status, "● \(phone.status.text)")
        UI.setClass(status, "success", phone.status.health == .online)
        UI.setClass(status, "warning", phone.status.health == .attention)

        UI.show(disconnect, phone.disconnect != nil)
        if let d = phone.disconnect {
            gtk_button_set_label(cast(disconnect), d.title)
            UI.tooltip(disconnect, d.help)
        }

        fillDetails(phone)

        UI.removeAll(problems)
        for problem in phone.problems {
            UI.append(problems, UI.hbox(spacing: 6, ["warning", "caption"], [
                UI.icon("dialog-warning-symbolic", size: 14), UI.label(problem, wrap: true)]))
        }
        UI.show(problems, !phone.problems.isEmpty)
    }

    /// One fact per line, labels in a column: System, Battery, Serial, Connection.
    private func fillDetails(_ phone: ViewState.PhoneState) {
        while let child = gtk_widget_get_first_child(details) { gtk_grid_remove(cast(details), child) }
        var line: Int32 = 0
        func add(_ title: String?, _ value: Widget) {
            if let title {
                let label = UI.label(title, ["dim-label"])
                gtk_widget_set_valign(label, GTK_ALIGN_CENTER)
                gtk_grid_attach(cast(details), label, 0, line, 1, 1)
            }
            gtk_grid_attach(cast(details), value, 1, line, 1, 1)
            line += 1
        }
        if let system = phone.system { add(texts.system, Chip.make(system)) }
        if let battery = phone.battery {
            let icon = UI.icon(Self.batteryIcon(battery), size: 16)
            switch battery.state {
            case .charging: UI.style(icon, ["success"])
            case .low: UI.style(icon, ["warning"])
            case .critical: UI.style(icon, ["error"])
            case .normal: break
            }
            add(texts.battery, UI.hbox(spacing: 6, [], [icon, UI.label(battery.text, selectable: true)]))
        }
        if let serial = phone.serial { add(texts.serial, UI.label(serial, ["monospace"], selectable: true)) }
        let chips = UI.hbox(spacing: 6)
        for t in phone.transports {
            UI.append(chips, Chip.make(t.label, icon: t.link == .usb ? "media-removable-symbolic" : "network-wireless-symbolic",
                                       warning: !t.online, tooltip: t.serial))
        }
        add(phone.connectionsLabel, chips)
        if phone.readingDetails { add(nil, UI.label(texts.readingDetails, ["dim-label"])) }
    }

    /// Adwaita's battery glyphs come in steps of ten.
    private static func batteryIcon(_ battery: ViewState.PhoneState.Battery) -> String {
        let level = battery.step * 10
        if battery.state == .charging {
            return level == 100 ? "battery-level-100-charged-symbolic" : "battery-level-\(level)-charging-symbolic"
        }
        return "battery-level-\(level)-symbolic"
    }
}

// MARK: - Nearby

@MainActor
private func nearby(_ store: Store, onPair: @escaping (String) -> Void) -> Widget {
    let t = store.texts
    let count = UI.countPill()
    let list = gtk_list_box_new()!
    gtk_list_box_set_selection_mode(cast(list), GTK_SELECTION_NONE)
    UI.style(list, ["boxed-list"])

    let scanNow = UI.button(t.scanNow, ["small-button"]) { store.perform(.scanNow) }
    UI.tooltip(scanNow, t.scanNowHelp)
    let notScanning = UI.hbox(spacing: 10, ["nearby-note"], [UI.label(t.notScanning, ["dim-label"]), scanNow])
    let none = UI.label(t.noNearby, ["dim-label", "nearby-note"], wrap: true)

    let rows = KeyedList<ViewState.Nearby.Entry, NearbyRow>(
        container: list, isListBox: true, id: \.id,
        make: { _ in NearbyRow(store: store, onPair: onPair) }, widget: \.row, update: { $0.show($1) })
    store.subscribe(\.nearby) { nearby in
        rows.set(nearby.scanning ? nearby.phones : [])
        UI.setText(count, "\(nearby.phones.count)")
        UI.show(count, !nearby.phones.isEmpty)
        UI.show(notScanning, !nearby.scanning)
        UI.show(none, nearby.scanning && nearby.phones.isEmpty)
        UI.show(list, nearby.scanning && !nearby.phones.isEmpty)
    }
    return UI.vbox(spacing: 8, [], [SectionHeader.make(t.nearbyTitle, count: count), notScanning, none, list])
}

@MainActor
private final class NearbyRow {
    let row: Widget
    private let icon = UI.icon("network-wireless-symbolic", ["nearby-tile"], size: 16)
    private let name = UI.label("", ["heading"])
    private let subtitle = UI.label("", ["caption", "dim-label"])
    private let spinner = UI.spinner()
    private let button: Widget
    private let failure = UI.label("", ["caption"], wrap: true, selectable: true)
    private let failureBox: Widget
    private var entry: ViewState.Nearby.Entry?

    init(store: Store, onPair: @escaping (String) -> Void) {
        button = gtk_button_new_with_label("")
        UI.style(button, ["small-button"])
        gtk_widget_set_valign(button, GTK_ALIGN_CENTER)
        gtk_widget_set_valign(spinner, GTK_ALIGN_CENTER)
        gtk_widget_set_valign(icon, GTK_ALIGN_CENTER)
        let texts = UI.vbox(spacing: 2, [], [name, subtitle])
        gtk_widget_set_hexpand(texts, gbool(true))
        let top = UI.hbox(spacing: 12, [], [icon, texts, spinner, button])
        failureBox = UI.hbox(spacing: 6, ["warning"], [UI.icon("dialog-warning-symbolic", size: 14), failure])
        gtk_widget_set_hexpand(failure, gbool(true))
        let content = UI.vbox(spacing: 6, [], [top, failureBox])
        UI.margins(content, 10, 12, 10, 12)
        row = gtk_list_box_row_new()
        gtk_list_box_row_set_child(cast(row), content)
        gtk_list_box_row_set_activatable(cast(row), gbool(false))

        on(button, "clicked") { [unowned self] in
            guard let entry else { return }
            if let serviceId = entry.pairingServiceId {
                onPair(serviceId)
            } else {
                store.perform(.connect(nearbyId: entry.id))
            }
        }
    }

    func show(_ entry: ViewState.Nearby.Entry) {
        self.entry = entry
        gtk_image_set_from_icon_name(cast(icon), entry.kind == .waitingToPair ? "camera-photo-symbolic" : "network-wireless-symbolic")
        UI.setText(name, entry.name)
        UI.setText(subtitle, entry.subtitle)
        UI.show(spinner, entry.busy)
        gtk_button_set_label(cast(button), entry.action.title)
        UI.tooltip(button, entry.action.help)
        UI.sensitive(button, entry.action.enabled)
        UI.setText(failure, entry.failure ?? "")
        UI.show(failureBox, entry.failure != nil)
    }
}
