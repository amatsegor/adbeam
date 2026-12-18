import CAdwaita
import WirelessADBCore

/// Settings: which adb to use, and restarting its server. Draws `ViewState.settings`.
@MainActor
enum SettingsDialog {
    static func present(store: Store, window: MainWindow) {
        let t = store.texts
        let dialog = adw_preferences_dialog_new()!
        adw_dialog_set_title(cast(dialog), t.settings)
        adw_dialog_set_content_width(cast(dialog), 580)
        let page = adw_preferences_page_new()!
        let group = adw_preferences_group_new()!
        adw_preferences_group_set_title(cast(group), "adb")
        adw_preferences_group_set_description(cast(group), UI.escape(t.adbSettingsHelp))

        let inUse = adw_action_row_new()!
        adw_preferences_row_set_title(cast(inUse), t.inUse)
        adw_action_row_set_subtitle_selectable(cast(inUse), gbool(true))
        adw_preferences_group_add(cast(group), inUse)

        // "Use this adb": typed, or picked with the file chooser.
        let entry = adw_entry_row_new()!
        adw_preferences_row_set_title(cast(entry), t.useThisAdb)
        adw_entry_row_set_show_apply_button(cast(entry), gbool(true))
        UI.setEntryText(entry, store.state.settings.customAdbPath ?? "")
        on(entry, "apply") { store.perform(.useAdb(path: UI.entryText(entry))) }
        let choose = UI.iconButton("document-open-symbolic", tooltip: t.chooseAdb, ["flat"]) {
            window.chooseAdb { path in UI.setEntryText(entry, path) }
        }
        gtk_widget_set_valign(choose, GTK_ALIGN_CENTER)
        adw_entry_row_add_suffix(cast(entry), choose)
        adw_preferences_group_add(cast(group), entry)

        // What's wrong with the adb the user chose.
        let problem = adw_action_row_new()!
        adw_action_row_add_prefix(cast(problem), UI.icon("dialog-warning-symbolic", ["error"]))
        UI.style(problem, ["error"])
        adw_preferences_group_add(cast(group), problem)

        let buttons = UI.hbox(spacing: 8, ["settings-buttons"])
        let automatic = UI.button(t.detectAutomatically) {
            UI.setEntryText(entry, "")
            store.perform(.useAutomaticAdb)
        }
        let restart = UI.button(t.restartAdbServer) { store.perform(.restartAdbServer) }
        UI.append(buttons, automatic)
        UI.append(buttons, UI.spacer())
        UI.append(buttons, restart)
        let buttonsGroup = adw_preferences_group_new()!
        adw_preferences_group_add(cast(buttonsGroup), buttons)

        adw_preferences_page_add(cast(page), cast(group))
        adw_preferences_page_add(cast(page), cast(buttonsGroup))
        adw_preferences_dialog_add(cast(dialog), cast(page))

        let subscription = store.subscribe(\.settings) { s in
            adw_action_row_set_subtitle(cast(inUse), UI.escape(s.inUse))
            adw_preferences_row_set_title(cast(problem), UI.escape(s.problem ?? ""))
            UI.show(problem, s.problem != nil)
            UI.sensitive(automatic, s.canUseAutomatic)
            UI.sensitive(restart, s.canRestart)
        }
        on(dialog, "closed") { store.unsubscribe(subscription) }
        adw_dialog_present(cast(dialog), window.window)
    }
}
