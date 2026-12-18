import CAdwaita
import WirelessADBCore

/// A section heading with an optional count bubble and accessory, as GNOME apps group content.
@MainActor
enum SectionHeader {
    static func make(_ title: String, count: Widget? = nil, accessory: Widget? = nil) -> Widget {
        UI.hbox(spacing: 8, ["section-header"], [UI.label(title, ["heading"]), count, UI.spacer(), accessory])
    }
}

/// A `ViewState.PhaseLine`: a spinner or an icon, then the text.
@MainActor
final class PhaseLine {
    let widget: Widget
    private let spinner = UI.spinner()
    private let icon = UI.icon("emblem-ok-symbolic")
    private let label = UI.label("", wrap: true)

    init() {
        gtk_widget_set_hexpand(label, gbool(true))
        gtk_widget_set_valign(icon, GTK_ALIGN_START)
        gtk_widget_set_valign(spinner, GTK_ALIGN_START)
        widget = UI.hbox(spacing: 8, ["phase-line"], [spinner, icon, label])
        UI.show(widget, false)
    }

    func set(_ line: ViewState.PhaseLine?) {
        guard let line else {
            UI.show(widget, false)
            return
        }
        UI.show(spinner, line.indicator == .progress)
        UI.show(icon, line.indicator == .success || line.indicator == .failure)
        Indicator.style(icon, line.indicator)
        UI.setClass(label, "dim-label", line.secondary)
        gtk_label_set_selectable(cast(label), gbool(line.selectable))
        UI.setText(label, line.text)
        UI.show(widget, true)
    }
}

@MainActor
enum Indicator {
    /// The icon for a success or failure indicator.
    static func style(_ icon: Widget, _ indicator: ViewState.Indicator) {
        gtk_image_set_from_icon_name(cast(icon), indicator == .failure ? "dialog-error-symbolic" : "emblem-ok-symbolic")
        UI.setClass(icon, "success", indicator == .success)
        UI.setClass(icon, "error", indicator == .failure)
    }
}

/// A small capsule with one fact in it, optionally with an icon.
@MainActor
enum Chip {
    static func make(_ text: String, icon: String? = nil, warning: Bool = false, tooltip: String? = nil) -> Widget {
        let chip = UI.hbox(spacing: 4, ["chip"])
        if let icon { UI.append(chip, UI.icon(icon, size: 12)) }
        UI.append(chip, UI.label(text))
        if warning { UI.style(chip, ["warning"]) }
        UI.tooltip(chip, tooltip)
        gtk_widget_set_halign(chip, GTK_ALIGN_START)
        gtk_widget_set_valign(chip, GTK_ALIGN_CENTER)
        return chip
    }
}

/// Numbered instructions, like on a setup card, from `ViewState.Run`s.
@MainActor
enum Steps {
    static func make(_ steps: [[ViewState.Run]]) -> Widget {
        let list = UI.vbox(spacing: 8)
        for (i, runs) in steps.enumerated() {
            // In a box of its own: a vertical box reports no baseline, so the row's height doesn't depend on
            // lining up the small number's baseline with the text's (GTK 4.14 does that only when measuring
            // for a given width, which made the two measurements disagree: "Expect overlapping widgets").
            let number = UI.vbox(spacing: 0, [], [UI.label("\(i + 1)", ["step-number", "numeric"], xalign: 0.5)])
            gtk_widget_set_valign(number, GTK_ALIGN_START)
            let markup = runs.map { $0.bold ? "<b>\(UI.escape($0.text))</b>" : UI.escape($0.text) }.joined()
            let text = UI.label(markup, wrap: true, markup: true)
            gtk_widget_set_hexpand(text, gbool(true))
            UI.append(list, UI.hbox(spacing: 10, [], [number, text]))
        }
        return list
    }
}
