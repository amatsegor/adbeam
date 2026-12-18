import CAdwaita
import Foundation

/// The app icon (`data/icons`, from Resources/AppIcon.png). `scripts/install.sh` puts it into the user's
/// hicolor theme; when running from the source tree, GTK is pointed at `linux/data/icons` instead.
@MainActor
enum AppIcon {
    static func install() {
        let sourceIcons = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("data/icons").path
        if FileManager.default.fileExists(atPath: sourceIcons), let display = gdk_display_get_default() {
            gtk_icon_theme_add_search_path(gtk_icon_theme_get_for_display(display), sourceIcons)
        }
        gtk_window_set_default_icon_name(WirelessADBApp.id)
    }
}
