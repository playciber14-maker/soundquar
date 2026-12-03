// Draws the SoundQuar app icon (dark squircle with equaliser bars) and writes AppIcon.icns.
// Usage: swift scripts/make-icon.swift <output-dir>
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build")
let iconset = outDir.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let size = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let inset = size * 0.08
    let body = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
    let squircle = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
    NSGradient(colors: [NSColor(srgbRed: 0.13, green: 0.13, blue: 0.16, alpha: 1),
                        NSColor(srgbRed: 0.05, green: 0.05, blue: 0.07, alpha: 1)])!
        .draw(in: squircle, angle: -90)

    let heights: [CGFloat] = [0.30, 0.52, 0.72, 0.46, 0.26]
    let barW = body.width * 0.095, gap = body.width * 0.062
    let total = CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * gap
    var x = body.midX - total / 2
    for h in heights {
        let bh = body.height * h
        let r = NSRect(x: x, y: body.midY - bh / 2, width: barW, height: bh)
        let bar = NSBezierPath(roundedRect: r, xRadius: barW / 2, yRadius: barW / 2)
        NSGradient(colors: [NSColor(srgbRed: 1.0, green: 0.45, blue: 0.10, alpha: 1),
                            NSColor(srgbRed: 1.0, green: 0.20, blue: 0.0, alpha: 1)])!
            .draw(in: bar, angle: -90)
        x += barW + gap
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in specs {
    try render(px).write(to: iconset.appendingPathComponent(name + ".png"))
}

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", outDir.appendingPathComponent("AppIcon.icns").path]
try p.run(); p.waitUntilExit()
exit(p.terminationStatus)
