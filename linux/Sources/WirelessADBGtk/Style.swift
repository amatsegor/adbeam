import CAdwaita

/// The app's own CSS, on top of libadwaita's. Colors come from libadwaita's named colors, so both the light
/// and the dark style work.
@MainActor
enum Style {
    static func load() {
        let provider = gtk_css_provider_new()!
        gtk_css_provider_load_from_string(provider, css)
        gtk_style_context_add_provider_for_display(gdk_display_get_default(), cast(provider), 600)  // APPLICATION
    }

    static let css = """
    .main-body { padding: 18px 18px 6px 18px; }

    .section-header { min-height: 28px; padding: 0 4px; }
    .section-card { padding: 14px; }
    .settings-buttons { margin-top: 6px; }

    .count-pill {
        font-size: 0.8em; font-weight: bold;
        padding: 1px 8px; border-radius: 99px;
        background: alpha(currentColor, 0.1);
        color: alpha(currentColor, 0.7);
    }

    .step-number {
        font-size: 0.75em; font-weight: 800;
        min-width: 20px; min-height: 20px; border-radius: 99px;
        color: @accent_color; background: alpha(@accent_bg_color, 0.15);
    }

    .qr-frame {
        background: white; border-radius: 12px; padding: 8px;
        box-shadow: 0 0 0 1px alpha(black, 0.08);
        transition: opacity 200ms, filter 200ms;
    }
    .qr-frame.dimmed { opacity: 0.15; }
    .qr-frame.paused { opacity: 0.35; filter: blur(8px); }

    .list-placeholder { padding: 14px; }
    .service-list > row:selected { background: alpha(@accent_bg_color, 0.12); color: inherit; }
    .nearby-note { padding: 4px 4px; }

    .chip {
        font-size: 0.85em;
        padding: 1px 8px; border-radius: 99px;
        background: alpha(currentColor, 0.1);
    }
    .chip.warning { background: alpha(@warning_color, 0.15); }

    .phone-tile, .nearby-tile {
        padding: 7px; border-radius: 9px;
        background: alpha(currentColor, 0.08); color: alpha(currentColor, 0.6);
    }
    .phone-tile.online { background: alpha(@accent_bg_color, 0.15); color: @accent_color; }

    .status-dot.success { color: @success_color; }
    .status-dot.warning { color: @warning_color; }

    .small-button { padding: 2px 10px; min-height: 24px; }

    .empty-phones { padding: 24px 12px; }

    .pairing-code { font-size: 1.25em; letter-spacing: 2px; }

    .footer { padding: 6px 18px 8px 18px; }
    .credit { font-size: 0.8em; opacity: 0.8; }

    .log-text { font-size: 0.85em; }
    """
}
