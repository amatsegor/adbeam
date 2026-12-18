import CAdwaita
import Foundation
import WirelessADBCore

@MainActor
final class MainWindow {
    let window: Widget
    private let store: Store

    init(app: UnsafeMutablePointer<AdwApplication>, store: Store) {
        self.store = store
        let t = store.texts
        window = adw_application_window_new(cast(app))
        gtk_window_set_title(cast(window), t.appName)
        gtk_window_set_default_size(cast(window), 960, 680)
        gtk_widget_set_size_request(window, 862, 560)

        let header = adw_header_bar_new()!
        let menu = g_menu_new()!
        g_menu_append(menu, t.settings, "app.preferences")
        g_menu_append(menu, "About \(t.appName)", "app.about")
        let menuButton = gtk_menu_button_new()!
        gtk_menu_button_set_icon_name(cast(menuButton), "open-menu-symbolic")
        gtk_menu_button_set_menu_model(cast(menuButton), cast(menu))
        gtk_menu_button_set_primary(cast(menuButton), gbool(true))
        adw_header_bar_pack_end(cast(header), menuButton)

        let banner = adw_banner_new("")!
        adw_banner_set_use_markup(cast(banner), gbool(false))

        var pairing: PairingPanel!
        pairing = PairingPanel(store: store)
        let devices = DevicesPanel(store: store) { pairing.pair(serviceId: $0) }
        let devicesScroll = UI.scrolled(devices.widget)
        gtk_widget_set_hexpand(devicesScroll, gbool(true))
        // Pairing on the left, phones on the right: room for many phones at once.
        // Each column scrolls on its own when the window is short (a banner takes room too).
        let pairingScroll = UI.scrolled(pairing.widget)
        gtk_scrolled_window_set_propagate_natural_width(cast(pairingScroll), gbool(true))
        let body = UI.hbox(spacing: 18, ["main-body"], [pairingScroll, devicesScroll])

        let toolbar = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(cast(toolbar), header)
        gtk_widget_set_vexpand(body, gbool(true))
        adw_toolbar_view_set_content(cast(toolbar), UI.vbox(spacing: 0, [], [banner, body]))
        adw_toolbar_view_add_bottom_bar(cast(toolbar), Self.footer(store: store))
        adw_application_window_set_content(cast(window), toolbar)

        on(banner, "button-clicked") { [unowned self] in
            switch store.state.banner?.action?.kind {
            case .chooseAdb: chooseAdb()
            case .restartAdbServer: store.perform(.restartAdbServer)
            case .openLocalNetworkSettings, nil: break  // macOS only
            }
        }
        store.subscribe(\.banner) { state in
            if let state {
                adw_banner_set_title(cast(banner), state.message)
                adw_banner_set_button_label(cast(banner), state.action?.title)
            }
            adw_banner_set_revealed(cast(banner), gbool(state != nil))
        }
    }

    private static func footer(store: Store) -> Widget {
        let t = store.texts
        let adbLabel = UI.label("", ["caption", "dim-label"])
        gtk_label_set_ellipsize(cast(adbLabel), PANGO_ELLIPSIZE_MIDDLE)
        gtk_widget_set_hexpand(adbLabel, gbool(true))
        store.subscribe(\.footer.adbSummary) { text in
            UI.setText(adbLabel, text)
            UI.tooltip(adbLabel, text)
        }

        let log = LogView(store: store)
        let popover = gtk_popover_new()!
        gtk_popover_set_child(cast(popover), log.widget)
        let logButton = gtk_menu_button_new()!
        gtk_menu_button_set_label(cast(logButton), t.log)
        gtk_menu_button_set_popover(cast(logButton), popover)
        gtk_menu_button_set_direction(cast(logButton), GTK_ARROW_UP)
        UI.style(logButton, ["flat", "small-button"])
        on(popover, "show") { log.scrollToEnd() }

        let credit = UI.label(t.credit, ["caption", "dim-label", "credit"], xalign: 0)
        let top = UI.hbox(spacing: 8, [], [adbLabel, logButton])
        return UI.vbox(spacing: 2, ["footer"], [top, credit])
    }

    // MARK: Choosing adb

    /// Asks for the adb program and sends it as `.useAdb`.
    func chooseAdb(then done: ((String) -> Void)? = nil) {
        let dialog = gtk_file_dialog_new()!
        gtk_file_dialog_set_title(dialog, store.texts.chooseAdbTitle)
        gtk_file_dialog_set_accept_label(dialog, Wording.chooseAdbAccept)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let start = ["\(home)/Android/Sdk/platform-tools", "/usr/lib/android-sdk/platform-tools", "/usr/bin"]
            .first { FileManager.default.fileExists(atPath: $0) } ?? home
        let folder = g_file_new_for_path(start)!
        gtk_file_dialog_set_initial_folder(dialog, folder)
        g_object_unref(folder.raw)

        final class Request {
            let store: Store
            let done: ((String) -> Void)?
            init(store: Store, done: ((String) -> Void)?) { self.store = store; self.done = done }
        }
        let request = Unmanaged.passRetained(Request(store: store, done: done)).toOpaque()
        gtk_file_dialog_open(dialog, cast(window), nil, { source, result, data in
            guard let data else { return }
            let request = Unmanaged<Request>.fromOpaque(data).takeRetainedValue()
            var error: UnsafeMutablePointer<GError>?
            let file = gtk_file_dialog_open_finish(cast(source!), result, &error)
            if let error { g_error_free(error) }
            guard let file else { return }
            defer { g_object_unref(file.raw) }
            guard let cPath = g_file_get_path(file) else { return }
            let path = String(cString: cPath)
            g_free(cPath)
            MainActor.assumeIsolated {
                request.store.perform(.useAdb(path: path))
                request.done?(path)
            }
        }, request)
        g_object_unref(dialog.raw)
    }
}

/// What the app did, newest last.
@MainActor
final class LogView {
    let widget: Widget
    private let text: Widget

    init(store: Store) {
        text = gtk_text_view_new()
        gtk_text_view_set_editable(cast(text), gbool(false))
        gtk_text_view_set_monospace(cast(text), gbool(true))
        gtk_text_view_set_wrap_mode(cast(text), GTK_WRAP_WORD_CHAR)
        gtk_text_view_set_cursor_visible(cast(text), gbool(false))
        UI.margins(text, 8, 8, 8, 8)
        UI.style(text, ["log-text"])
        widget = UI.scrolled(text)
        gtk_widget_set_size_request(widget, 460, 280)
        store.subscribe(\.log) { [unowned self] lines in
            gtk_text_buffer_set_text(gtk_text_view_get_buffer(cast(text)), lines.joined(separator: "\n"), -1)
            scrollToEnd()
        }
    }

    func scrollToEnd() {
        let buffer = gtk_text_view_get_buffer(cast(text))
        var end = GtkTextIter()
        gtk_text_buffer_get_end_iter(buffer, &end)
        gtk_text_buffer_place_cursor(buffer, &end)
        gtk_text_view_scroll_mark_onscreen(cast(text), gtk_text_buffer_get_insert(buffer))
    }
}
