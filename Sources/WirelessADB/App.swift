import AppKit
import SwiftUI
import WirelessADBCore

@main
struct WirelessADBApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = PairingModel()
    @State private var bonjour = BonjourWatcher()

    var body: some Scene {
        Window(Wording.appName, id: "main") {
            ContentView()
                .environment(model)
                .onAppear {
                    model.start()
                    watchBonjour(model.isDiscovering)
                }
                // Not looking for phones to pair: no Bonjour browsing either.
                .onChange(of: model.isDiscovering) { _, on in watchBonjour(on) }
        }
        .defaultSize(width: 920, height: 600)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }

    private func watchBonjour(_ on: Bool) {
        if on {
            bonjour.start(
                onChange: { [model] names in model.noteBonjourServices(names) },
                onDenied: { [model] denied in model.noteAppLocalNetworkDenied(denied) })
        } else {
            bonjour.stop()
            model.noteBonjourServices([])
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (swift run) rather than from the .app bundle.
        NSApp.setActivationPolicy(.regular)
        // `-appearance dark|light` on the command line, for checking both looks without touching System Settings.
        switch UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["appearance"] as? String {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
