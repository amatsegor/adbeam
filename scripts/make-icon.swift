// Draws the app icon and writes Resources/AppIcon.icns.
// Usage: swift scripts/make-icon.swift   (from the repo root)
import AppKit
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// The modules of a real QR code for `text`, without the quiet zone. `true` = dark.
func qrModules(_ text: String) -> [[Bool]] {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "L"
    let output = filter.outputImage!
    let cg = CIContext().createCGImage(output, from: output.extent)!
    let w = cg.width, h = cg.height
    var pixels = [UInt8](repeating: 0, count: w * h)
    let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    let grid = (0..<h).map { y in (0..<w).map { x in pixels[y * w + x] < 128 } }
    let rows = grid.indices.filter { grid[$0].contains(true) }
    let cols = (0..<w).filter { x in grid.contains { $0[x] } }
    return rows.map { y in cols.map { x in grid[y][x] } }
}

/// Draws the icon on a 1024×1024 canvas (origin bottom-left), scaled to `size`.
func drawIcon(size: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    ctx.setShouldAntialias(true)

    // Body: the standard macOS icon grid, a 824pt rounded square with a soft drop shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: color(0x000000, 0.35))
    ctx.addPath(bodyPath)
    ctx.setFillColor(color(0x0B6E57))
    ctx.fillPath()
    ctx.restoreGState()

    // Background: deep teal to fresh green, with a soft glow from the top.
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    let bg = CGGradient(colorsSpace: nil, colors: [color(0x064E43), color(0x0F8F64), color(0x3DDC84)] as CFArray,
                        locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 300, y: 100), end: CGPoint(x: 724, y: 924),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let glow = CGGradient(colorsSpace: nil, colors: [color(0xFFFFFF, 0.22), color(0xFFFFFF, 0)] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 960), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 960), endRadius: 620, options: [])
    ctx.restoreGState()

    // Everything is centered on x = 512: the phone, with waves rising symmetrically above it.
    let phone = CGRect(x: 387, y: 176, width: 250, height: 450)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 32, color: color(0x02261F, 0.45))
    ctx.addPath(CGPath(roundedRect: phone, cornerWidth: 58, cornerHeight: 58, transform: nil))
    ctx.setFillColor(color(0x07332B))
    ctx.fillPath()
    ctx.restoreGState()

    let screen = phone.insetBy(dx: 17, dy: 17)
    ctx.addPath(CGPath(roundedRect: screen, cornerWidth: 42, cornerHeight: 42, transform: nil))
    ctx.setFillColor(color(0xF2FFF8))
    ctx.fillPath()

    // Camera dot.
    ctx.setFillColor(color(0x07332B))
    ctx.fillEllipse(in: CGRect(x: phone.midX - 9, y: screen.maxY - 34, width: 18, height: 18))

    // A real, scannable QR code (dark on light, as scanners expect), centered on the screen.
    // Where else would it lead.
    let grid = qrModules("https://youtu.be/dQw4w9WgXcQ")
    let count = grid.count
    let qrSide: CGFloat = 176
    let m = qrSide / CGFloat(count)
    let qr = CGRect(x: screen.midX - qrSide / 2, y: screen.midY - qrSide / 2, width: qrSide, height: qrSide)
    ctx.setFillColor(color(0x07332B))
    for (row, line) in grid.enumerated() {
        for (col, dark) in line.enumerated() where dark {
            let r = CGRect(x: qr.minX + CGFloat(col) * m, y: qr.maxY - CGFloat(row + 1) * m, width: m, height: m)
            ctx.fill(r.insetBy(dx: -0.25, dy: -0.25)) // slight overlap so neighbours merge without seams
        }
    }

    // Wireless waves rising from the top of the phone.
    let center = CGPoint(x: phone.midX, y: phone.maxY - 10)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 16, color: color(0x02261F, 0.30))
    ctx.setLineCap(.round)
    ctx.setLineWidth(38)
    ctx.setStrokeColor(color(0xFFFFFF))
    for radius in [80.0, 148.0, 216.0] {
        ctx.addArc(center: center, radius: radius, startAngle: .pi * 0.25, endAngle: .pi * 0.75, clockwise: false)
        ctx.strokePath()
    }
    ctx.restoreGState()

    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for base in [16, 32, 128, 256, 512] {
    try writePNG(drawIcon(size: base), to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try writePNG(drawIcon(size: base * 2), to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try writePNG(drawIcon(size: 1024), to: root.appendingPathComponent("Resources/AppIcon.png"))

let resources = root.appendingPathComponent("Resources")
try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns and Resources/AppIcon.png" : "iconutil failed")
