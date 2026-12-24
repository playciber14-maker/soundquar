import SwiftUI

/// The background of every native page: the preset's gradient plus a living layer
/// (fog, light rays, ash, candles and bats for Готика; pastel clouds, stars, hearts and a peeking
/// ghost for Creepy cute; soft colour spots for Классика). It is tinted by the playing track's cover
/// and breathes with its waveform. When animations are off it draws one still frame.
struct PageBackground: View {
    @EnvironmentObject private var motion: MotionGate
    @EnvironmentObject private var ambience: Ambience
    @Environment(\.pulseClock) private var pulse     // not observed: the live layer follows it itself

    var body: some View {
        ZStack {
            LinearGradient(colors: [Palette.contentTop, Palette.contentBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
            if AppMode.stillBackdrop || motion.level == .off {
                // One still frame (preview renders cannot capture layer animations).
                Canvas { ctx, size in
                    Backdrop.draw(SQDesign.preset, ctx: &ctx, size: size, t: 1_000, level: 0.5, tint: ambience.tint,
                                  calm: motion.level != .full, still: motion.level == .off)
                }
            } else {
                LiveBackdrop(preset: SQDesign.preset, calm: motion.calm, running: motion.running,
                             tint: ambience.tint, clock: pulse)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

enum Backdrop {
    static func draw(_ preset: DesignPreset, ctx: inout GraphicsContext, size: CGSize, t: Double, level: Double,
                     tint: Color?, calm: Bool, still: Bool = false) {
        switch preset {
        case .gothic: gothic(&ctx, size, t, level, tint, calm, still)
        case .cute: cute(&ctx, size, t, level, tint, calm, still)
        case .y2k: y2k(&ctx, size, level, calm)
        case .glitch: glitch(&ctx, size, level, calm)
        case .ribs: break                                     // an even light table: the X-rays themselves are the life of the page
        case .classic: classic(&ctx, size, t, level, tint, still)
        case .black, .white, .gray: break                     // one flat colour
        }
    }

    /// A deterministic pseudo-random value 0...1 for particle `i`, channel `k`.
    static func rnd(_ i: Int, _ k: Int) -> Double {
        var x = UInt64(i &* 73_856_093 ^ k &* 19_349_663) &+ 0x9E37_79B9_7F4A_7C15
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        return Double(x % 10_000) / 10_000
    }

    private static func glow(_ ctx: inout GraphicsContext, at c: CGPoint, radius: CGFloat, color: Color, opacity: Double) {
        let r = CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)
        ctx.fill(Path(ellipseIn: r), with: .radialGradient(
            Gradient(colors: [color.opacity(opacity), color.opacity(opacity * 0.35), color.opacity(0)]),
            center: c, startRadius: 0, endRadius: radius))
    }

    // MARK: Готика (still frame: same elements as the live layers)

    private static func gothic(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ level: Double,
                               _ tint: Color?, _ calm: Bool, _ still: Bool) {
        let w = s.width, h = s.height
        glow(&ctx, at: CGPoint(x: w * 0.5, y: -h * 0.1), radius: max(w, h) * 0.5, color: .white, opacity: 0.05 + 0.04 * level)

        // ASCII symbols
        let glyphs = ["+", "†", "✠", "·", "+", "×", "·"]
        for i in 0..<(calm ? 12 : 26) {
            let size = 10 + 7 * rnd(500 + i, 3)
            let text = Text(glyphs[i % glyphs.count]).font(.custom("Menlo", size: size))
                .foregroundColor(Color(white: 0.8, opacity: 0.22 + 0.2 * rnd(i, 4)))
            ctx.draw(text, at: CGPoint(x: rnd(500 + i, 1) * w, y: rnd(500 + i, 2) * h))
        }

        // corner thorns
        let size = min(260, min(w, h) * 0.32)
        for (sx, sy, ox, oy) in [(1.0, 1.0, 0.0, 0.0), (-1.0, 1.0, w, 0.0), (1.0, -1.0, 0.0, h), (-1.0, -1.0, w, h)] {
            var c = ctx
            c.translateBy(x: ox, y: oy); c.scaleBy(x: sx, y: sy)
            let p = CornerThorns().path(in: CGRect(x: 0, y: 0, width: size, height: size))
            c.fill(p, with: .color(Color(white: 0.16)))
            c.stroke(p, with: .color(Color(white: 0.85, opacity: 0.6)), lineWidth: 0.8)
        }

        // halftone towards the edges
        let step: CGFloat = 8
        var y: CGFloat = 0, row = 0
        while y < h {
            var x: CGFloat = row % 2 == 0 ? 0 : step / 2
            while x < w {
                let dx = (x - w / 2) / (w / 2), dy = (y - h / 2) / (h / 2)
                let rad = max(0, (sqrt(dx * dx + dy * dy) - 0.72) / 0.5) * step * 0.42
                if rad > 0.3 { ctx.fill(Path(ellipseIn: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2)), with: .color(.white.opacity(0.09))) }
                x += step
            }
            y += step; row += 1
        }

        // xerox grain
        for i in 0..<Int(w * h / 900) {
            let white = rnd(i, 21) < 0.65
            ctx.fill(Path(CGRect(x: rnd(i, 22) * w, y: rnd(i, 23) * h, width: 1.5, height: 1.5)),
                     with: .color(white ? .white.opacity(0.10 + 0.15 * rnd(i, 24)) : .black.opacity(0.4)))
        }

        // vignette
        ctx.fill(Path(CGRect(origin: .zero, size: s)), with: .radialGradient(
            Gradient(colors: [.clear, .clear, Color.black.opacity(0.7)]),
            center: CGPoint(x: w / 2, y: h * 0.45), startRadius: 0, endRadius: max(w, h) * 0.75))
    }

    // MARK: Creepy cute (still frame)

    private static func sprite(_ ctx: inout GraphicsContext, _ sp: Sprite, at p: CGPoint, pixel: CGFloat, opacity: Double = 1) {
        guard let img = PixelArt.image(sp, scale: 2) else { return }
        var c = ctx
        c.opacity = opacity
        c.draw(Image(decorative: img, scale: 1).interpolation(.none),
               in: CGRect(x: p.x, y: p.y, width: CGFloat(sp.width) * pixel, height: CGFloat(sp.height) * pixel))
    }

    private static func cute(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ level: Double,
                             _ tint: Color?, _ calm: Bool, _ still: Bool) {
        let w = s.width, h = s.height
        let pink = Color(hex: 0xff4f9a), ink = Color(hex: 0x1c1418)
        glow(&ctx, at: CGPoint(x: w * 0.15, y: -h * 0.05), radius: max(w, h) * 0.55, color: pink, opacity: 0.1 + 0.06 * level)
        // dot screen
        var y: CGFloat = 3.5, row = 0
        while y < h {
            var x: CGFloat = row % 2 == 0 ? 3.5 : 7
            while x < w { ctx.fill(Path(ellipseIn: CGRect(x: x - 1.3, y: y - 1.3, width: 2.6, height: 2.6)), with: .color(pink.opacity(0.11))); x += 7 }
            y += 7; row += 1
        }
        let faces = ["x_x", ">_<", "XD", "rawr", "<3", ":3", "T_T"]
        for i in 0..<(calm ? 8 : 18) {
            let p = CGPoint(x: rnd(700 + i, 1) * w, y: rnd(700 + i, 2) * h)
            let fadeOut = min(1, p.y / (h * 0.7))
            if i % 3 == 0 {
                ctx.draw(Text(faces[i % faces.count]).font(.custom("Pixelify Sans", size: 13 + 5 * rnd(i, 20)))
                            .foregroundColor((i % 2 == 0 ? pink : ink).opacity(0.35 * fadeOut)), at: p)
            } else {
                sprite(&ctx, i % 4 == 1 ? .stitchedHeart : .heart, at: p, pixel: 2 + CGFloat(i % 3), opacity: 0.75 * fadeOut)
            }
        }
        if !calm {
            sprite(&ctx, .eyeHeart, at: CGPoint(x: w * 0.62, y: h * 0.18), pixel: 4)
            for k in 0..<2 {
                let x = w * (0.3 + 0.4 * CGFloat(k)) + 30 * rnd(k, 30)
                ctx.fill(Path(CGRect(x: x - 2, y: 0, width: 4, height: 30 + 14 * CGFloat(k))), with: .color(Palette.blood))
                sprite(&ctx, .drop, at: CGPoint(x: x - 7.5, y: 26 + 14 * CGFloat(k)), pixel: 3)
            }
        }
    }

    // MARK: Y2K (still frame)

    private static func y2k(_ ctx: inout GraphicsContext, _ s: CGSize, _ level: Double, _ calm: Bool) {
        let w = s.width, h = s.height
        let navy = Color(hex: 0x0b3a9e), pink = Color(hex: 0xff8ad8)
        glow(&ctx, at: CGPoint(x: w * 0.86, y: h * 0.04), radius: max(w, h) * 0.42, color: .white, opacity: 0.8 + 0.15 * level)
        glow(&ctx, at: CGPoint(x: w * 0.1, y: h), radius: max(w, h) * 0.5, color: Color(hex: 0xc9b8ff), opacity: 0.28)
        for i in 0..<(calm ? 3 : 5) {
            let cw = w * (0.28 + 0.2 * rnd(900 + i, 1)), ch = cw * 0.32
            let o = CGPoint(x: rnd(900 + i, 2) * w - cw / 2, y: h * (0.06 + 0.5 * rnd(900 + i, 3)) - ch / 2)
            for k in 0..<4 {
                glow(&ctx, at: CGPoint(x: o.x + cw * (0.2 + 0.2 * CGFloat(k)), y: o.y + ch * (0.5 + 0.12 * CGFloat(k % 2))),
                     radius: ch * (0.7 + 0.25 * rnd(i * 7 + k, 4)), color: .white, opacity: 0.75)
            }
        }
        for i in 0..<(calm ? 3 : 6) {
            let bw = 50 + 80 * rnd(950 + i, 1)
            let c = CGPoint(x: w * (0.08 + 0.84 * rnd(950 + i, 2)), y: h * (0.12 + 0.75 * rnd(950 + i, 3)))
            ctx.drawLayer { l in
                l.opacity = 0.55 + 0.3 * rnd(950 + i, 4)
                l.translateBy(x: c.x, y: c.y); l.rotate(by: .radians(-0.25 + 0.5 * rnd(950 + i, 5)))
                let r = CGRect(x: -bw / 2, y: -bw * 0.265, width: bw, height: bw * 0.53)
                l.fill(Path(ellipseIn: r), with: .linearGradient(Gradient(stops: [
                    .init(color: Color(hex: 0xf4f8ff), location: 0), .init(color: Color(hex: 0x8fb4ea), location: 0.38),
                    .init(color: Color(hex: 0x1f3f8a), location: 0.52), .init(color: Color(hex: 0xc9d6ea), location: 0.62),
                    .init(color: Color(hex: 0x6f86ad), location: 1)]), startPoint: CGPoint(x: 0, y: r.minY), endPoint: CGPoint(x: 0, y: r.maxY)))
                l.fill(Path(ellipseIn: CGRect(x: r.minX + bw * 0.19, y: r.minY + bw * 0.06, width: bw * 0.34, height: bw * 0.085)), with: .color(.white.opacity(0.85)))
            }
        }
        for i in 0..<(calm ? 10 : 22) {
            let sz = 8 + 16 * rnd(1000 + i, 1)
            let c = CGPoint(x: rnd(1000 + i, 2) * w, y: rnd(1000 + i, 3) * h)
            ctx.fill(Sparkle().path(in: CGRect(x: c.x - sz / 2, y: c.y - sz * 0.6, width: sz, height: sz * 1.2)),
                     with: .color([navy, .white, pink, navy][i % 4].opacity(0.4 + 0.5 * rnd(i, 4))))
        }
        if !calm {
            ctx.fill(Butterfly().path(in: CGRect(x: w * 0.42, y: h * 0.52, width: 34, height: 30)), with: .color(Color(hex: 0xc9b8ff)))
        }
    }

    // MARK: Glitchcore (still frame)

    private static func glitch(_ ctx: inout GraphicsContext, _ s: CGSize, _ level: Double, _ calm: Bool) {
        let w = s.width, h = s.height
        let green = Color(hex: 0x39ff6a), violet = Color(hex: 0xb026ff)
        glow(&ctx, at: CGPoint(x: w * 0.5, y: h * 1.05), radius: max(w, h) * 0.6, color: violet, opacity: 0.3 + 0.12 * level)
        glow(&ctx, at: CGPoint(x: w * 0.05, y: h * 0.05), radius: max(w, h) * 0.35, color: green, opacity: 0.08)
        let size = min(240, min(w, h) * 0.3)
        for (sx, sy, ox, oy) in [(1.0, 1.0, 0.0, 0.0), (-1.0, 1.0, w, 0.0), (1.0, -1.0, 0.0, h), (-1.0, -1.0, w, h)] {
            var c = ctx
            c.translateBy(x: ox, y: oy); c.scaleBy(x: sx, y: sy)
            let p = TribalCorner().path(in: CGRect(x: 0, y: 0, width: size, height: size))
            c.fill(p, with: .color(Color(hex: 0x12061a)))
            c.stroke(p, with: .color(green.opacity(0.7)), lineWidth: 1.2)
        }
        let step: CGFloat = 8
        var y: CGFloat = 0, row = 0
        while y < h {
            var x: CGFloat = row % 2 == 0 ? 0 : step / 2
            while x < w {
                let dx = (x - w / 2) / (w / 2), dy = (y - h / 2) / (h / 2)
                let rad = max(0, (sqrt(dx * dx + dy * dy) - 0.72) / 0.5) * step * 0.42
                if rad > 0.3 { ctx.fill(Path(ellipseIn: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2)), with: .color(.white.opacity(0.07))) }
                x += step
            }
            y += step; row += 1
        }
        ctx.fill(Path(CGRect(origin: .zero, size: s)), with: .radialGradient(
            Gradient(colors: [.clear, .clear, Color.black.opacity(0.6)]),
            center: CGPoint(x: w / 2, y: h * 0.45), startRadius: 0, endRadius: max(w, h) * 0.75))
    }

    // MARK: Классика

    private static func classic(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ level: Double, _ tint: Color?, _ still: Bool) {
        let w = s.width, h = s.height
        let colors: [Color] = [tint ?? Color(hex: 0xb44cf0), Color(hex: 0x6d28d9), Color(hex: 0xdb2777)]
        for i in 0..<3 {
            let cx = w * (0.2 + 0.3 * Double(i)) + w * 0.08 * sin(t * 0.04 + Double(i))
            let cy = h * (0.25 + 0.2 * Double(i % 2)) + h * 0.06 * cos(t * 0.03 + Double(i))
            glow(&ctx, at: CGPoint(x: cx, y: cy), radius: max(w, h) * 0.35, color: colors[i], opacity: 0.08 + (i == 0 ? 0.1 * level : 0))
        }
    }
}
