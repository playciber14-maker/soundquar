import CoreImage
import SwiftUI

// Drawings of the "На рёбрах" preset: film clips, a rib-cage record, vertebrae, grease-pencil lines and the
// colour of X-ray film. The living X-rays of Home are in Design/XRay.

/// The preset's colours, named after what they are on the light table.
enum RibsColor {
    static let lamp: UInt32 = 0xedf5f6         // the lit table
    static let rail: UInt32 = 0xc6d0d4         // aluminium rails: menu, top bar, player
    static let railEdge: UInt32 = 0x94a5ac
    static let well: UInt32 = 0xdfe7ea         // the search field in the rail
    static let film: UInt32 = 0x0c1c2c
    static let bone: UInt32 = 0x628ca4
    static let pencil: UInt32 = 0xcf2a1e       // red grease pencil
    static let ink: UInt32 = 0x10202e
}

/// The tone curve of blue X-ray film, from bare film to dense bone (the same stops as the mockup).
enum FilmRamp {
    typealias Stop = (at: Double, r: Double, g: Double, b: Double)
    static let film: [Stop] = [(0, 8, 17, 30), (0.12, 14, 30, 48), (0.35, 38, 70, 96), (0.6, 98, 140, 164), (0.82, 176, 207, 220), (1, 228, 241, 244)]
    /// A lit lamp behind the film: red, amber, green (the played vertebrae).
    static let red: [Stop] = [(0, 8, 17, 30), (0.13, 15, 31, 48), (0.35, 142, 28, 20), (0.6, 216, 52, 38), (0.82, 247, 138, 118), (1, 255, 220, 206)]
    static let amber: [Stop] = [(0, 8, 17, 30), (0.13, 15, 31, 48), (0.35, 138, 82, 12), (0.6, 226, 148, 22), (0.82, 250, 202, 104), (1, 255, 240, 200)]
    static let green: [Stop] = [(0, 8, 17, 30), (0.13, 15, 31, 48), (0.35, 14, 96, 62), (0.6, 34, 158, 102), (0.82, 126, 214, 166), (1, 214, 246, 226)]

    /// 0...255 components at `v` (0...1).
    static func color(_ stops: [Stop], _ v: Double) -> (Double, Double, Double) {
        let t = min(1, max(0, v))
        var k = 1
        while k < stops.count - 1 && t > stops[k].at { k += 1 }
        let a = stops[k - 1], b = stops[k], u = (t - a.at) / (b.at - a.at)
        return (a.r + (b.r - a.r) * u, a.g + (b.g - a.g) * u, a.b + (b.b - a.b) * u)
    }

    /// RGBA bytes of the given curves, one row of 256 each (a texture for the X-ray shaders, a gradient for covers).
    static func table(_ curves: [[Stop]]) -> [UInt8] {
        curves.flatMap { c in (0..<256).flatMap { i -> [UInt8] in
            let (r, g, b) = color(c, Double(i) / 255)
            return [UInt8(r.rounded()), UInt8(g.rounded()), UInt8(b.rounded()), 255]
        } }
    }

    private static let gradient: CIImage? = {
        let bytes = table([film])
        guard let p = CGDataProvider(data: Data(bytes) as CFData),
              let img = CGImage(width: 256, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 1024,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return CIImage(cgImage: img)
    }()

    /// A cover as a negative on blue film: its dark parts let the light through and turn pale, like bone.
    static func negative(_ img: CGImage, context: CIContext) -> CGImage? {
        guard let gradient else { return nil }
        let src = CIImage(cgImage: img)
        let out = src
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.08])
            .applyingFilter("CIColorInvert")
            .applyingFilter("CIGammaAdjust", parameters: ["inputPower": 1.25])      // film stays film: mid-tones sink into the blue
            .applyingFilter("CIColorMatrix", parameters: [        // keep clear of bare black and blown-out white
                "inputRVector": CIVector(x: 0.78, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.78, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.78, w: 0), "inputBiasVector": CIVector(x: 0.06, y: 0.06, z: 0.06, w: 0)])
            .applyingFilter("CIColorMap", parameters: ["inputGradientImage": gradient])
        return context.createCGImage(out, from: src.extent)
    }
}

/// The clip that holds a film on the rail.
struct FilmClip: View {
    var body: some View {
        UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3).fill(Color(hex: RibsColor.ink))
            .frame(width: 26, height: 20)
            .overlay(Rectangle().fill(Color(hex: RibsColor.rail)).frame(width: 8, height: 7))
            .allowsHitTesting(false)
    }
}

/// One vertebra seen from the front: a waisted body with a spike above and below.
struct Vertebra: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
        var q = Path()
        q.move(to: p(0.5, 0)); q.addLine(to: p(0.62, 0.17)); q.addLine(to: p(1, 0.2))
        q.addQuadCurve(to: p(1, 0.8), control: p(0.7, 0.5))
        q.addLine(to: p(0.62, 0.83)); q.addLine(to: p(0.5, 1)); q.addLine(to: p(0.38, 0.83)); q.addLine(to: p(0, 0.8))
        q.addQuadCurve(to: p(0, 0.2), control: p(0.3, 0.5))
        q.addLine(to: p(0.38, 0.17)); q.closeSubpath()
        return q
    }
}

/// The app's mark in this preset: a record cut from a chest X-ray.
struct RibRecord: View {
    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height), c = CGPoint(x: size.width / 2, y: size.height / 2)
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: c.x + x * s, y: c.y + y * s) }
            let disc = Path(ellipseIn: CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s))
            ctx.fill(disc, with: .color(Color(hex: RibsColor.film)))
            ctx.clip(to: disc)
            let bone = Color(hex: 0x8fb3c6)
            for i in 0..<4 {
                let y = -0.27 + CGFloat(i) * 0.165, w = 0.27 + CGFloat(i) * 0.03
                for side in [CGFloat(-1), 1] {
                    var rib = Path()
                    rib.move(to: pt(side * 0.05, y))
                    rib.addCurve(to: pt(side * w * 0.72, y + 0.2), control1: pt(side * w * 0.7, y - 0.05), control2: pt(side * w * 1.25, y + 0.07))
                    ctx.stroke(rib, with: .color(bone), style: StrokeStyle(lineWidth: max(1, s * 0.05), lineCap: .round))
                }
            }
            for i in 0..<6 {
                let y = -0.4 + CGFloat(i) * 0.15
                ctx.fill(Path(roundedRect: CGRect(x: c.x - s * 0.055, y: c.y + y * s, width: s * 0.11, height: s * 0.11), cornerRadius: s * 0.02), with: .color(Color(hex: 0xc4dce6)))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - s * 0.045, y: c.y - s * 0.045, width: s * 0.09, height: s * 0.09)), with: .color(Color(hex: RibsColor.lamp)))
        }
        .allowsHitTesting(false)
    }
}

/// A line drawn by hand with a grease pencil: uneven width, a little wobble, always the same for the same seed.
struct PencilLine: Shape {
    var from = CGPoint(x: 0, y: 0.5)
    var to = CGPoint(x: 1, y: 0.5)
    var width: CGFloat = 5
    var wobble: CGFloat = 2
    var seed: UInt64 = 5

    func path(in r: CGRect) -> Path {
        var rng = SeededRandom(seed: seed &* 2_654_435_761 | 1)
        func rnd() -> CGFloat { CGFloat(rng.next() % 1000) / 1000 }
        let a = CGPoint(x: r.minX + r.width * from.x, y: r.minY + r.height * from.y), b = CGPoint(x: r.minX + r.width * to.x, y: r.minY + r.height * to.y)
        let len = max(1, hypot(b.x - a.x, b.y - a.y)), n = max(4, Int(len / 26))
        let nx = -(b.y - a.y) / len, ny = (b.x - a.x) / len
        var up: [CGPoint] = [], down: [CGPoint] = []
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n)
            let off = sin(CGFloat(i) * 0.9 + CGFloat(seed % 7)) * wobble
            let half = width * (0.72 + rnd() * 0.5) * (i == 0 || i == n ? 0.45 : 1) / 2
            let x = a.x + (b.x - a.x) * t + nx * off, y = a.y + (b.y - a.y) * t + ny * off
            up.append(CGPoint(x: x + nx * half, y: y + ny * half)); down.append(CGPoint(x: x - nx * half, y: y - ny * half))
        }
        return Self.smooth(up + down.reversed())
    }

    /// A closed curve through the middles of the sides.
    static func smooth(_ p: [CGPoint]) -> Path {
        var q = Path()
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        guard p.count > 2 else { return q }
        q.move(to: mid(p[p.count - 1], p[0]))
        for i in 0..<p.count { q.addQuadCurve(to: mid(p[i], p[(i + 1) % p.count]), control: p[i]) }
        q.closeSubpath()
        return q
    }
}

/// The preset's small picture in Settings: the record, a film on its clip, the spine.
struct RibsMiniature: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(hex: RibsColor.lamp)
            Rectangle().fill(Color(hex: RibsColor.rail)).frame(height: 14)
            RibRecord().frame(width: 66, height: 66).offset(x: 14, y: 22)
            RoundedRectangle(cornerRadius: 2).fill(Color(hex: RibsColor.film)).frame(width: 30, height: 38).rotationEffect(.degrees(3)).offset(x: 94, y: 14)
            RoundedRectangle(cornerRadius: 2).fill(Color(hex: RibsColor.film)).frame(width: 30, height: 34).rotationEffect(.degrees(-2)).offset(x: 134, y: 14)
            Text("SoundQuar").font(.custom("Marck Script", size: 23)).foregroundStyle(Color(hex: RibsColor.pencil)).offset(x: 86, y: 60)
            HStack(spacing: 1.5) {
                ForEach(0..<20, id: \.self) { i in
                    Vertebra().fill(Color(hex: i < 6 ? RibsColor.pencil : 0x8fb3c6)).frame(width: 7, height: 8 + 6 * abs(sin(Double(i) * 0.7)))
                }
            }
            .frame(width: 180, height: 18).background(Color(hex: RibsColor.film)).offset(x: 10, y: 97)
        }
        .frame(width: 200, height: 124)
    }
}
