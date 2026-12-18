import CAdwaita
import Foundation
import WirelessADBCore

@main
@MainActor
enum WirelessADBApp {
    static let id = "dev.local.WirelessADB"
    private static var model: PairingModel!
    private static var store: Store!
    private static var window: MainWindow?

    static func main() {
        // `--dark` / `--light`, for checking both looks without touching GNOME's settings.
        // Everything else goes to GTK.
        var args = CommandLine.arguments
        let appearance = args.first { $0 == "--dark" || $0 == "--light" }
        args.removeAll { $0 == "--dark" || $0 == "--light" }

        g_set_application_name(Wording.appName)
        MainQueue.attachToGLib()
        model = PairingModel()

        let app = adw_application_new(id, G_APPLICATION_DEFAULT_FLAGS)!
        on(app, "startup") {
            Style.load()
            AppIcon.install()
            store = Store(model: model)
            switch appearance {
            case "--dark": adw_style_manager_set_color_scheme(adw_style_manager_get_default(), ADW_COLOR_SCHEME_FORCE_DARK)
            case "--light": adw_style_manager_set_color_scheme(adw_style_manager_get_default(), ADW_COLOR_SCHEME_FORCE_LIGHT)
            default: break
            }
            addAction(app, "preferences", accels: ["<Control>comma"]) {
                if let window { SettingsDialog.present(store: store, window: window) }
            }
            addAction(app, "about") { showAbout() }
            addAction(app, "quit", accels: ["<Control>q"]) { g_application_quit(cast(app)) }
            addAction(app, "close", accels: ["<Control>w"]) {
                if let window { gtk_window_close(cast(window.window)) }
            }
        }
        on(app, "activate") {
            if window == nil {
                window = MainWindow(app: app, store: store)
                model.start()
            }
            gtk_window_present(cast(window!.window))
        }

        let status = runApplication(app, args)
        model.stop()
        g_object_unref(app.raw)
        exit(status)
    }

    private static func runApplication(_ app: UnsafeMutablePointer<AdwApplication>, _ args: [String]) -> Int32 {
        var cArgs = args.map { strdup($0) }
        defer { cArgs.forEach { free($0) } }
        return cArgs.withUnsafeMutableBufferPointer { buffer in
            g_application_run(cast(app), Int32(buffer.count), buffer.baseAddress)
        }
    }

    private static func addAction(_ app: UnsafeMutablePointer<AdwApplication>, _ name: String, accels: [String] = [],
                                  _ body: @escaping @MainActor () -> Void) {
        let action = g_simple_action_new(name, nil)!
        on(action, "activate", body)
        g_action_map_add_action(cast(app), cast(action))
        g_object_unref(action.raw)
        guard !accels.isEmpty else { return }
        var list: [UnsafePointer<CChar>?] = accels.map { UnsafePointer(strdup($0)) }
        list.append(nil)
        gtk_application_set_accels_for_action(cast(app), "app.\(name)", &list)
        list.forEach { free(UnsafeMutableRawPointer(mutating: $0)) }
    }

    private static func showAbout() {
        let about = adw_about_dialog_new()!
        adw_about_dialog_set_application_name(cast(about), Wording.appName)
        adw_about_dialog_set_application_icon(cast(about), id)
        adw_about_dialog_set_developer_name(cast(about), "Artur Matsehor")
        adw_about_dialog_set_comments(cast(about), "Pair Android phones for wireless debugging, by QR code or pairing code, the way Android Studio does, without starting Android Studio.")
        adw_about_dialog_set_copyright(cast(about), Wording.credit)
        if let window { adw_dialog_present(cast(about), window.window) }
    }
}
