import CAdwaita
import CQREncode

/// A QR code's modules, from libqrencode.
struct QRMatrix: Equatable {
    let size: Int
    let dark: [Bool]

    /// Error correction M, like the Mac app (CoreImage's default there).
    init?(_ text: String) {
        guard let code = QRcode_encodeString(text, 0, QR_ECLEVEL_M, QR_MODE_8, 1) else { return nil }
        defer { QRcode_free(code) }
        let width = Int(code.pointee.width)
        size = width
        // Bit 0 of each byte: the module is dark.
        dark = (0..<width * width).map { code.pointee.data[$0] & 1 == 1 }
    }
}

/// Draws a QR code with Cairo, crisp at any size, with the quiet zone around it.
@MainActor
final class QRCodeView {
    let widget: Widget
    private var matrix: QRMatrix?

    init() {
        widget = gtk_drawing_area_new()
        gtk_widget_set_size_request(widget, 220, 220)
        gtk_widget_add_css_class(widget, "qr-code")
        gtk_drawing_area_set_draw_func(cast(widget), { _, cr, width, height, data in
            guard let data, let cr else { return }
            let view = Unmanaged<QRCodeView>.fromOpaque(data).takeUnretainedValue()
            MainActor.assumeIsolated { view.draw(cr, Double(width), Double(height)) }
        }, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    func show(_ text: String) {
        let new = QRMatrix(text)
        guard new != matrix else { return }
        matrix = new
        gtk_widget_queue_draw(widget)
    }

    private func draw(_ cr: OpaquePointer, _ width: Double, _ height: Double) {
        // Always black on white, whatever the theme: phone cameras read that best.
        let side = min(width, height)
        let x0 = (width - side) / 2, y0 = (height - side) / 2
        cairo_set_source_rgb(cr, 1, 1, 1)
        cairo_rectangle(cr, x0, y0, side, side)
        cairo_fill(cr)
        guard let matrix else { return }
        let quiet = 2
        let modules = matrix.size + 2 * quiet
        // Whole device pixels per module, so edges stay sharp.
        let scale = max(1, (side / Double(modules)).rounded(.down))
        let offsetX = (x0 + (side - scale * Double(modules)) / 2).rounded(.down)
        let offsetY = (y0 + (side - scale * Double(modules)) / 2).rounded(.down)
        cairo_set_source_rgb(cr, 0, 0, 0)
        for row in 0..<matrix.size {
            for col in 0..<matrix.size where matrix.dark[row * matrix.size + col] {
                cairo_rectangle(cr, offsetX + Double(col + quiet) * scale, offsetY + Double(row + quiet) * scale, scale, scale)
            }
        }
        cairo_fill(cr)
    }
}
