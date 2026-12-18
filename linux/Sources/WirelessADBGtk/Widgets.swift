import CAdwaita

// Shorthands for building GTK widget trees.

@MainActor
enum UI {
    static func label(_ text: String = "", _ classes: [String] = [], wrap: Bool = false, xalign: Float = 0,
                      selectable: Bool = false, markup: Bool = false) -> Widget {
        let l = gtk_label_new(nil)!
        if markup { gtk_label_set_markup(cast(l), text) } else { gtk_label_set_text(cast(l), text) }
        gtk_label_set_xalign(cast(l), xalign)
        if wrap {
            gtk_label_set_wrap(cast(l), gbool(true))
            gtk_label_set_wrap_mode(cast(l), PANGO_WRAP_WORD_CHAR)
        }
        if selectable { gtk_label_set_selectable(cast(l), gbool(true)) }
        style(l, classes)
        return l
    }

    static func setText(_ label: Widget, _ text: String) {
        if string(gtk_label_get_text(cast(label))) != text { gtk_label_set_text(cast(label), text) }
    }

    static func setMarkup(_ label: Widget, _ markup: String) {
        gtk_label_set_markup(cast(label), markup)
    }

    static func button(_ title: String, _ classes: [String] = [], action: @escaping @MainActor () -> Void) -> Widget {
        let b = gtk_button_new_with_label(title)!
        style(b, classes)
        on(b, "clicked", action)
        return b
    }

    static func iconButton(_ icon: String, tooltip: String, _ classes: [String] = [],
                           action: @escaping @MainActor () -> Void) -> Widget {
        let b = gtk_button_new_from_icon_name(icon)!
        gtk_widget_set_tooltip_text(b, tooltip)
        style(b, classes)
        on(b, "clicked", action)
        return b
    }

    static func icon(_ name: String, _ classes: [String] = [], size: Int32 = 16) -> Widget {
        let i = gtk_image_new_from_icon_name(name)!
        gtk_image_set_pixel_size(cast(i), size)
        style(i, classes)
        return i
    }

    static func box(_ orientation: GtkOrientation, spacing: Int32 = 0, _ classes: [String] = [],
                    _ children: [Widget?] = []) -> Widget {
        let b = gtk_box_new(orientation, spacing)!
        style(b, classes)
        for child in children.compactMap({ $0 }) { gtk_box_append(cast(b), child) }
        return b
    }

    static func hbox(spacing: Int32 = 6, _ classes: [String] = [], _ children: [Widget?] = []) -> Widget {
        box(GTK_ORIENTATION_HORIZONTAL, spacing: spacing, classes, children)
    }

    static func vbox(spacing: Int32 = 6, _ classes: [String] = [], _ children: [Widget?] = []) -> Widget {
        box(GTK_ORIENTATION_VERTICAL, spacing: spacing, classes, children)
    }

    static func append(_ box: Widget, _ child: Widget) { gtk_box_append(cast(box), child) }

    static func removeAll(_ box: Widget) {
        while let child = gtk_widget_get_first_child(box) { gtk_box_remove(cast(box), child) }
    }

    static func spacer() -> Widget {
        let s = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0)!
        gtk_widget_set_hexpand(s, gbool(true))
        return s
    }

    static func spinner() -> Widget {
        let s = gtk_spinner_new()!
        gtk_spinner_start(cast(s))
        return s
    }

    static func style(_ widget: Widget, _ classes: [String]) {
        for c in classes { gtk_widget_add_css_class(widget, c) }
    }

    static func setClass(_ widget: Widget, _ name: String, _ on: Bool) {
        if on { gtk_widget_add_css_class(widget, name) } else { gtk_widget_remove_css_class(widget, name) }
    }

    static func show(_ widget: Widget, _ visible: Bool) {
        if (gtk_widget_get_visible(widget) != 0) != visible { gtk_widget_set_visible(widget, gbool(visible)) }
    }

    static func sensitive(_ widget: Widget, _ on: Bool) {
        gtk_widget_set_sensitive(widget, gbool(on))
    }

    static func tooltip(_ widget: Widget, _ text: String?) {
        gtk_widget_set_tooltip_text(widget, text)
    }

    static func margins(_ w: Widget, _ top: Int32, _ end: Int32, _ bottom: Int32, _ start: Int32) {
        gtk_widget_set_margin_top(w, top)
        gtk_widget_set_margin_end(w, end)
        gtk_widget_set_margin_bottom(w, bottom)
        gtk_widget_set_margin_start(w, start)
    }

    static func align(_ w: Widget, h: GtkAlign? = nil, v: GtkAlign? = nil) {
        if let h { gtk_widget_set_halign(w, h) }
        if let v { gtk_widget_set_valign(w, v) }
    }

    static func expand(_ w: Widget, h: Bool = false, v: Bool = false) {
        gtk_widget_set_hexpand(w, gbool(h))
        gtk_widget_set_vexpand(w, gbool(v))
    }

    static func entry(placeholder: String) -> Widget {
        let e = gtk_entry_new()!
        gtk_entry_set_placeholder_text(cast(e), placeholder)
        return e
    }

    /// A code box: digits keyboard, `max` characters (the model keeps only the digits).
    static func digits(_ entry: Widget, max: Int) {
        gtk_entry_set_max_length(cast(entry), Int32(max))
        gtk_entry_set_input_purpose(cast(entry), GTK_INPUT_PURPOSE_DIGITS)
    }

    static func entryText(_ entry: Widget) -> String {
        string(gtk_editable_get_text(cast(entry)))
    }

    static func setEntryText(_ entry: Widget, _ text: String) {
        if entryText(entry) != text {
            gtk_editable_set_text(cast(entry), text)
            gtk_editable_set_position(cast(entry), -1)
        }
    }

    static func scrolled(_ child: Widget, hPolicy: GtkPolicyType = GTK_POLICY_NEVER) -> Widget {
        let s = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_policy(cast(s), hPolicy, GTK_POLICY_AUTOMATIC)
        gtk_scrolled_window_set_child(cast(s), child)
        return s
    }

    /// A small count bubble next to a section title.
    static func countPill() -> Widget {
        let l = label("", ["count-pill", "numeric"], xalign: 0.5)
        gtk_widget_set_valign(l, GTK_ALIGN_CENTER)
        return l
    }

    /// Escapes text for Pango markup.
    static func escape(_ text: String) -> String {
        let escaped = g_markup_escape_text(text, -1)!
        defer { g_free(escaped) }
        return String(cString: escaped)
    }
}

/// A container whose children follow a list of items by id: rows for new items are made once, rows for
/// gone items are removed, and existing rows are updated in place, so nothing flickers or loses focus.
@MainActor
final class KeyedList<Item, Row> {
    private let container: Widget
    private let id: (Item) -> String
    private let make: (Item) -> Row
    private let widget: (Row) -> Widget
    private let update: (Row, Item) -> Void
    private(set) var rows: [(id: String, row: Row)] = []
    private let isListBox: Bool

    init(container: Widget, isListBox: Bool = false, id: @escaping (Item) -> String, make: @escaping (Item) -> Row,
         widget: @escaping (Row) -> Widget, update: @escaping (Row, Item) -> Void) {
        self.container = container
        self.isListBox = isListBox
        self.id = id
        self.make = make
        self.widget = widget
        self.update = update
    }

    func set(_ items: [Item]) {
        let ids = items.map(id)
        if ids == rows.map(\.id) {
            for (entry, item) in zip(rows, items) { update(entry.row, item) }
            return
        }
        // Take every row out, keeping (a reference to) the ones still needed, then add them back in order.
        var kept: [String: Row] = [:]
        for (rowID, row) in rows {
            if ids.contains(rowID) {
                kept[rowID] = row
                g_object_ref(widget(row).raw)
            }
            remove(widget(row))
        }
        rows = []
        for item in items {
            let rowID = id(item)
            let row: Row
            if let existing = kept.removeValue(forKey: rowID) {
                row = existing
                add(widget(row))
                g_object_unref(widget(row).raw)
            } else {
                row = make(item)
                add(widget(row))
            }
            update(row, item)
            rows.append((rowID, row))
        }
    }

    func row(for rowID: String) -> Row? { rows.first { $0.id == rowID }?.row }

    private func remove(_ w: Widget) {
        if isListBox { gtk_list_box_remove(cast(container), w) } else { gtk_box_remove(cast(container), w) }
    }

    private func add(_ w: Widget) {
        if isListBox { gtk_list_box_append(cast(container), w) } else { gtk_box_append(cast(container), w) }
    }
}
