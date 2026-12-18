// Draws the app icon and writes Resources/AppIcon.icns and Resources/AppIcon.png.
// Usage: swift scripts/make-icon.swift                  (from the repo root)
//        swift scripts/make-icon.swift --preview <dir>  (only writes every style, at a few sizes, into <dir>)
import AppKit
import CoreGraphics

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

struct Style {
    var tileTop: UInt32, tileBottom: UInt32
    var glow: UInt32, glowAlpha: CGFloat
    var head: (UInt32, UInt32)            // top, bottom
    var eyes: UInt32
    var arcs: [(UInt32, UInt32)]          // inner to outer; top, bottom
    var shadowAlpha: CGFloat
}

let styles: [String: Style] = [
    // Dark tile, glowing green robot, arcs shifting green → teal → blue.
    "night": Style(tileTop: 0x213456, tileBottom: 0x0A1020, glow: 0x3DDC84, glowAlpha: 0.30,
                   head: (0x7DF5B0, 0x22B868), eyes: 0x0E1A2E,
                   arcs: [(0x6EF0A6, 0x2CC774), (0x5BE6DA, 0x1FB3A6), (0x6CC4FF, 0x2F86E8)], shadowAlpha: 0.45),
    // Android-green tile with a white glyph.
    "green": Style(tileTop: 0x5BEA9B, tileBottom: 0x0E9F5E, glow: 0xFFFFFF, glowAlpha: 0.18,
                   head: (0xFFFFFF, 0xDDF7E8), eyes: 0x0E9F5E,
                   arcs: [(0xFFFFFF, 0xE2F8EC), (0xFFFFFF, 0xE2F8EC), (0xFFFFFF, 0xE2F8EC)], shadowAlpha: 0.22),
]
let chosenStyle = "green"

/// Fills `path` with a vertical gradient from `top` to `bottom` across `bounds`, plus a glassy sheen on its upper half.
func glassFill(_ ctx: CGContext, _ path: CGPath, bounds: CGRect, top: UInt32, bottom: UInt32) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let g = CGGradient(colorsSpace: nil, colors: [color(top), color(bottom)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: bounds.midX, y: bounds.maxY), end: CGPoint(x: bounds.midX, y: bounds.minY),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let sheen = CGGradient(colorsSpace: nil, colors: [color(0xFFFFFF, 0.35), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: bounds.midX, y: bounds.maxY), end: CGPoint(x: bounds.midX, y: bounds.midY), options: [])
    ctx.restoreGState()
}

/// Draws the icon on a 1024×1024 canvas (origin bottom-left), scaled to `size`.
/// One bold glyph: an Android-style robot head (Android, debugging) sending out Wi-Fi arcs (wireless: the beam).
func drawIcon(size: Int, style s: Style) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    ctx.setShouldAntialias(true)

    // Tile: the standard macOS icon grid, an 824pt rounded square with a soft drop shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: color(0x000000, 0.35))
    ctx.addPath(bodyPath)
    ctx.setFillColor(color(s.tileBottom))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    let bg = CGGradient(colorsSpace: nil, colors: [color(s.tileTop), color(s.tileBottom)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    let center = CGPoint(x: 512, y: 270)   // middle of the head's flat base; the arcs share it
    let glow = CGGradient(colorsSpace: nil, colors: [color(s.glow, s.glowAlpha), color(s.glow, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 420), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 420), endRadius: 460, options: [])

    // The glyph casts one soft shadow, as a group.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: color(0x000000, s.shadowAlpha))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)

    // Wi-Fi arcs.
    let spread = 38 * CGFloat.pi / 180
    for (i, radius) in [305.0, 390.0, 475.0].enumerated() {
        let arc = CGMutablePath()
        arc.addArc(center: center, radius: radius, startAngle: .pi / 2 - spread, endAngle: .pi / 2 + spread, clockwise: false)
        let stroked = arc.copy(strokingWithWidth: 60, lineCap: .round, lineJoin: .round, miterLimit: 10)
        glassFill(ctx, stroked, bounds: stroked.boundingBox, top: s.arcs[i].0, bottom: s.arcs[i].1)
    }

    // Robot head: a half dome with two antennae.
    let r: CGFloat = 178
    let glyph = CGMutablePath()
    glyph.move(to: CGPoint(x: center.x - r, y: center.y))
    glyph.addArc(center: center, radius: r, startAngle: .pi, endAngle: 0, clockwise: true)
    glyph.closeSubpath()
    let antennae = CGMutablePath()
    for angle in [CGFloat.pi * 0.70, CGFloat.pi * 0.30] {
        antennae.move(to: CGPoint(x: center.x + (r - 40) * cos(angle), y: center.y + (r - 40) * sin(angle)))
        antennae.addLine(to: CGPoint(x: center.x + (r + 62) * cos(angle), y: center.y + (r + 62) * sin(angle)))
    }
    glyph.addPath(antennae.copy(strokingWithWidth: 30, lineCap: .round, lineJoin: .round, miterLimit: 10))
    glassFill(ctx, glyph, bounds: CGRect(x: center.x - r, y: center.y, width: 2 * r, height: r + 62),
              top: s.head.0, bottom: s.head.1)

    ctx.endTransparencyLayer()
    ctx.restoreGState()

    // Eyes.
    ctx.setFillColor(color(s.eyes))
    for dx in [-70.0, 70.0] {
        ctx.fillEllipse(in: CGRect(x: center.x + dx - 23, y: center.y + 72, width: 46, height: 46))
    }
    ctx.restoreGState()

    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--preview"), i + 1 < args.count {
    let dir = URL(fileURLWithPath: args[i + 1])
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (name, style) in styles {
        for px in [1024, 128, 64, 32] {
            try writePNG(drawIcon(size: px, style: style), to: dir.appendingPathComponent("\(name)-\(px).png"))
        }
    }
    print("Wrote previews to \(dir.path)")
    exit(0)
}

let style = styles[chosenStyle]!
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for base in [16, 32, 128, 256, 512] {
    try writePNG(drawIcon(size: base, style: style), to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try writePNG(drawIcon(size: base * 2, style: style), to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let resources = root.appendingPathComponent("Resources")
try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
try writePNG(drawIcon(size: 1024, style: style), to: resources.appendingPathComponent("AppIcon.png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns and Resources/AppIcon.png" : "iconutil failed")
